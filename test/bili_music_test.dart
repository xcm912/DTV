import 'package:echotv/services/bili_music_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bili音乐 phase 1 (Jason 1.1.73): WBI signing, QR-login poll
/// state machine, favorite parsing, audio-track resolution and
/// -412 messaging, all against a mock transport. Real QR scan and
/// playback are Jason's device checks.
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
}
