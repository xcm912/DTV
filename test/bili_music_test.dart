import 'dart:io';

import 'package:echotv/services/bili_audio_relay.dart';
import 'package:echotv/services/bili_music_service.dart';
import 'package:echotv/widgets/bili_audio_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bili音乐 phase 1 (Jason 1.1.73): WBI signing, QR-login poll
/// state machine, favorite parsing, audio-track resolution and
/// -412 messaging, all against a mock transport. Real QR scan and
/// playback are Jason's device checks.
class _RealHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WBI signer', () {
    const signer = BiliWbiSigner();
    const imgKey = '7cd084941338484aae1ad9425b84077c';
    const subKey = '4932caff0ff746eab6f01bf08b70ac45';

    test('mixin key is 32 chars from the permutation table', () {
      final mixin = signer.mixinKey(imgKey, subKey);
      expect(mixin.length, 32);
      // Table starts 46,47,18,2,... over imgKey+subKey.
      final raw = imgKey + subKey;
      expect(mixin[0], raw[46]);
      expect(mixin[1], raw[47]);
      expect(mixin[2], raw[18]);
    });

    test('sign adds wts/w_rid, is deterministic, strips !\'()*', () {
      final a = signer.sign(
        params: {'foo': 114, 'bar': "5!'()*14", 'baz': 1919810},
        imgKey: imgKey,
        subKey: subKey,
        timestampSeconds: 1702204169,
      );
      final b = signer.sign(
        params: {'baz': 1919810, 'bar': '514', 'foo': 114},
        imgKey: imgKey,
        subKey: subKey,
        timestampSeconds: 1702204169,
      );
      expect(a['wts'], 1702204169);
      expect(a['w_rid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      // Stripped value + sorted keys => same signature either way.
      expect(a['w_rid'], b['w_rid']);
    });

    test('missing keys throw a readable error', () {
      expect(
        () => signer.sign(params: const {}, imgKey: '', subKey: ''),
        throwsA(isA<BiliException>()),
      );
    });
  });

  group('cookie parsing', () {
    test('set-cookie headers parse to name=value pairs', () {
      final cookies = parseSetCookies([
        'SESSDATA=abc%2Cdef; Expires=Wed, 01 Jan 2030 00:00:00 GMT; Path=/',
        'bili_jct=xyz; Path=/',
        'broken',
      ]);
      expect(cookies['SESSDATA'], 'abc%2Cdef');
      expect(cookies['bili_jct'], 'xyz');
      expect(buildCookieHeader(cookies), contains('SESSDATA=abc%2Cdef'));
    });

    test('masked credential never shows the raw value', () {
      const session = BiliSession(sessData: 'supersecretvalue');
      expect(session.maskedSessData, isNot(contains('supersecret')));
      expect(session.maskedSessData, contains('位'));
    });
  });

  group('QR login poll state machine', () {
    late List<BiliHttpResponse> responses;
    late BiliMusicService service;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      responses = [];
      service = BiliMusicService(
        minInterval: Duration.zero,
        lineProber: (_) async => 1,
        transport: (request) async => responses.removeAt(0),
      );
    });

    BiliHttpResponse poll(int code, {Map<String, List<String>>? headers}) {
      return BiliHttpResponse(
        statusCode: 200,
        data: {
          'code': 0,
          'data': {'code': code, 'message': 'm$code', 'refresh_token': 'rt'},
        },
        headers: headers ?? const {},
      );
    }

    test('waiting -> scanned -> success stores the session', () async {
      responses.addAll([
        poll(86101),
        poll(86090),
        poll(
          0,
          headers: {
            'set-cookie': [
              'SESSDATA=sess123; Path=/',
              'bili_jct=jct456; Path=/',
              'DedeUserID=789; Path=/',
            ],
          },
        ),
      ]);
      expect((await service.pollQrCode('k')).state, BiliQrState.waitingScan);
      expect((await service.pollQrCode('k')).state, BiliQrState.scanned);
      final done = await service.pollQrCode('k');
      expect(done.state, BiliQrState.success);
      expect(service.isLoggedIn, isTrue);
      expect(service.session.dedeUserId, '789');
      expect(service.session.cookie, contains('SESSDATA=sess123'));
      // Persisted on-device only.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bili_music_session_v1'), contains('sess123'));
    });

    test('expired code reports expired', () async {
      responses.add(poll(86038));
      expect((await service.pollQrCode('k')).state, BiliQrState.expired);
      expect(service.isLoggedIn, isFalse);
    });

    test('success without cookies is a readable failure', () async {
      responses.add(poll(0));
      expect(service.pollQrCode('k'), throwsA(isA<BiliException>()));
    });
  });

  group('favorites + playback resolution', () {
    late Map<String, BiliHttpResponse> byPath;
    late List<BiliHttpRequest> requests;
    late BiliMusicService service;

    BiliHttpResponse ok(Map<String, dynamic> data) =>
        BiliHttpResponse(statusCode: 200, data: {'code': 0, 'data': data});

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      requests = [];
      byPath = {};
      service = BiliMusicService(
        minInterval: Duration.zero,
        lineProber: (_) async => 1,
        transport: (request) async {
          requests.add(request);
          final path = Uri.parse(request.url).path;
          final response = byPath[path];
          if (response == null) {
            return const BiliHttpResponse(
              statusCode: 404,
              data: {'code': -404, 'message': 'not found'},
            );
          }
          return response;
        },
      );
      // Signed-in session with WBI keys, via the poll path.
      byPath['/x/passport-login/web/qrcode/poll'] = const BiliHttpResponse(
        statusCode: 200,
        data: {
          'code': 0,
          'data': {'code': 0, 'message': '', 'refresh_token': 'rt'},
        },
        headers: {
          'set-cookie': [
            'SESSDATA=s; Path=/',
            'bili_jct=j; Path=/',
            'DedeUserID=42; Path=/',
          ],
        },
      );
      await service.pollQrCode('k');
      byPath['/x/web-interface/nav'] = ok({
        'isLogin': true,
        'mid': 42,
        'uname': 'Jason',
        'face': 'https://i0.hdslb.com/face.jpg',
        'wbi_img': {
          'img_url':
              'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
          'sub_url':
              'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
        },
      });
      await service.refreshProfile();
    });

    test('profile refresh fills nickname/avatar and WBI keys', () {
      expect(service.session.uname, 'Jason');
      expect(service.session.hasWbiKeys, isTrue);
    });

    test('my folders parse', () async {
      byPath['/x/v3/fav/folder/created/list-all'] = ok({
        'count': 1,
        'list': [
          {
            'id': 1001,
            'title': '我的音乐',
            'cover': 'https://i0.hdslb.com/c.jpg',
            'media_count': 25,
          },
        ],
      });
      final folders = await service.fetchMyFolders();
      expect(folders.single.title, '我的音乐');
      expect(folders.single.mediaCount, 25);
    });

    test('folder page parses tracks, skips non-video, keeps paging', () async {
      byPath['/x/v3/fav/resource/list'] = ok({
        'info': {'id': 1001, 'title': '我的音乐', 'media_count': 2},
        'has_more': true,
        'medias': [
          {
            'type': 2,
            'id': 111,
            'bvid': 'BV1xx',
            'title': '歌一',
            'cover': '//i0.hdslb.com/a.jpg',
            'duration': 245,
            'upper': {'name': 'UP主', 'mid': 7},
          },
          {'type': 12, 'id': 222, 'title': '专栏不是歌'},
        ],
      });
      final page = await service.fetchFolderPage('1001');
      expect(page.tracks.single.title, '歌一');
      expect(page.tracks.single.cover, 'https://i0.hdslb.com/a.jpg');
      expect(page.tracks.single.durationText, '4:05');
      expect(page.hasMore, isTrue);
    });

    test('resolveAudio signs playurl and picks highest bandwidth', () async {
      byPath['/x/web-interface/view'] = ok({
        'cid': 9001,
        'pages': [
          {'cid': 9001, 'page': 1, 'part': 'P1'},
        ],
      });
      byPath['/x/player/wbi/playurl'] = ok({
        'dash': {
          'audio': [
            {'baseUrl': 'https://cdn.example/low.m4s', 'bandwidth': 64000},
            {'baseUrl': 'https://cdn.example/high.m4s', 'bandwidth': 320000},
          ],
        },
      });
      final resolved = await service.resolveAudio(
        const BiliTrack(aid: 111, bvid: 'BV1xx', title: '歌一', author: 'UP'),
      );
      expect(resolved.url.toString(), 'https://cdn.example/high.m4s');
      expect(resolved.headers['Referer'], biliReferer);
      final playurl = requests.lastWhere(
        (r) => r.url.contains('/x/player/wbi/playurl'),
      );
      expect(playurl.query['w_rid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(playurl.query['cid'], 9001);
      expect(playurl.headers['Cookie'], contains('SESSDATA='));
    });

    test('resolveAudio ensures buvid and returns backup lines', () async {
      // Real-API finding (2026-12-31): view answers -412 without
      // buvid cookies, CDN answers 403 without Referer.
      byPath['/x/frontend/finger/spi'] = ok({'b_3': 'buvid3val', 'b_4': 'b4'});
      byPath['/x/web-interface/view'] = ok({
        'cid': 9001,
        'pages': [
          {'cid': 9001},
        ],
      });
      byPath['/x/player/wbi/playurl'] = ok({
        'dash': {
          'audio': [
            {
              'baseUrl': 'https://cdn.example/high.m4s',
              'backupUrl': ['https://cdn2.example/high.m4s'],
              'bandwidth': 320000,
            },
            {'baseUrl': 'https://cdn.example/low.m4s', 'bandwidth': 64000},
          ],
        },
      });
      final before = requests.length;
      final resolved = await service.resolveAudio(
        const BiliTrack(aid: 111, bvid: 'BV1xx', title: '歌一', author: 'UP'),
      );
      expect(
        requests[before].url,
        contains('/x/frontend/finger/spi'),
        reason: 'buvid must be fetched before view/playurl',
      );
      final view = requests.firstWhere(
        (r) => r.url.contains('/x/web-interface/view'),
      );
      expect(view.headers['Cookie'], contains('buvid3=buvid3val'));
      expect(resolved.urls.map((u) => u.toString()), [
        'https://cdn.example/high.m4s',
        'https://cdn2.example/high.m4s',
        'https://cdn.example/low.m4s',
      ]);
      expect(resolved.headers['Referer'], biliReferer);
    });

    test('resolveAudio retries once after -412 with fresh buvid', () async {
      byPath['/x/frontend/finger/spi'] = ok({'b_3': 'fresh3', 'b_4': 'b4'});
      var viewCalls = 0;
      byPath['/x/web-interface/view'] = ok({
        'cid': 9001,
        'pages': [
          {'cid': 9001},
        ],
      });
      byPath['/x/player/wbi/playurl'] = ok({
        'dash': {
          'audio': [
            {'baseUrl': 'https://cdn.example/a.m4s', 'bandwidth': 128000},
          ],
        },
      });
      final flaky = BiliMusicService(
        minInterval: Duration.zero,
        lineProber: (_) async => 1,
        transport: (request) async {
          requests.add(request);
          final path = Uri.parse(request.url).path;
          if (path == '/x/web-interface/view' && ++viewCalls == 1) {
            return const BiliHttpResponse(
              statusCode: 412,
              data: {'code': -412, 'message': 'request was banned'},
            );
          }
          return byPath[path] ??
              const BiliHttpResponse(
                statusCode: 404,
                data: {'code': -404, 'message': 'not found'},
              );
        },
      );
      final resolved = await flaky.resolveAudio(
        const BiliTrack(aid: 111, bvid: 'BV1xx', title: '歌一', author: 'UP'),
      );
      expect(resolved.url.toString(), 'https://cdn.example/a.m4s');
      expect(viewCalls, 2);
      expect(
        requests.where((r) => r.url.contains('/x/frontend/finger/spi')).length,
        greaterThanOrEqualTo(2),
        reason: 'buvid refreshed before the retry',
      );
    });

    test('-412 surfaces a readable risk-control message', () async {
      byPath['/x/v3/fav/resource/list'] = const BiliHttpResponse(
        statusCode: 412,
        data: {'code': -412, 'message': 'request was banned'},
      );
      await expectLater(
        service.fetchFolderPage('1001'),
        throwsA(
          predicate((e) => e is BiliException && e.message.contains('-412')),
        ),
      );
    });

    test('expired login on nav clears auth with readable error', () async {
      byPath['/x/web-interface/nav'] = ok({
        'isLogin': false,
        'wbi_img': {
          'img_url':
              'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
          'sub_url':
              'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
        },
      });
      await expectLater(
        service.refreshProfile(),
        throwsA(
          predicate((e) => e is BiliException && e.message.contains('重新扫码')),
        ),
      );
      expect(service.isLoggedIn, isFalse);
    });
  });

  test('error message mapping', () {
    expect(biliErrorMessage(code: -412), contains('风控'));
    expect(biliErrorMessage(code: -101), contains('重新扫码'));
    expect(biliErrorMessage(httpStatus: 503), contains('503'));
  });

  group('phase 2 home/search/app-login', () {
    late Map<String, BiliHttpResponse> byPath;
    late List<BiliHttpRequest> requests;
    late BiliMusicService service;

    BiliHttpResponse ok(Map<String, dynamic> data) =>
        BiliHttpResponse(statusCode: 200, data: {'code': 0, 'data': data});

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      requests = [];
      byPath = {
        '/x/frontend/finger/spi': ok({'b_3': 'buvid3v', 'b_4': 'buvid4v'}),
        '/x/web-interface/nav': ok({
          'isLogin': false,
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        }),
      };
      service = BiliMusicService(
        minInterval: Duration.zero,
        lineProber: (_) async => 1,
        transport: (request) async {
          requests.add(request);
          final path = Uri.parse(request.url).path;
          return byPath[path] ??
              const BiliHttpResponse(
                statusCode: 404,
                data: {'code': -404, 'message': 'not found'},
              );
        },
      );
    });

    test('app login deep link opens bilibili confirm page', () {
      final uri = biliAppLoginUri(
        'https://passport.bilibili.com/h5-app/passport/login/scan?x=1&y=2',
      );
      expect(uri.scheme, 'bilibili');
      expect(uri.host, 'browser');
      expect(
        Uri.decodeComponent(uri.queryParameters['url']!),
        contains('passport/login/scan'),
      );
    });

    test('bili chart parses ranking, -352 falls back to popular', () async {
      byPath['/x/web-interface/ranking/v2'] = ok({
        'list': [
          {
            'aid': 11,
            'bvid': 'BV11',
            'title': '热歌一',
            'pic': '//i0.hdslb.com/a.jpg',
            'duration': 201,
            'owner': {'name': 'UP甲'},
          },
        ],
      });
      var tracks = await service.fetchBiliChart();
      expect(tracks.single.title, '热歌一');
      expect(tracks.single.cover, 'https://i0.hdslb.com/a.jpg');
      expect(service.session.cookie, contains('buvid3=buvid3v'));

      byPath['/x/web-interface/ranking/v2'] = const BiliHttpResponse(
        statusCode: 200,
        data: {'code': -352, 'message': '-352'},
      );
      byPath['/x/web-interface/popular'] = ok({
        'list': [
          {
            'aid': 22,
            'bvid': 'BV22',
            'title': '影视剪辑',
            'tname': '影视剪辑',
            'owner': {'name': 'UP乙'},
          },
          {
            'aid': 33,
            'bvid': 'BV33',
            'title': '音乐现场',
            'tname': '音乐综合',
            'owner': {'name': 'UP丙'},
          },
        ],
      });
      tracks = await service.fetchBiliChart();
      expect(tracks.first.title, '音乐现场');
      expect(tracks.length, 2);
    });

    test('qq and netease charts carry search keywords', () async {
      byPath['/cgi-bin/musicu.fcg'] = const BiliHttpResponse(
        statusCode: 200,
        data: {
          'code': 0,
          'toplist': {
            'code': 0,
            'data': {
              'songInfoList': [
                {
                  'mid': 'm1',
                  'title': '晴天',
                  'interval': 269,
                  'singer': [
                    {'name': '周杰伦'},
                  ],
                  'album': {'mid': 'alb1'},
                },
              ],
            },
          },
        },
      );
      final qq = await service.fetchQqChart();
      expect(qq.single.searchKeyword, '晴天 周杰伦');
      expect(qq.single.cover, contains('T002R300x300M000alb1'));
      expect(qq.single.durationSeconds, 269);

      byPath['/api/playlist/detail'] = const BiliHttpResponse(
        statusCode: 200,
        data: {
          'code': 200,
          'result': {
            'tracks': [
              {
                'id': 1,
                'name': '夜曲',
                'duration': 226000,
                'artists': [
                  {'name': '周杰伦'},
                ],
                'album': {'picUrl': 'http://p1.music.126.net/x.jpg'},
              },
            ],
          },
        },
      );
      final ne = await service.fetchNeteaseChart();
      expect(ne.single.searchKeyword, '夜曲 周杰伦');
      expect(ne.single.cover, startsWith('https://'));
    });

    test('search is WBI signed and strips highlight tags', () async {
      byPath['/x/web-interface/wbi/search/type'] = ok({
        'page': 1,
        'numPages': 3,
        'result': [
          {
            'aid': 44,
            'bvid': 'BV44',
            'title': '<em class="keyword">晴天</em> 官方MV',
            'author': '周杰伦',
            'pic': '//i0.hdslb.com/b.jpg',
            'duration': '4:29',
          },
        ],
      });
      final result = await service.searchVideos('晴天');
      expect(result.tracks.single.title, '晴天 官方MV');
      expect(result.tracks.single.durationSeconds, 269);
      expect(result.hasMore, isTrue);
      final req = requests.lastWhere((r) => r.url.contains('/wbi/search/type'));
      expect(req.query['w_rid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(req.query['keyword'], '晴天');
    });

    test('daily picks are stable within a day, 30 max', () {
      final chart = [
        for (var i = 0; i < 50; i++)
          BiliTrack(aid: i + 1, bvid: 'BV$i', title: '歌$i', author: 'A'),
      ];
      final a = BiliMusicService.dailyTracks(
        chart,
        date: DateTime(2026, 12, 31),
      );
      final b = BiliMusicService.dailyTracks(
        chart,
        date: DateTime(2026, 12, 31, 23),
      );
      expect(a.length, 30);
      expect(a.map((t) => t.aid), b.map((t) => t.aid));
    });

    test('chart track resolves via search then playurl', () async {
      byPath['/x/web-interface/wbi/search/type'] = ok({
        'page': 1,
        'numPages': 1,
        'result': [
          {'aid': 55, 'bvid': 'BV55', 'title': '晴天 MV', 'author': '周杰伦'},
        ],
      });
      byPath['/x/web-interface/view'] = ok({
        'cid': 777,
        'pages': [
          {'cid': 777},
        ],
      });
      byPath['/x/player/wbi/playurl'] = ok({
        'dash': {
          'audio': [
            {'baseUrl': 'https://cdn.example/a.m4s', 'bandwidth': 128000},
          ],
        },
      });
      final resolved = await service.resolveAudio(
        const BiliTrack(
          aid: 0,
          bvid: '',
          title: '晴天',
          author: '周杰伦',
          searchKeyword: '晴天 周杰伦',
        ),
      );
      expect(resolved.url.toString(), 'https://cdn.example/a.m4s');
    });

    test('lyrics parse subtitle lines, empty when none', () async {
      byPath['/x/web-interface/view'] = ok({
        'cid': 888,
        'pages': [
          {'cid': 888},
        ],
      });
      byPath['/x/player/wbi/v2'] = ok({
        'subtitle': {
          'subtitles': [
            {'subtitle_url': '//aisubtitle.hdslb.com/bfs/ai_subtitle/x.json'},
          ],
        },
      });
      byPath['/bfs/ai_subtitle/x.json'] = const BiliHttpResponse(
        statusCode: 200,
        data: {
          'body': [
            {'from': 1.5, 'to': 3.0, 'content': '故事的小黄花'},
            {'from': 3.5, 'to': 5.0, 'content': '从出生那年就飘着'},
          ],
        },
      );
      final lines = await service.fetchLyrics(
        const BiliTrack(aid: 66, bvid: 'BV66', title: '晴天', author: '周杰伦'),
      );
      expect(lines.length, 2);
      expect(lines.first.text, '故事的小黄花');
      expect(lines.first.atSeconds, 1.5);
    });
  });

  group('phase 3 parts/favorites/lyrics/lines (Jason 1.1.77)', () {
    late Map<String, BiliHttpResponse> byPath;
    late List<BiliHttpRequest> requests;
    late BiliMusicService service;

    BiliHttpResponse ok(Map<String, dynamic> data) =>
        BiliHttpResponse(statusCode: 200, data: {'code': 0, 'data': data});

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      requests = [];
      byPath = {
        '/x/frontend/finger/spi': ok({'b_3': 'buvid3v', 'b_4': 'buvid4v'}),
        '/x/web-interface/nav': ok({
          'isLogin': false,
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        }),
        '/x/web-interface/view': ok({
          'aid': 999,
          'bvid': 'BV999',
          'cid': 101,
          'duration': 7200,
          'owner': {'name': '合集UP'},
          'pages': [
            {'cid': 101, 'page': 1, 'part': '001. 夜曲-周杰伦', 'duration': 228},
            {'cid': 102, 'page': 2, 'part': '002. 晴天-周杰伦', 'duration': 270},
            {'cid': 103, 'page': 3, 'part': '003. 稻香-周杰伦', 'duration': 224},
          ],
        }),
        '/x/player/wbi/playurl': ok({
          'dash': {
            'audio': [
              {
                'baseUrl': 'https://slow.example/a.m4s',
                'backupUrl': ['https://fast.example/a.m4s'],
                'bandwidth': 216000,
              },
              {'baseUrl': 'https://low.example/a.m4s', 'bandwidth': 64000},
            ],
            'flac': {
              'audio': {
                'baseUrl': 'https://flac.example/a.m4s',
                'bandwidth': 900000,
              },
            },
          },
        }),
      };
      service = BiliMusicService(
        minInterval: Duration.zero,
        lineProber: (url) async => url.host.startsWith('fast') ? 500000 : 20000,
        transport: (request) async {
          requests.add(request);
          final path = Uri.parse(request.url).path;
          return byPath[path] ??
              const BiliHttpResponse(
                statusCode: 404,
                data: {'code': -404, 'message': 'not found'},
              );
        },
      );
    });

    const track = BiliTrack(
      aid: 999,
      bvid: 'BV999',
      title: '周杰伦合集',
      author: '',
      durationSeconds: 7200,
    );

    test('detail returns all parts with total duration', () async {
      final detail = await service.fetchDetail(track);
      expect(detail.pages.length, 3);
      expect(detail.pages[1].part, '002. 晴天-周杰伦');
      expect(detail.totalDurationSeconds, 722);
      expect(detail.track.durationSeconds, 7200);
      // Cached: second call does not re-ask view.
      final before = requests.length;
      await service.fetchDetail(track);
      expect(requests.length, before);
    });

    test('resolve page 2 uses its cid, baseUrl first, flac last', () async {
      final resolved = await service.resolveAudio(track, pageIndex: 1);
      expect(resolved.pageIndex, 1);
      expect(resolved.page.part, contains('晴天'));
      final playurl = requests.lastWhere(
        (r) => r.url.contains('/x/player/wbi/playurl'),
      );
      expect(playurl.query['cid'], 102);
      expect(
        resolved.urls.first.host,
        'slow.example',
      ); // baseUrl first, upstream order, no probe reorder
      expect(resolved.urls.last.host, 'flac.example');
    });

    test('lyrics fall back to LRCLIB when no subtitles', () async {
      byPath['/x/player/wbi/v2'] = ok({
        'subtitle': {'subtitles': <Object?>[]},
      });
      byPath['/api/search'] = const BiliHttpResponse(
        statusCode: 200,
        data: [
          {'syncedLyrics': '[00:01.50]一群嗜血的蚂蚁\n[00:04.00]被腐肉所吸引'},
        ],
      );
      final lines = await service.fetchLyrics(
        track,
        pageIndex: 0,
        partTitle: '001. 夜曲-周杰伦',
      );
      expect(lines.length, 2);
      expect(lines.first.text, '一群嗜血的蚂蚁');
      final req = requests.lastWhere((r) => r.url.contains('lrclib'));
      expect(req.query['track_name'], '夜曲');
    });

    test('cleanSongTitle and parseLrc', () {
      expect(BiliMusicService.cleanSongTitle('001. 夜曲-周杰伦'), '夜曲');
      expect(BiliMusicService.cleanSongTitle('【无损】晴天 (官方MV)'), '晴天');
      final lines = BiliMusicService.parseLrc('[01:02.5]歌词\n[00:03]先唱');
      expect(lines.first.text, '先唱');
      expect(lines.last.atSeconds, 62.5);
    });

    test('local folders create/add/remove signed out', () async {
      final folder = await service.createLocalFolder('我的最爱');
      await service.addLocalFavorite(folder.id, track);
      await service.addLocalFavorite(folder.id, track); // dedupe
      var tracks = await service.localFolderTracks(folder.id);
      expect(tracks.length, 1);
      expect(await service.localFavoriteIdentities(), contains(track.identity));
      await service.removeLocalFavorite(folder.id, track);
      tracks = await service.localFolderTracks(folder.id);
      expect(tracks, isEmpty);
      expect((await service.localFolders()).single.title, '我的最爱');
    });

    test('remote favorite create/deal forms carry csrf', () async {
      byPath['/x/passport-login/web/qrcode/poll'] = const BiliHttpResponse(
        statusCode: 200,
        data: {
          'code': 0,
          'data': {'code': 0, 'message': '', 'refresh_token': 'rt'},
        },
        headers: {
          'set-cookie': [
            'SESSDATA=s; Path=/',
            'bili_jct=jct9; Path=/',
            'DedeUserID=42; Path=/',
          ],
        },
      );
      await service.pollQrCode('k');
      byPath['/x/v3/fav/folder/add'] = ok({
        'id': 2002,
        'title': '新歌单',
        'media_count': 0,
      });
      final folder = await service.createFolder('新歌单');
      expect(folder.id, '2002');
      final add = requests.lastWhere(
        (r) => r.url.contains('/x/v3/fav/folder/add'),
      );
      expect(add.body, contains('csrf=jct9'));
      expect(add.body, contains('title='));

      byPath['/x/v3/fav/resource/deal'] = ok({});
      await service.dealFavorite(track: track, addFolderIds: ['2002']);
      final deal = requests.lastWhere(
        (r) => r.url.contains('/x/v3/fav/resource/deal'),
      );
      expect(deal.body, contains('rid=999'));
      expect(deal.body, contains('add_media_ids=2002'));
      expect(deal.body, contains('csrf=jct9'));
    });

    test('audio relay forwards range and headers', () async {
      // Full-suite runs install a mock HttpClient (400s); use a
      // real one for this loopback relay test.
      await HttpOverrides.runZoned(
        () async {
          String? seenRange;
          String? seenReferer;
          final upstream = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          upstream.listen((request) async {
            seenRange = request.headers.value('range');
            seenReferer = request.headers.value('referer');
            request.response.statusCode = 206;
            request.response.headers.set('content-type', 'audio/mp4');
            request.response.headers.set('content-range', 'bytes 0-3/4');
            request.response.add([1, 2, 3, 4]);
            await request.response.close();
          });
          addTearDown(() => upstream.close(force: true));
          final relay = await BiliAudioRelay.open(
            Uri.parse('http://127.0.0.1:${upstream.port}/a.m4s'),
            biliPlaybackHeaders(),
          );
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          final request = await client.getUrl(relay);
          request.headers.set('Range', 'bytes=0-3');
          final response = await request.close();
          final bytes = await response.fold<List<int>>(
            [],
            (acc, chunk) => acc..addAll(chunk),
          );
          expect(response.statusCode, 206);
          expect(bytes, [1, 2, 3, 4]);
          expect(seenRange, 'bytes=0-3');
          expect(seenReferer, biliReferer);
        },
        createHttpClient: (context) =>
            _RealHttpOverrides().createHttpClient(context),
      );
    });

    test('relay always sends Range upstream (CDN 567s without)', () async {
      await HttpOverrides.runZoned(
        () async {
          String? seenRange;
          final upstream = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          upstream.listen((request) async {
            seenRange = request.headers.value('range');
            if (seenRange == null) {
              // Real CDN behaviour verified 2026-12-31.
              request.response.statusCode = 567;
              request.response.headers.set('content-type', 'text/html');
              request.response.write('<html>error</html>');
            } else {
              request.response.statusCode = 206;
              request.response.headers.set('content-type', 'audio/mp4');
              request.response.headers.set('content-range', 'bytes 0-3/4');
              request.response.add([1, 2, 3, 4]);
            }
            await request.response.close();
          });
          addTearDown(() => upstream.close(force: true));
          final relay = await BiliAudioRelay.open(
            Uri.parse('http://127.0.0.1:${upstream.port}/a.m4s'),
            biliPlaybackHeaders(cookie: 'SESSDATA=x'),
          );
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          // Player-style first request: NO Range header.
          final response = await (await client.getUrl(relay)).close();
          final bytes = await response.fold<List<int>>(
            [],
            (acc, chunk) => acc..addAll(chunk),
          );
          expect(seenRange, 'bytes=0-');
          expect(response.statusCode, 206);
          expect(bytes, [1, 2, 3, 4]);
        },
        createHttpClient: (context) =>
            _RealHttpOverrides().createHttpClient(context),
      );
    });

    test('relay fails dead line fast instead of feeding HTML', () async {
      await HttpOverrides.runZoned(
        () async {
          final upstream = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          upstream.listen((request) async {
            request.response.statusCode = 403;
            request.response.headers.set('content-type', 'text/html');
            request.response.write('<html>forbidden</html>');
            await request.response.close();
          });
          addTearDown(() => upstream.close(force: true));
          final relay = await BiliAudioRelay.open(
            Uri.parse('http://127.0.0.1:${upstream.port}/a.m4s'),
            biliPlaybackHeaders(),
          );
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          final response = await (await client.getUrl(relay)).close();
          await response.drain<void>();
          expect(response.statusCode, 502);
        },
        createHttpClient: (context) =>
            _RealHttpOverrides().createHttpClient(context),
      );
    });

    test('playback headers carry cookie only when signed in', () {
      expect(biliPlaybackHeaders().containsKey('Cookie'), isFalse);
      expect(biliPlaybackHeaders(cookie: 'SESSDATA=x')['Cookie'], 'SESSDATA=x');
    });

    test('app login candidates: scheme then https app-link', () {
      final candidates = biliAppLoginCandidates(
        'https://passport.bilibili.com/h5-app/passport/login/scan?k=1',
      );
      expect(candidates.first.scheme, 'bilibili');
      expect(candidates.last.scheme, 'https');
      expect(candidates.last.host, 'passport.bilibili.com');
    });
  });

  group('signed-out start (Jason 1.1.79)', () {
    BiliHttpResponse ok(Map<String, dynamic> data) =>
        BiliHttpResponse(statusCode: 200, data: {'code': 0, 'data': data});

    test('concurrent searches share one buvid fetch and wait for it', () async {
      SharedPreferences.setMockInitialValues({});
      var spiCalls = 0;
      final searchCookies = <String?>[];
      final service = BiliMusicService(
        minInterval: Duration.zero,
        transport: (request) async {
          final path = Uri.parse(request.url).path;
          switch (path) {
            case '/x/frontend/finger/spi':
              spiCalls++;
              await Future<void>.delayed(const Duration(milliseconds: 50));
              return ok({'b_3': 'buvid3v', 'b_4': 'buvid4v'});
            case '/x/web-interface/nav':
              return ok({
                'isLogin': false,
                'wbi_img': {
                  'img_url':
                      'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
                  'sub_url':
                      'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
                },
              });
            case '/x/web-interface/wbi/search/type':
              searchCookies.add(request.headers['Cookie']);
              return ok({'page': 1, 'numPages': 1, 'result': []});
            default:
              return const BiliHttpResponse(
                statusCode: 404,
                data: {'code': -404, 'message': 'not found'},
              );
          }
        },
      );
      await Future.wait([
        service.searchVideos('周杰伦'),
        service.searchVideos('周杰伦'),
        service.searchVideos('周杰伦'),
      ]);
      expect(spiCalls, 1, reason: 'one shared buvid fetch');
      expect(searchCookies, hasLength(3));
      for (final cookie in searchCookies) {
        expect(
          cookie,
          contains('buvid3=buvid3v'),
          reason: 'no search may go out before buvid lands',
        );
      }
    });

    test('a failed buvid fetch is retried, not latched', () async {
      SharedPreferences.setMockInitialValues({});
      var spiCalls = 0;
      final service = BiliMusicService(
        minInterval: Duration.zero,
        transport: (request) async {
          final path = Uri.parse(request.url).path;
          switch (path) {
            case '/x/frontend/finger/spi':
              spiCalls++;
              if (spiCalls == 1) throw Exception('network down');
              return ok({'b_3': 'buvid3v', 'b_4': 'buvid4v'});
            case '/x/web-interface/nav':
              return ok({
                'isLogin': false,
                'wbi_img': {
                  'img_url':
                      'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
                  'sub_url':
                      'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
                },
              });
            case '/x/web-interface/wbi/search/type':
              return ok({'page': 1, 'numPages': 1, 'result': []});
            default:
              return const BiliHttpResponse(
                statusCode: 404,
                data: {'code': -404, 'message': 'not found'},
              );
          }
        },
      );
      await service.searchVideos('周杰伦');
      expect(service.session.cookie, isNot(contains('buvid3=')));
      await service.searchVideos('周杰伦');
      expect(spiCalls, 2, reason: 'second tap retries spi');
      expect(service.session.cookie, contains('buvid3=buvid3v'));
    });

    test('audible start needs position to actually advance', () {
      expect(biliStartAdvanced(Duration.zero, Duration.zero), isFalse);
      expect(
        biliStartAdvanced(const Duration(milliseconds: 399), Duration.zero),
        isFalse,
      );
      expect(
        biliStartAdvanced(const Duration(milliseconds: 400), Duration.zero),
        isTrue,
      );
      expect(
        biliStartAdvanced(
          const Duration(seconds: 30),
          const Duration(seconds: 30),
        ),
        isFalse,
        reason: 'resume point itself is not advancement',
      );
    });
  });
}
