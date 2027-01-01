import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:echotv/services/media_server_proxy.dart';
import 'package:echotv/services/playback_tuning.dart';
import 'package:echotv/services/media_server_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, dynamic> body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

const _server = MediaServer(
  id: '1',
  name: '家里服务器',
  baseUrl: 'http://192.168.1.10:8096',
  username: 'jason',
  password: 'secret',
);

void main() {
  group('WebDAV', () {
    test('PROPFIND parses dirs/files, skips self, classifies kinds', () async {
      const xml = '''<?xml version="1.0"?>
<multistatus xmlns="DAV:">
 <response><href>/dav/</href><propstat><prop><displayname>dav</displayname>
  <resourcetype><collection/></resourcetype></prop></propstat></response>
 <response><href>/dav/%E7%94%B5%E5%BD%B1/</href><propstat><prop>
  <displayname>电影</displayname><resourcetype><collection/></resourcetype>
  </prop></propstat></response>
 <response><href>/dav/movie.mkv</href><propstat><prop>
  <displayname>movie.mkv</displayname><resourcetype/>
  <getcontentlength>1073741824</getcontentlength>
  <getcontenttype>video/x-matroska</getcontenttype></prop></propstat></response>
 <response><href>/dav/song.flac</href><propstat><prop>
  <displayname>song.flac</displayname><resourcetype/>
  <getcontenttype>audio/flac</getcontenttype></prop></propstat></response>
 <response><href>/dav/photo.jpg</href><propstat><prop>
  <displayname>photo.jpg</displayname><resourcetype/>
  <getcontenttype>image/jpeg</getcontenttype></prop></propstat></response>
</multistatus>''';
      final adapter = _MockAdapter(
        (_) => ResponseBody.fromString(
          xml,
          207,
          headers: {
            Headers.contentTypeHeader: ['application/xml'],
          },
        ),
      );
      final client = WebDavClient(
        _server.copyWith(baseUrl: 'http://192.168.1.10:5005/dav/'),
        dio: Dio()..httpClientAdapter = adapter,
      );
      final entries = await client.list();
      expect(entries.map((e) => e.name), [
        '电影',
        'movie.mkv',
        'photo.jpg',
        'song.flac',
      ]);
      expect(entries[0].kind, DavKind.directory);
      expect(entries[1].kind, DavKind.video);
      expect(entries[1].size, 1073741824);
      expect(entries[2].kind, DavKind.image);
      expect(entries[3].kind, DavKind.audio);
      final request = adapter.requests.single;
      expect(request.method, 'PROPFIND');
      expect(request.headers['Depth'], '1');
      expect(
        request.headers['Authorization'],
        'Basic ${base64Encode(utf8.encode('jason:secret'))}',
      );
      expect(client.authHeaders['Authorization'], startsWith('Basic '));
    });

    test(
      'percent-encoded displayname decodes to Chinese, href stays encoded',
      () {
        // Jason's server percent-encodes displayname itself; other clients
        // show Chinese, DTV showed %23%E5%89%A7%E9%9B%86 style names.
        const xml = '''<?xml version="1.0"?>
<multistatus xmlns="DAV:">
 <response><href>/dav/</href><propstat><prop><displayname>dav</displayname>
  <resourcetype><collection/></resourcetype></prop></propstat></response>
 <response><href>/dav/%23%E5%89%A7%E9%9B%86/</href><propstat><prop>
  <displayname>%23%E5%89%A7%E9%9B%86</displayname>
  <resourcetype><collection/></resourcetype></prop></propstat></response>
 <response><href>/dav/%5B%E5%9B%BD%E6%BC%AB%5D%20%E4%B8%80%E4%BA%BA%E4%B9%8B%E4%B8%8B%20(2025)%20%5B%E9%99%84%E5%89%A7%E5%AD%A3%5D%204K/</href>
  <propstat><prop>
  <displayname>%5B%E5%9B%BD%E6%BC%AB%5D%20%E4%B8%80%E4%BA%BA%E4%B9%8B%E4%B8%8B%20(2025)%20%5B%E9%99%84%E5%89%A7%E5%AD%A3%5D%204K</displayname>
  <resourcetype><collection/></resourcetype></prop></propstat></response>
 <response><href>/dav/%E7%94%B5%E5%BD%B1%20%E6%AD%8C%E6%9B%B2.mp3</href>
  <propstat><prop>
  <displayname>%E7%94%B5%E5%BD%B1%20%E6%AD%8C%E6%9B%B2.mp3</displayname>
  <resourcetype/><getcontenttype>audio/mpeg</getcontenttype>
  </prop></propstat></response>
 <response><href>/dav/100%2520off.mkv</href><propstat><prop>
  <displayname>100%20off.mkv</displayname><resourcetype/>
  <getcontenttype>video/x-matroska</getcontenttype></prop></propstat></response>
</multistatus>''';
        final entries = WebDavClient.parsePropfind(
          xml,
          Uri.parse('http://192.168.1.10:5005/dav/'),
        );
        final byName = {for (final e in entries) e.name: e};
        expect(byName.keys, containsAll(['#剧集', '[国漫] 一人之下 (2025) [附剧季] 4K']));
        expect(byName['电影 歌曲.mp3']?.kind, DavKind.audio);
        // A literal %20 in the real file name is not decoded away.
        expect(byName.keys, contains('100%20off.mkv'));
        // Navigation/playback hrefs remain percent-encoded.
        expect(
          byName['#剧集']!.href,
          'http://192.168.1.10:5005/dav/%23%E5%89%A7%E9%9B%86/',
        );
        expect(byName['电影 歌曲.mp3']!.href, contains('%E7%94%B5%E5%BD%B1%20'));
      },
    );

    test('audio wins over conflicting video signals (a139 flac)', () {
      DavEntry entry(String name, String href, String? type) => DavEntry(
        name: name,
        href: href,
        isDirectory: false,
        contentType: type,
      );
      // .flac name the server labels video, and a video-named
      // file the server labels audio/flac (Jason's diagnostic):
      // both are music and must reach the audio bar, never the
      // video player page.
      expect(
        entry('song.flac', 'http://h/dav/song.flac', 'video/mp4').kind,
        DavKind.audio,
      );
      expect(
        entry('movie.mkv', 'http://h/dav/movie.mkv', 'audio/flac').kind,
        DavKind.audio,
      );
      // Displayname without extension: href tail decides, case
      // and trailing space included.
      expect(
        entry('无损专辑', 'http://h/dav/album.FLAC', null).kind,
        DavKind.audio,
      );
      expect(
        entry('song.flac ', 'http://h/dav/song.flac%20', null).kind,
        DavKind.audio,
      );
      expect(
        entry('movie.mkv', 'http://h/dav/movie.mkv', 'video/x-matroska').kind,
        DavKind.video,
      );
    });

    test('base url normalization adds scheme, strips trailing slash', () {
      final server = _server.copyWith(baseUrl: '192.168.1.10:5005/dav/');
      expect(server.baseUri.toString(), 'http://192.168.1.10:5005/dav');
    });
  });

  group('Emby', () {
    _MockAdapter embyAdapter() => _MockAdapter((options) {
      final path = options.uri.path;
      if (path.endsWith('/Users/AuthenticateByName')) {
        expect((options.data as Map)['Username'], 'jason');
        return _json({
          'AccessToken': 'tok123',
          'User': {'Id': 'user1'},
        });
      }
      if (path.endsWith('/Views')) {
        return _json({
          'Items': [
            {'Id': 'lib1', 'Name': '电影', 'Type': 'CollectionFolder'},
            {'Id': 'lib2', 'Name': '剧集', 'Type': 'CollectionFolder'},
          ],
        });
      }
      if (path.endsWith('/Items') &&
          options.uri.queryParameters.containsKey('SearchTerm')) {
        return _json({
          'Items': [
            {
              'Id': 'm1',
              'Name': '云初令',
              'Type': 'Series',
              'ProductionYear': 2026,
              'ImageTags': {'Primary': 'abc'},
            },
          ],
        });
      }
      if (path.contains('/Seasons')) {
        return _json({
          'Items': [
            {'Id': 's1', 'Name': '第 1 季', 'Type': 'Season', 'IndexNumber': 1},
          ],
        });
      }
      if (path.contains('/PlaybackInfo')) {
        return _json({
          'MediaSources': [
            {'Id': 'ms1', 'SupportsDirectPlay': true},
          ],
        });
      }
      return _json({'Items': []});
    });

    test('login, views, search, seasons, direct playback url', () async {
      final adapter = embyAdapter();
      final client = EmbyClient(
        _server,
        dio: Dio()..httpClientAdapter = adapter,
      );
      final views = await client.views();
      expect(views.map((v) => v.name), ['电影', '剧集']);
      expect(views.first.isFolder, isTrue);

      final results = await client.search('云初令');
      expect(results.single.type, 'Series');
      expect(results.single.imageUrl, contains('/Items/m1/Images/Primary'));
      expect(results.single.imageUrl, contains('api_key=tok123'));

      final seasons = await client.seasons('m1');
      expect(seasons.single.type, 'Season');

      final url = await client.playbackUrl(
        const EmbyItem(id: 'ep1', name: '第1集', type: 'Episode'),
      );
      expect(url, contains('/Videos/ep1/stream'));
      expect(url, contains('static=true'));
      expect(url, contains('MediaSourceId=ms1'));
      expect(url, contains('api_key=tok123'));
      expect(client.playbackHeaders['X-Emby-Token'], 'tok123');
      // Login happens once; later calls reuse the token.
      expect(
        adapter.requests
            .where((r) => r.uri.path.endsWith('AuthenticateByName'))
            .length,
        1,
      );
    });

    test('transcode url used when direct play unsupported', () async {
      final adapter = _MockAdapter((options) {
        if (options.uri.path.endsWith('AuthenticateByName')) {
          return _json({
            'AccessToken': 'tok',
            'User': {'Id': 'u'},
          });
        }
        return _json({
          'MediaSources': [
            {
              'Id': 'ms2',
              'SupportsDirectPlay': false,
              'TranscodingUrl': '/videos/ep2/master.m3u8?api_key=tok',
            },
          ],
        });
      });
      final client = EmbyClient(
        _server,
        dio: Dio()..httpClientAdapter = adapter,
      );
      final url = await client.playbackUrl(
        const EmbyItem(id: 'ep2', name: 'x', type: 'Movie'),
      );
      expect(
        url,
        'http://192.168.1.10:8096/videos/ep2/master.m3u8?api_key=tok',
      );
    });
  });

  group('split form fields', () {
    test('buildBaseUrl assembles scheme/port/path', () {
      expect(
        MediaServer.buildBaseUrl(
          host: '192.168.1.10',
          useHttps: false,
          port: 5005,
          path: '/dav/',
        ),
        'http://192.168.1.10:5005/dav',
      );
      expect(
        MediaServer.buildBaseUrl(host: 'nas.example.com', useHttps: true),
        'https://nas.example.com',
      );
      expect(
        MediaServer.buildBaseUrl(
          host: 'nas.example.com',
          useHttps: true,
          port: 443,
          path: 'emby',
        ),
        'https://nas.example.com/emby',
      );
      expect(
        MediaServer.buildBaseUrl(
          host: '192.168.1.10',
          useHttps: false,
          port: 8096,
        ),
        'http://192.168.1.10:8096',
      );
    });

    test('pasted full URL splits into fields and rebuilds', () {
      final parts = MediaServer.splitUrl('https://nas.example.com:8920/emby/');
      expect(parts.host, 'nas.example.com');
      expect(parts.useHttps, isTrue);
      expect(parts.port, 8920);
      expect(parts.path, '/emby/');
      expect(
        MediaServer.buildBaseUrl(
          host: 'https://nas.example.com:8920/emby/',
          useHttps: false,
        ),
        'https://nas.example.com:8920/emby',
      );
      final bare = MediaServer.splitUrl('192.168.1.10:5005/dav');
      expect(bare.host, '192.168.1.10');
      expect(bare.port, 5005);
      expect(bare.path, '/dav');
    });

    test('old saved server derives form fields; json round trip', () {
      final old = _server.copyWith(
        baseUrl: 'https://nas.example.com:8920/emby',
      );
      expect(old.formFields.host, 'nas.example.com');
      expect(old.formFields.useHttps, isTrue);
      expect(old.formFields.port, 8920);
      final restored = MediaServer.fromJson(
        old
            .copyWith(
              host: 'nas.example.com',
              useHttps: true,
              port: 8920,
              path: '/emby',
              userAgent: 'DTV-Test',
            )
            .toJson(),
      );
      expect(restored.userAgent, 'DTV-Test');
      expect(restored.formFields.port, 8920);
    });

    test('user agent header sent for webdav and emby playback', () async {
      final dav = WebDavClient(_server.copyWith(userAgent: 'MyUA/1.0'));
      expect(dav.authHeaders['User-Agent'], 'MyUA/1.0');
      final adapter = _MockAdapter((options) {
        if (options.uri.path.endsWith('AuthenticateByName')) {
          expect(options.headers['User-Agent'], 'MyUA/1.0');
          return _json({
            'AccessToken': 'tok',
            'User': {'Id': 'u'},
          });
        }
        return _json({'Items': []});
      });
      final emby = EmbyClient(
        _server.copyWith(userAgent: 'MyUA/1.0'),
        dio: Dio()..httpClientAdapter = adapter,
      );
      await emby.views();
      expect(emby.playbackHeaders['User-Agent'], 'MyUA/1.0');
    });

    test('emby reverse proxy sub-path kept in transcode url', () async {
      final adapter = _MockAdapter((options) {
        if (options.uri.path.endsWith('AuthenticateByName')) {
          expect(options.uri.path, '/emby/Users/AuthenticateByName');
          return _json({
            'AccessToken': 'tok',
            'User': {'Id': 'u'},
          });
        }
        return _json({
          'MediaSources': [
            {
              'Id': 'ms',
              'SupportsDirectPlay': false,
              'TranscodingUrl': '/videos/ep9/master.m3u8?api_key=tok',
            },
          ],
        });
      });
      final client = EmbyClient(
        _server.copyWith(baseUrl: 'https://nas.example.com/emby'),
        dio: Dio()..httpClientAdapter = adapter,
      );
      final url = await client.playbackUrl(
        const EmbyItem(id: 'ep9', name: 'x', type: 'Movie'),
      );
      expect(
        url,
        'https://nas.example.com/emby/videos/ep9/master.m3u8?api_key=tok',
      );
    });
  });

  group('WebDAV playback proxy', () {
    test('auth to dav host, dropped across 302, range forwarded', () async {
      final payload = List.generate(1000, (i) => i % 251);
      String? cdnAuth;
      String? cdnRange;
      String? cdnCookie;
      // CDN on a different host name (localhost vs 127.0.0.1) like a
      // drive signed link; it rejects any Authorization header.
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        cdnAuth = request.headers.value(HttpHeaders.authorizationHeader);
        cdnRange = request.headers.value(HttpHeaders.rangeHeader);
        cdnCookie = request.headers.value(HttpHeaders.cookieHeader);
        if (cdnAuth != null) {
          request.response.statusCode = 403;
          await request.response.close();
          return;
        }
        final range = cdnRange;
        var start = 0, end = payload.length - 1;
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          start = int.parse(m.group(1)!);
          if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!);
          request.response.statusCode = 206;
          request.response.headers.set(
            'content-range',
            'bytes $start-$end/${payload.length}',
          );
        }
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      String? davAuth;
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        davAuth = request.headers.value(HttpHeaders.authorizationHeader);
        if (davAuth == null) {
          request.response.statusCode = 401;
          await request.response.close();
          return;
        }
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://localhost:${cdn.port}/signed/movie.mp4?sign=abc',
        );
        request.response.cookies.add(Cookie('session', 'xyz'));
        await request.response.close();
      });
      addTearDown(() async {
        await dav.close(force: true);
        await cdn.close(force: true);
      });

      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/dav/movie.mp4'),
        {'Authorization': 'Basic abc123'},
      );
      expect(proxyUrl.path, endsWith('/movie.mp4'));

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload.sublist(100, 200));
      expect(davAuth, 'Basic abc123');
      expect(cdnAuth, isNull);
      expect(cdnRange, 'bytes=100-199');
      expect(cdnCookie, isNull);

      // HEAD probes answer with the total length.
      final head = await client.headUrl(proxyUrl);
      final headResponse = await head.close();
      await headResponse.drain<void>();
      expect(headResponse.statusCode, 200);
      expect(headResponse.contentLength, payload.length);
    });

    // 139 (China Mobile) honours Range but answers 200 instead
    // of 206 (AlistGo/alist#4934); the relay must rewrite it or
    // the player believes the partial body starts at byte 0.
    test('139-style 200 partial body is rewritten to 206', () async {
      final payload = List.generate(1000, (i) => i % 251);
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        var start = 0, end = payload.length - 1;
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          start = int.parse(m.group(1)!);
          if (m.group(2)!.isNotEmpty) {
            end = int.parse(m.group(2)!);
            if (end >= payload.length) end = payload.length - 1;
          }
          request.response.headers.set(
            'content-range',
            'bytes $start-$end/${payload.length}',
          );
        }
        request.response.statusCode = 200; // the 139 bug
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/movie.mkv'),
        const {},
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      for (final (range, slice) in [
        ('bytes=100-199', payload.sublist(100, 200)),
        ('bytes=900-', payload.sublist(900)),
        ('bytes=-50', payload.sublist(950)),
      ]) {
        final request = await client.getUrl(proxyUrl);
        request.headers.set(HttpHeaders.rangeHeader, range);
        final response = await request.close();
        final bytes = await response.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        );
        expect(response.statusCode, 206, reason: range);
        expect(bytes, slice, reason: range);
      }
    });

    test('range-ignoring upstream is sliced, 416 retried whole', () async {
      final payload = List.generate(1000, (i) => i % 251);
      var rejectRange = false;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        if (range != null && rejectRange) {
          request.response.statusCode = 416;
          await request.response.close();
          return;
        }
        request.response.statusCode = 200;
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/movie.mkv'),
        const {},
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<List<int>> get(String range) async {
        final request = await client.getUrl(proxyUrl);
        request.headers.set(HttpHeaders.rangeHeader, range);
        final response = await request.close();
        expect(response.statusCode, 206, reason: range);
        return response.fold<List<int>>([], (all, c) => all..addAll(c));
      }

      expect(await get('bytes=100-199'), payload.sublist(100, 200));
      rejectRange = true;
      expect(await get('bytes=500-599'), payload.sublist(500, 600));
    });

    test('large reads fetch segments in parallel, in order', () async {
      final payload = List.generate(100000, (i) => i % 251);
      var inFlight = 0;
      var maxInFlight = 0;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
        inFlight--;
      });
      addTearDown(() => cdn.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      MediaServerProxy.segmentBytes = 4096;
      addTearDown(() => MediaServerProxy.segmentBytes = oldSegment);
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/movie.mkv'),
        const {},
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload);
      expect(maxInFlight, greaterThan(1));
    });

    // 1.1.57: Jason's 27.6 GB 4K screenshot — every segment
    // answered 206, data flowing, still 视频连接超时. Parallel
    // player probe requests multiplied upstream connections
    // past the pool, and repeat windows went upstream again.
    // Now: a session-wide slot budget caps upstream segment
    // downloads across all relay requests, completed windows
    // are cached, and relay activity is visible so the open
    // deadline can tell flowing from dead.
    test(
      'slow upstream: slot budget caps concurrency, repeats hit cache',
      () async {
        final payload = List.generate(200000, (i) => i % 251);
        var inFlight = 0;
        var maxInFlight = 0;
        var upstreamHits = 0;
        final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        cdn.listen((request) async {
          upstreamHits++;
          inFlight++;
          if (inFlight > maxInFlight) maxInFlight = inFlight;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final range = request.headers.value(HttpHeaders.rangeHeader)!;
          final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
          final start = int.parse(m.group(1)!);
          final end = int.parse(m.group(2)!);
          request.response.statusCode = 206;
          request.response.headers.set(
            'content-range',
            'bytes $start-$end/${payload.length}',
          );
          request.response.contentLength = end - start + 1;
          request.response.add(payload.sublist(start, end + 1));
          await request.response.close();
          inFlight--;
        });
        addTearDown(() => cdn.close(force: true));
        final oldSegment = MediaServerProxy.segmentBytes;
        final oldFirst = MediaServerProxy.firstChunkBytes;
        final oldConcurrency = MediaServerProxy.segmentConcurrency;
        MediaServerProxy.segmentBytes = 4096;
        MediaServerProxy.firstChunkBytes = 4096;
        MediaServerProxy.segmentConcurrency = 3;
        addTearDown(() {
          MediaServerProxy.segmentBytes = oldSegment;
          MediaServerProxy.firstChunkBytes = oldFirst;
          MediaServerProxy.segmentConcurrency = oldConcurrency;
        });
        final proxyUrl = await MediaServerProxy.open(
          Uri.parse('http://127.0.0.1:${cdn.port}/movie.mp4'),
          const {},
          knownLength: payload.length,
        );
        expect(MediaServerProxy.isRelayUrl(proxyUrl), isTrue);
        expect(
          MediaServerProxy.isRelayUrl(
            Uri.parse('http://127.0.0.1:9/other/movie.mp4'),
          ),
          isFalse,
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        Future<List<int>> get(String range) async {
          final request = await client.getUrl(proxyUrl);
          request.headers.set(HttpHeaders.rangeHeader, range);
          final response = await request.close();
          return response.fold<List<int>>([], (all, c) => all..addAll(c));
        }

        // Four concurrent probe-style requests at different
        // offsets share the 3-slot budget instead of each
        // spawning its own segment downloads.
        final results = await Future.wait([
          get('bytes=0-'),
          get('bytes=50000-'),
          get('bytes=100000-'),
          get('bytes=150000-'),
        ]);
        expect(results[0], payload);
        expect(results[1], payload.sublist(50000));
        expect(results[3], payload.sublist(150000));
        expect(maxInFlight, lessThanOrEqualTo(3));
        expect(maxInFlight, greaterThan(1));
        expect(
          MediaServerProxy.relayFlowing(const Duration(seconds: 4)),
          isTrue,
        );

        // Repeat of the same window: served from the segment
        // cache, zero new upstream hits.
        final hitsBefore = upstreamHits;
        expect(await get('bytes=0-'), payload);
        expect(upstreamHits, hitsBefore);
      },
    );


    // 1.1.61: Jason's Baidu film died minutes in — signed
    // link expiry / throttle 403s mid-stream burned the
    // monotonic header-strategy budget (4 lifetime advances)
    // and the next refusal was fed to the player as a hard
    // failure. Strategies now cycle within the segment
    // fetch and feeds resume more times, so a refusal wave
    // costs a re-resolve, never the stream.
    test('mid-stream 403 wave re-resolves and keeps supplying', () async {
      final payload = List.generate(100000, (i) => i % 251);
      var refusalsLeft = 9;
      var served = 0;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        if (refusalsLeft > 0) {
          refusalsLeft--;
          request.response.statusCode = 403;
          request.response.headers.contentType = ContentType.text;
          request.response.write('link expired');
          await request.response.close();
          return;
        }
        served++;
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      // AList-style: WebDAV host 302s to the drive CDN, so a
      // refusal re-resolves through the dav host for a fresh
      // signed link (different authority, like Jason's LAN
      // AList → baidupcs).
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://localhost:${cdn.port}/signed/movie.mp4?sign=fresh',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      final oldFirst = MediaServerProxy.firstChunkBytes;
      final oldConcurrency = MediaServerProxy.segmentConcurrency;
      MediaServerProxy.segmentBytes = 4096;
      MediaServerProxy.firstChunkBytes = 4096;
      MediaServerProxy.segmentConcurrency = 2;
      addTearDown(() {
        MediaServerProxy.segmentBytes = oldSegment;
        MediaServerProxy.firstChunkBytes = oldFirst;
        MediaServerProxy.segmentConcurrency = oldConcurrency;
      });
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/dav/baidu/movie.mp4'),
        const {},
        knownLength: payload.length,
      );
      expect(MediaServerProxy.lastDriveLabel, '百度网盘');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload);
      expect(served, greaterThan(0));
    });

    // 1.1.58: Jason's 1.1.57 screenshots — Baidu segments
    // landing yet timing out, and a LAN file whose chain
    // showed only the 1-byte probe. Root causes: the iOS
    // compatibility kernel wraps the relay URL in a
    // dtv-video-compatibility: URI the activity deadline
    // never matched; single reads never noted activity; and
    // the 206 headers waited on the first upstream segment,
    // past the kernels' own read timeouts. Now the wrapped
    // URL is recognised, headers go out before the first
    // segment lands (probe-confirmed media + known total),
    // and relay requests/bytes are counted for the failure
    // page.
    test('headers first, wrapped relay url, request counting', () async {
      final payload = List.generate(300000, (i) => i % 251);
      var upstreamDelay = Duration.zero;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        if (upstreamDelay > Duration.zero) {
          await Future<void>.delayed(upstreamDelay);
        }
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        request.response.headers.set(
          'content-type',
          'application/octet-stream',
        );
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/movie.mp4'),
        const {},
        knownLength: payload.length,
      );
      // Probe (bytes=0-0) confirms media, as in the app.
      expect(await MediaServerProxy.probe(proxyUrl), isNull);
      // The MPV-kernel wrapped form is still a relay URL.
      final wrapped = Uri(
        scheme: 'dtv-video-compatibility',
        queryParameters: {'url': proxyUrl.toString()},
      );
      expect(MediaServerProxy.isRelayUrl(wrapped), isTrue);
      expect(
        MediaServerProxy.isRelayUrl(
          Uri(
            scheme: 'dtv-video-compatibility',
            queryParameters: {'url': 'https://example.com/x.mp4'},
          ),
        ),
        isFalse,
      );

      // Upstream now takes 800 ms to answer headers; the
      // relay's 206 headers must reach the player first.
      upstreamDelay = const Duration(milliseconds: 800);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final watch = Stopwatch()..start();
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final headerMs = watch.elapsedMilliseconds;
      expect(response.statusCode, 206);
      expect(headerMs, lessThan(600));
      expect(
        response.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 0-${payload.length - 1}/${payload.length}',
      );
      // octet-stream upstream label corrected by extension.
      expect(
        response.headers.contentType?.mimeType,
        'video/mp4',
      );
      final bytes = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      expect(bytes, payload);
      // Failure-page stats: player request counted, bytes
      // served, activity fresh.
      expect(MediaServerProxy.relayRequests, greaterThanOrEqualTo(1));
      expect(MediaServerProxy.bytesRelayed, greaterThan(0));
      expect(
        MediaServerProxy.relayStats(
          openElapsed: const Duration(seconds: 3),
          kernel: 'iOS系统',
        ),
        contains('中转请求'),
      );
      // A small single read after the probe also flows and
      // notes activity (the LAN screenshot shape).
      upstreamDelay = Duration.zero;
      final small = await client.getUrl(proxyUrl);
      small.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      final smallResponse = await small.close();
      expect(smallResponse.statusCode, 206);
      expect(
        await smallResponse.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        ),
        payload.sublist(0, 2),
      );
      expect(
        MediaServerProxy.relayFlowing(const Duration(seconds: 4)),
        isTrue,
      );
    });

    // 1.1.55: segments reuse the resolved CDN link and shared
    // connections instead of re-resolving through the WebDAV
    // server per segment — at 512 KiB segments that setup cost
    // capped relay throughput below 4K bitrates.
    test('segments reuse resolved CDN link, dav hit once', () async {
      final payload = List.generate(200000, (i) => i % 251);
      var davHits = 0;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        davHits++;
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/movie.mkv?sign=abc',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      MediaServerProxy.segmentBytes = 4096;
      addTearDown(() => MediaServerProxy.segmentBytes = oldSegment);
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/dav/movie.mkv'),
        const {'authorization': 'Basic abc'},
        knownLength: payload.length,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      expect(bytes, payload);
      // ~50 segments, one WebDAV resolution.
      expect(davHits, 1);
    });

    // 139 variant: 200 + partial Content-Length and NO
    // Content-Range at all. Without the known listing size the
    // first segment masquerades as the whole file (1.1.49).
    test(
      '139-style 200 partial without Content-Range uses known length',
      () async {
        final payload = List.generate(100000, (i) => i % 251);
        final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        cdn.listen((request) async {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          var start = 0, end = payload.length - 1;
          if (range != null) {
            final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
            start = int.parse(m.group(1)!);
            if (m.group(2)!.isNotEmpty) {
              end = int.parse(m.group(2)!);
              if (end >= payload.length) end = payload.length - 1;
            }
          }
          request.response.statusCode = 200;
          request.response.headers.contentType = ContentType(
            'application',
            'octet-stream',
          );
          request.response.contentLength = end - start + 1;
          request.response.add(payload.sublist(start, end + 1));
          await request.response.close();
        });
        addTearDown(() => cdn.close(force: true));
        final oldSegment = MediaServerProxy.segmentBytes;
        MediaServerProxy.segmentBytes = 4096;
        addTearDown(() => MediaServerProxy.segmentBytes = oldSegment);
        final proxyUrl = await MediaServerProxy.open(
          Uri.parse('http://127.0.0.1:${cdn.port}/movie.mkv'),
          const {},
          knownLength: payload.length,
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        // Open-ended read crosses many segments; whole file arrives.
        var request = await client.getUrl(proxyUrl);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
        var response = await request.close();
        expect(response.statusCode, 206);
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-${payload.length - 1}/${payload.length}',
        );
        expect(response.headers.contentType?.mimeType, 'video/x-matroska');
        var bytes = await response.fold<List<int>>(
          [],
          (all, c) => all..addAll(c),
        );
        expect(bytes, payload);
        // Bounded mid-file window and HEAD total.
        request = await client.getUrl(proxyUrl);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=50000-50099');
        response = await request.close();
        expect(response.statusCode, 206);
        bytes = await response.fold<List<int>>([], (all, c) => all..addAll(c));
        expect(bytes, payload.sublist(50000, 50100));
        final head = await (await client.headUrl(proxyUrl)).close();
        await head.drain<void>();
        expect(head.contentLength, payload.length);
        expect(await MediaServerProxy.probe(proxyUrl), isNull);
      },
    );

    // 1.1.50: a139 gets a single-connection policy with a small
    // first chunk (six parallel re-resolutions could be refused
    // or stall past the player's first-byte timeout), and the
    // upstream shape is recorded for the failure page.
    test('a139 path uses serial segments and small first chunk', () async {
      final payload = List.generate(100000, (i) => i % 251);
      var inFlight = 0;
      var maxInFlight = 0;
      String? firstRange;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final range = request.headers.value(HttpHeaders.rangeHeader);
        firstRange ??= range;
        var start = 0, end = payload.length - 1;
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          start = int.parse(m.group(1)!);
          if (m.group(2)!.isNotEmpty) {
            end = int.parse(m.group(2)!);
            if (end >= payload.length) end = payload.length - 1;
          }
        }
        // 139-style: 200, partial length, no Content-Range.
        request.response.statusCode = 200;
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
        inFlight--;
      });
      addTearDown(() => cdn.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      final oldFirst = MediaServerProxy.firstChunkBytes;
      MediaServerProxy.segmentBytes = 4096;
      MediaServerProxy.firstChunkBytes = 1024;
      addTearDown(() {
        MediaServerProxy.segmentBytes = oldSegment;
        MediaServerProxy.firstChunkBytes = oldFirst;
      });
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/a139/movie.mkv'),
        const {},
        knownLength: payload.length,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload);
      expect(maxInFlight, 1);
      expect(firstRange, 'bytes=0-1023');
      expect(MediaServerProxy.lastUpstreamShape, contains('139策略'));
      expect(MediaServerProxy.lastUpstreamShape, contains('状态200'));
    });

    test('stalled upstream fails with a recorded diagnostic', () async {
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        request.response.statusCode = 206;
        request.response.headers.set('content-range', 'bytes 0-9999/10000');
        request.response.contentLength = 10000;
        request.response.add(List.filled(100, 7));
        await request.response.flush();
        // Then hang: no more data ever arrives.
        await Future<void>.delayed(const Duration(seconds: 30));
        try {
          await request.response.close();
        } catch (_) {}
      });
      addTearDown(() => cdn.close(force: true));
      final oldStall = MediaServerProxy.upstreamStallTimeout;
      MediaServerProxy.upstreamStallTimeout = const Duration(milliseconds: 300);
      addTearDown(() => MediaServerProxy.upstreamStallTimeout = oldStall);
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/a139/movie.mkv'),
        const {},
        knownLength: 10000,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final body = await response
          .transform(utf8.decoder)
          .join()
          .catchError((Object _) => '');
      expect(response.statusCode, greaterThanOrEqualTo(400));
      expect('${MediaServerProxy.lastDiagnostic}$body', contains('停滞'));
    });

    test('upstream refusal surfaces a readable diagnostic', () async {
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        request.response.statusCode = 403;
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/movie.mkv'),
        const {},
        knownLength: 1000,
      );
      final diagnostic = await MediaServerProxy.probe(proxyUrl);
      expect(diagnostic, contains('403'));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(proxyUrl)).close();
      final body = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 403);
      expect(body, contains('403'));
    });

    // 1.1.51, Jason's a139 diagnostic: standard 206 segment at a
    // large offset, audio/flac label, LAN host (AList proxied it
    // itself, no redirect, no 139 policy). The player still
    // timed out because the segment was buffered whole before
    // any byte reached it. First chunk is now small for every
    // drive and segments stream as they land.
    test(
      'large-offset seek streams first chunk before segment lands',
      () async {
        final payload = List.generate(300000, (i) => i % 251);
        final release = Completer<void>();
        String? firstRange;
        var firstServed = false;
        final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        cdn.listen((request) async {
          final range = request.headers.value(HttpHeaders.rangeHeader)!;
          firstRange ??= range;
          final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
          final start = int.parse(m.group(1)!);
          final end = int.parse(m.group(2)!);
          request.response.statusCode = 206;
          request.response.headers.set(
            'content-range',
            'bytes $start-$end/${payload.length}',
          );
          // Mislabeled like Jason's answer; relay must correct it
          // from the .mkv extension for the video player.
          request.response.headers.contentType = ContentType('audio', 'flac');
          request.response.contentLength = end - start + 1;
          if (!firstServed) {
            firstServed = true;
            // Dart's HttpServer otherwise buffers the half chunk
            // despite flush(); a real CDN pushes it on the wire.
            request.response.bufferOutput = false;
            // Half the first chunk now, the rest only after the
            // test proves the player already received bytes.
            final half = (end - start + 1) ~/ 2;
            request.response.add(payload.sublist(start, start + half));
            await request.response.flush();
            await release.future;
            request.response.add(payload.sublist(start + half, end + 1));
          } else {
            request.response.add(payload.sublist(start, end + 1));
          }
          await request.response.close();
        });
        addTearDown(() => cdn.close(force: true));
        final oldSegment = MediaServerProxy.segmentBytes;
        final oldFirst = MediaServerProxy.firstChunkBytes;
        MediaServerProxy.segmentBytes = 4096;
        MediaServerProxy.firstChunkBytes = 1024;
        addTearDown(() {
          MediaServerProxy.segmentBytes = oldSegment;
          MediaServerProxy.firstChunkBytes = oldFirst;
          if (!release.isCompleted) release.complete();
        });
        // No 139 in the path: the gentle first chunk must apply
        // even when the drive policy cannot be recognised.
        final proxyUrl = await MediaServerProxy.open(
          Uri.parse('http://127.0.0.1:${cdn.port}/dav/movie.mkv'),
          const {},
          knownLength: payload.length,
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final request = await client.getUrl(proxyUrl);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=216000-');
        final response = await request.close().timeout(
          const Duration(seconds: 5),
        );
        expect(response.statusCode, 206);
        expect(response.headers.contentType?.mimeType, 'video/x-matroska');
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 216000-${payload.length - 1}/${payload.length}',
        );
        final received = <int>[];
        final firstChunk = Completer<void>();
        final done = response.listen((chunk) {
          received.addAll(chunk);
          if (!firstChunk.isCompleted) firstChunk.complete();
        });
        // Bytes arrive while upstream still holds the rest of the
        // first segment: streaming, not whole-segment buffering.
        await firstChunk.future.timeout(const Duration(seconds: 5));
        expect(received.length, greaterThan(0));
        expect(received.length, lessThan(payload.length - 216000));
        release.complete();
        await done.asFuture<void>().timeout(const Duration(seconds: 10));
        expect(received, payload.sublist(216000));
        expect(firstRange, 'bytes=216000-217023');
        expect(MediaServerProxy.lastUpstreamShape, contains('直连上游'));
      },
    );

    // A segment closed early with bytes still owed must resume
    // from where it stopped; before 1.1.51 the relay silently
    // truncated the stream under a longer promised
    // Content-Length and the player hung until its timeout.
    test('short segment resumes instead of truncating', () async {
      final payload = List.generate(100000, (i) => i % 251);
      final ranges = <String>[];
      var truncated = false;
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        ranges.add(range);
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        if (!truncated && start >= 1024) {
          // Close after half the segment, honestly reporting the
          // short length: bytes are still owed past this point.
          truncated = true;
          final half = (end - start + 1) ~/ 2;
          request.response.contentLength = half;
          request.response.add(payload.sublist(start, start + half));
        } else {
          request.response.contentLength = end - start + 1;
          request.response.add(payload.sublist(start, end + 1));
        }
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      final oldFirst = MediaServerProxy.firstChunkBytes;
      MediaServerProxy.segmentBytes = 4096;
      MediaServerProxy.firstChunkBytes = 1024;
      addTearDown(() {
        MediaServerProxy.segmentBytes = oldSegment;
        MediaServerProxy.firstChunkBytes = oldFirst;
      });
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${cdn.port}/a139/movie.mkv'),
        const {},
        knownLength: payload.length,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload);
      // The truncated segment (1024-5119) resumed at its midpoint.
      expect(ranges, contains('bytes=3072-5119'));
    });

    // 1.1.51, Jason's second a139 diagnostic: mcloud.139.com
    // answered the first segment 200 text/plain 5732 bytes, no
    // Content-Range — an anti-leech page, not media. The relay
    // must not feed it to the player: it captures the body for
    // the diagnostic and retries on a fresh signed link with a
    // different Referer/Origin/UA strategy.
    test('139 text/plain error page retries with another strategy', () async {
      final payload = List.generate(100000, (i) => i % 251);
      final referers = <String?>[];
      final queries = <String>[];
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        referers.add(request.headers.value(HttpHeaders.refererHeader));
        queries.add(request.uri.query);
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!);
        if (request.headers.value(HttpHeaders.refererHeader) != null) {
          // Anti-leech page while a Referer is present, with a
          // token-like run that must be sanitised out.
          request.response.statusCode = 200;
          request.response.headers.contentType = ContentType.text;
          final body =
              'error: invalid referer token=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
          request.response.contentLength = body.length;
          request.response.write(body);
          await request.response.close();
          return;
        }
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-$end/${payload.length}',
        );
        request.response.headers.contentType = ContentType(
          'video',
          'x-matroska',
        );
        request.response.contentLength = end - start + 1;
        request.response.add(payload.sublist(start, end + 1));
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/movie.mkv'
          '?sign=abc%2Fdef%3D&expire=999',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final oldSegment = MediaServerProxy.segmentBytes;
      final oldFirst = MediaServerProxy.firstChunkBytes;
      MediaServerProxy.segmentBytes = 4096;
      MediaServerProxy.firstChunkBytes = 1024;
      addTearDown(() {
        MediaServerProxy.segmentBytes = oldSegment;
        MediaServerProxy.firstChunkBytes = oldFirst;
      });
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie.mkv'),
        const {},
        knownLength: payload.length,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(response.statusCode, 206);
      expect(bytes, payload);
      // First attempt carried the drive referer, the retry that
      // succeeded carried none; the signed query was untouched.
      expect(referers.first, 'https://yun.139.com/');
      expect(referers, contains(null));
      expect(queries.toSet(), {'sign=abc%2Fdef%3D&expire=999'});
    });

    test('all strategies refused: diagnosed 502 with sanitised body', () async {
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var hits = 0;
      cdn.listen((request) async {
        hits++;
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.text;
        final body =
            '{"code":403,"msg":"link expired",'
            '"url":"https://mcloud.139.com/x?sign=SECRETTOKEN0123456789ABCDEF"}';
        request.response.contentLength = body.length;
        request.response.write(body);
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/movie.mkv?sign=abc',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie.mkv'),
        const {},
        knownLength: 236949636,
      );
      // Probe learns the failure and reports the body summary.
      final diagnostic = await MediaServerProxy.probe(proxyUrl);
      expect(diagnostic, contains('link expired'));
      expect(diagnostic, isNot(contains('SECRETTOKEN')));
      expect(hits, greaterThan(1)); // strategies were tried
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(proxyUrl);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-262143');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      // Never the error page dressed as media.
      expect(response.statusCode, 502);
      expect(body, contains('非媒体数据'));
      expect(body, contains('link expired'));
      expect(body, isNot(contains('SECRETTOKEN')));
    });
    // 1.1.53, Jason's a139 diagnostic body: #EXTM3U master
    // playlist with a separate audio rendition — 139 returns a
    // transcoded HLS stream, not file bytes. The relay must
    // recognise it (probe passes), rewrite every URI to relay
    // sub-resources, and fetch variant/segment/key with the
    // header strategy and signed query untouched.
    test('139 HLS master playlist is rewritten and relayed', () async {
      final segment = List.generate(5000, (i) => i % 251);
      final seen = <String, Map<String, String?>>{};
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        seen[request.uri.path] = {
          'query': request.uri.query,
          'referer': request.headers.value(HttpHeaders.refererHeader),
          'range': request.headers.value(HttpHeaders.rangeHeader),
        };
        final path = request.uri.path;
        void text(String body) {
          request.response.statusCode = 200;
          // 139 labels playlists text/plain.
          request.response.headers.contentType = ContentType.text;
          request.response.contentLength = body.length;
          request.response.write(body);
        }

        if (path == '/signed/master.m3u8') {
          text(
            '#EXTM3U\n#EXT-X-VERSION:4\n'
            '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",LANGUAGE="und",'
            'NAME="audio1",DEFAULT=YES,AUTOSELECT=YES,'
            'URI="stream/0/audio.m3u8?sign=aud%2F1"\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=3000000,'
            'CODECS="avc1.4D4003,mp4a.40.2",RESOLUTION=1920x1080,'
            'AUDIO="aac"\n'
            'stream/0/video.m3u8?sign=vid%2F2\n',
          );
        } else if (path == '/signed/stream/0/video.m3u8') {
          text(
            '#EXTM3U\n#EXT-X-VERSION:4\n#EXT-X-TARGETDURATION:10\n'
            '#EXT-X-MAP:URI="init.mp4?sign=map1"\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="key.bin?sign=key1",IV=0x01\n'
            '#EXTINF:10.0,\nseg0.ts?sign=seg1\n'
            '#EXTINF:10.0,\n'
            'http://127.0.0.1:${cdn.port}/signed/abs/seg1.ts?sign=seg2\n'
            '#EXT-X-ENDLIST\n',
          );
        } else if (path == '/signed/stream/0/audio.m3u8') {
          text(
            '#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
            '#EXTINF:10.0,\na0.aac?sign=audseg\n#EXT-X-ENDLIST\n',
          );
        } else if (path.endsWith('.ts') || path.endsWith('.aac')) {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          final m = range == null
              ? null
              : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m == null ? 0 : int.parse(m.group(1)!);
          final end = (m == null || m.group(2)!.isEmpty)
              ? segment.length - 1
              : int.parse(m.group(2)!);
          request.response.statusCode = 206;
          request.response.headers.set(
            'content-range',
            'bytes $start-$end/${segment.length}',
          );
          request.response.headers.contentType = ContentType('video', 'mp2t');
          request.response.contentLength = end - start + 1;
          request.response.add(segment.sublist(start, end + 1));
        } else {
          // init.mp4 / key.bin
          request.response.statusCode = 200;
          request.response.headers.contentType = ContentType.binary;
          request.response.contentLength = 4;
          request.response.add([1, 2, 3, 4]);
        }
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/master.m3u8?sign=master1',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie.mp4'),
        const {},
        knownLength: 236949636,
      );
      // Probe (Range bytes=0-0) sees the playlist and passes.
      expect(await MediaServerProxy.probe(proxyUrl), isNull);
      expect(MediaServerProxy.isHls(proxyUrl), isTrue);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<(int, String?, String)> get(Uri url, {String? range}) async {
        final request = await client.getUrl(url);
        if (range != null) {
          request.headers.set(HttpHeaders.rangeHeader, range);
        }
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        return (
          response.statusCode,
          response.headers.contentType?.mimeType,
          body,
        );
      }

      // Range request on the master gets the whole rewritten
      // playlist, 200 + mpegurl, rendition preserved.
      final (status, mime, master) = await get(
        proxyUrl,
        range: 'bytes=0-262143',
      );
      expect(status, 200);
      expect(mime, 'application/vnd.apple.mpegurl');
      expect(master, contains('#EXT-X-MEDIA:TYPE=AUDIO'));
      expect(master, isNot(contains('stream/0/')));
      final uris = RegExp(
        r'URI="([^"]+)"',
      ).allMatches(master).map((m) => m.group(1)!).toList();
      final lines = master
          .split('\n')
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      expect(uris.single, contains('/hls/'));
      expect(uris.single, endsWith('/audio.m3u8'));
      expect(lines.single, endsWith('/video.m3u8'));

      Uri resolve(String path) => proxyUrl.resolve(path);
      // Audio rendition playlist rewrites its segment too.
      final (_, _, audio) = await get(resolve(uris.single));
      expect(audio, contains('/hls/'));
      expect(audio, contains('a0.aac'));
      // Variant playlist: map/key/relative+absolute segments.
      final (_, _, variant) = await get(resolve(lines.single));
      expect(variant, contains('URI="/'));
      expect(variant, contains('init.mp4'));
      expect(variant, contains('key.bin'));
      expect(variant, isNot(contains('sign=')));
      final segLine = variant
          .split('\n')
          .firstWhere((l) => l.endsWith('seg0.ts'));
      // Segment bytes relay with Range and strategy headers;
      // the signed query reached the CDN untouched.
      final segRequest = await client.getUrl(resolve(segLine));
      segRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final segResponse = await segRequest.close();
      final segBytes = await segResponse.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(segResponse.statusCode, 206);
      expect(segBytes, segment.sublist(100, 200));
      expect(seen['/signed/stream/0/seg0.ts']?['query'], 'sign=seg1');
      expect(seen['/signed/stream/0/seg0.ts']?['referer'], isNotNull);
      expect(seen['/signed/stream/0/video.m3u8']?['query'], 'sign=vid%2F2');
      expect(seen['/signed/stream/0/audio.m3u8']?['query'], 'sign=aud%2F1');
    });

    // 1.1.56, Jason: a139 clarity always low, even for 4K
    // files. The whole transcoded ladder reached the player
    // and adaptive logic parked on a low rung. The relay must
    // hand over only the highest variant with its paired
    // audio rendition.
    test('139 master keeps only the highest variant', () async {
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final body = request.uri.path.endsWith('master.m3u8')
            ? '#EXTM3U\n#EXT-X-VERSION:4\n'
                  '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac-low",'
                  'NAME="low",DEFAULT=YES,URI="stream/low/audio.m3u8?s=a1"\n'
                  '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac-high",'
                  'NAME="high",DEFAULT=YES,URI="stream/high/audio.m3u8?s=a2"\n'
                  '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",'
                  'NAME="zh",URI="subs/zh.m3u8?s=s1"\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=800000,'
                  'CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,'
                  'AUDIO="aac-low"\n'
                  'stream/low/video.m3u8?s=v1\n'
                  '#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,'
                  'RESOLUTION=640x360,URI="stream/low/iframe.m3u8?s=i1"\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=3000000,'
                  'CODECS="avc1.4D4003,mp4a.40.2",RESOLUTION=1920x1080,'
                  'AUDIO="aac-high",SUBTITLES="subs"\n'
                  'stream/high/video.m3u8?s=v2\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=1500000,'
                  'CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,'
                  'AUDIO="aac-low"\n'
                  'stream/mid/video.m3u8?s=v3\n'
            : '#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
                  '#EXTINF:10.0,\nseg0.ts?s=seg\n#EXT-X-ENDLIST\n';
        request.response.headers.contentType = ContentType.text;
        request.response.contentLength = body.length;
        request.response.write(body);
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/master.m3u8?s=m1',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie-4k.mp4'),
        const {},
        knownLength: 900000000,
      );
      expect(await MediaServerProxy.probe(proxyUrl), isNull);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(proxyUrl)).close();
      final master = await response.transform(utf8.decoder).join();
      // Only the 1080p rung survives; low/mid and I-frame gone.
      expect(master, contains('RESOLUTION=1920x1080'));
      expect(master, isNot(contains('640x360')));
      expect(master, isNot(contains('1280x720')));
      expect(master, isNot(contains('I-FRAME')));
      expect(RegExp(r'#EXT-X-STREAM-INF').allMatches(master).length, 1);
      // Paired audio + subtitles kept, unreferenced audio gone.
      expect(master, contains('GROUP-ID="aac-high"'));
      expect(master, contains('GROUP-ID="subs"'));
      expect(master, isNot(contains('aac-low')));
      // Relative URIs still rewritten to relay sub-resources.
      expect(master, isNot(contains('stream/high/')));
      expect(master, contains('/hls/'));
      final variantLine = master
          .split('\n')
          .firstWhere((l) => l.endsWith('video.m3u8'));
      final variantResponse = await (await client.getUrl(
        proxyUrl.resolve(variantLine),
      )).close();
      final variant = await variantResponse.transform(utf8.decoder).join();
      expect(variant, contains('seg0.ts'));
      expect(variant, contains('/hls/'));
      // Ceiling recorded for the playback-info panel.
      expect(MediaServerProxy.lastHlsVariant, contains('1920x1080'));
      expect(MediaServerProxy.lastHlsVariant, contains('3.0 Mbps'));
      expect(MediaServerProxy.lastHlsVariant, contains('共 3 档'));
    });

    test('openProbed names 139 HLS playlist.m3u8 and supplies segments',
        () async {
      // Jason 1.1.82 a139 diagnostic: playlist 200/4346
      // text/plain, player opened 0s, one relay request, 0MB
      // supplied. The call sites checked isHls before probing,
      // so the player got movie.mkv serving a playlist and
      // ExoPlayer rejected it without asking for the variant.
      // openProbed must probe first, rename, and the whole
      // master -> variant -> segment chain must supply bytes.
      final segment = List<int>.generate(4096, (i) => i % 251);
      for (var i = 0; i < segment.length; i += 188) {
        segment[i] = 0x47;
      }
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final path = request.uri.path;
        if (path.endsWith('master.m3u8') || path.endsWith('video.m3u8')) {
          final body = path.endsWith('master.m3u8')
              ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3000000,'
                    'RESOLUTION=1920x1080\nvideo.m3u8?sign=v1\n'
              : '#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:10.0,\n'
                    'seg0.ts?sign=s1\n#EXT-X-ENDLIST\n';
          request.response.headers.contentType = ContentType.text;
          request.response.contentLength = body.length;
          request.response.write(body);
        } else {
          request.response.headers.contentType =
              ContentType('video', 'mp2t');
          request.response.contentLength = segment.length;
          request.response.add(segment);
        }
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/master.m3u8?sign=m1',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final probed = await MediaServerProxy.openProbed(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie.mkv'),
        const {},
        knownLength: 236949636,
      );
      expect(probed.diagnostic, isNull);
      expect(probed.url.path, endsWith('/playlist.m3u8'));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> getText(Uri url) async {
        final response = await (await client.getUrl(url)).close();
        expect(response.statusCode, 200);
        return response.transform(utf8.decoder).join();
      }

      final master = await getText(probed.url);
      expect(master, contains('/hls/'));
      // Playlist bytes count as supplied (diagnostic honesty).
      expect(MediaServerProxy.bytesRelayed, greaterThan(0));
      final variantLine = master
          .split('\n')
          .firstWhere((l) => l.endsWith('video.m3u8'));
      final variant = await getText(probed.url.resolve(variantLine));
      final segLine = variant
          .split('\n')
          .firstWhere((l) => l.endsWith('seg0.ts'));
      final segResponse =
          await (await client.getUrl(probed.url.resolve(segLine))).close();
      final segBytes = await segResponse.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(segResponse.statusCode, 200);
      expect(segBytes, segment);
    });

    test('139 segment 200 octet-stream gets a playable shape', () async {
      // Jason's 1.1.53 diagnostic: player asked bytes=0-, 139
      // answered 200, no Content-Range, 595396 octet-stream
      // bytes, and the relay answered a range-less chunked 206
      // the player stalled on. Extensionless TS segment here.
      final segment = List<int>.generate(595396, (i) => i % 251);
      for (var i = 0; i < segment.length; i += 188) {
        segment[i] = 0x47; // TS sync byte
      }
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        final path = request.uri.path;
        if (path.endsWith('master.m3u8') || path.endsWith('video.m3u8')) {
          final body = path.endsWith('master.m3u8')
              ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3000000\n'
                    'video.m3u8?sign=v1\n'
              : '#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:10.0,\n'
                    'segdata?sign=s1\n#EXT-X-ENDLIST\n';
          request.response.headers.contentType = ContentType.text;
          request.response.contentLength = body.length;
          request.response.write(body);
        } else {
          // 139 ignores Range: whole segment, 200, octet-stream.
          request.response.statusCode = 200;
          request.response.headers.contentType = ContentType.binary;
          request.response.contentLength = segment.length;
          request.response.add(segment);
        }
        await request.response.close();
      });
      addTearDown(() => cdn.close(force: true));
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      dav.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdn.port}/signed/master.m3u8?sign=m1',
        );
        await request.response.close();
      });
      addTearDown(() => dav.close(force: true));
      final proxyUrl = await MediaServerProxy.open(
        Uri.parse('http://127.0.0.1:${dav.port}/a139/movie.mp4'),
        const {},
        knownLength: 236949636,
      );
      expect(await MediaServerProxy.probe(proxyUrl), isNull);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> getText(Uri url) async {
        final response = await (await client.getUrl(url)).close();
        return response.transform(utf8.decoder).join();
      }

      final master = await getText(proxyUrl);
      final variantLine = master
          .split('\n')
          .firstWhere((l) => l.endsWith('video.m3u8'));
      final variant = await getText(proxyUrl.resolve(variantLine));
      final segLine = variant
          .split('\n')
          .firstWhere((l) => l.contains('/hls/') && !l.startsWith('#'));
      final segUrl = proxyUrl.resolve(segLine);

      // Open range from 0: plain 200, exact length, TS type.
      final open = await client.getUrl(segUrl);
      open.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final openResponse = await open.close();
      final openBytes = await openResponse.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(openResponse.statusCode, 200);
      expect(openResponse.contentLength, segment.length);
      expect(openResponse.headers.contentType?.mimeType, 'video/mp2t');
      expect(openBytes, segment);

      // Bounded window: real 206 with synthesised Content-Range.
      final bounded = await client.getUrl(segUrl);
      bounded.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final boundedResponse = await bounded.close();
      final boundedBytes = await boundedResponse.fold<List<int>>(
        [],
        (all, c) => all..addAll(c),
      );
      expect(boundedResponse.statusCode, 206);
      expect(
        boundedResponse.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 100-199/${segment.length}',
      );
      expect(boundedResponse.contentLength, 100);
      expect(boundedBytes, segment.sublist(100, 200));

      // The failure-page diagnostic now shows the whole chain.
      expect(MediaServerProxy.lastUpstreamShape, contains('链:'));
      expect(MediaServerProxy.lastUpstreamShape, contains('列表'));
      expect(MediaServerProxy.lastUpstreamShape, contains('分片'));
    });
  });

  test('4K memory budgets stay inside the mobile jetsam envelope', () {
    // 1.1.58 crash: the segment cache stored bytes in a
    // growable List<int> (8 bytes per byte), so its 96 MiB
    // budget held ~768 MiB. Budget is now 48 MiB of real
    // Uint8List, and the mobile demuxer packet cache caps
    // at 256 MiB forward + 64 MiB back. Total compressed-
    // packet memory must stay well under half a small
    // iPad's jetsam limit, leaving room for the decoded
    // 4K frame pool and Flutter itself.
    expect(MediaServerProxy.segmentCacheBytes,
        lessThanOrEqualTo(48 * 1024 * 1024));
    final ios = mpvPlaybackProperties(
      isLive: false,
      platform: MpvPlatform.ios,
      width: 3840,
      height: 2160,
      bitrate: 80000000,
    );
    final forward = int.parse(ios['demuxer-max-bytes']!);
    final back = int.parse(ios['demuxer-max-back-bytes']!);
    expect(forward + back + MediaServerProxy.segmentCacheBytes,
        lessThanOrEqualTo(384 * 1024 * 1024));
  });

  test('WebDAV folder search filters by name, case-insensitive', () {
    DavEntry e(String name, {bool dir = false}) => DavEntry(
          name: name,
          href: 'http://nas/$name',
          isDirectory: dir,
        );
    final entries = [
      e('电影', dir: true),
      e('Avatar.2022.4K.mkv'),
      e('avatar花絮.mp4'),
      e('周杰伦 - 晴天.flac'),
      e('README.txt'),
    ];
    // Empty / blank query restores the whole folder.
    expect(filterDavEntries(entries, ''), entries);
    expect(filterDavEntries(entries, '   '), entries);
    // Case-insensitive Latin + Chinese substring.
    expect(
      filterDavEntries(entries, 'AVATAR').map((x) => x.name),
      ['Avatar.2022.4K.mkv', 'avatar花絮.mp4'],
    );
    expect(filterDavEntries(entries, '晴天').single.name, '周杰伦 - 晴天.flac');
    expect(filterDavEntries(entries, ' 电影 ').single.isDirectory, isTrue);
    expect(filterDavEntries(entries, '不存在'), isEmpty);
  });

  test('natural sort puts episode 2 before episode 10', () {
    final names = ['第10集.mkv', '第2集.mkv', '第1集.mkv', 'E10.mp4', 'E2.mp4']
      ..sort(naturalCompare);
    expect(names, ['E2.mp4', 'E10.mp4', '第1集.mkv', '第2集.mkv', '第10集.mkv']);
    expect(naturalCompare('a02', 'a2'), 0);
    expect(naturalCompare('Movie 2024', 'Movie 99'), greaterThan(0));
  });
  test('openContent hosts an in-memory DASH manifest for the player', () async {
    const mpd = '<?xml version="1.0"?><MPD><Period/></MPD>';
    final url = await MediaServerProxy.openContent(
      utf8.encode(mpd),
      name: 'manifest.mpd',
      contentType: 'application/dash+xml',
    );
    expect(url.path, endsWith('/manifest.mpd'));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(url)).close();
    expect(response.statusCode, 200);
    expect(response.headers.contentType?.mimeType, 'application/dash+xml');
    expect(await response.transform(utf8.decoder).join(), mpd);
    final head = await (await client.headUrl(url)).close();
    await head.drain<void>();
    expect(head.contentLength, utf8.encode(mpd).length);
  });
}
