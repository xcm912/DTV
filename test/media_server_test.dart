import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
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
        MediaServer.buildBaseUrl(host: '192.168.1.10', useHttps: false, port: 5005, path: '/dav/'),
        'http://192.168.1.10:5005/dav',
      );
      expect(
        MediaServer.buildBaseUrl(host: 'nas.example.com', useHttps: true),
        'https://nas.example.com',
      );
      expect(
        MediaServer.buildBaseUrl(host: 'nas.example.com', useHttps: true, port: 443, path: 'emby'),
        'https://nas.example.com/emby',
      );
      expect(
        MediaServer.buildBaseUrl(host: '192.168.1.10', useHttps: false, port: 8096),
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
        MediaServer.buildBaseUrl(host: 'https://nas.example.com:8920/emby/', useHttps: false),
        'https://nas.example.com:8920/emby',
      );
      final bare = MediaServer.splitUrl('192.168.1.10:5005/dav');
      expect(bare.host, '192.168.1.10');
      expect(bare.port, 5005);
      expect(bare.path, '/dav');
    });

    test('old saved server derives form fields; json round trip', () {
      final old = _server.copyWith(baseUrl: 'https://nas.example.com:8920/emby');
      expect(old.formFields.host, 'nas.example.com');
      expect(old.formFields.useHttps, isTrue);
      expect(old.formFields.port, 8920);
      final restored = MediaServer.fromJson(
        old.copyWith(host: 'nas.example.com', useHttps: true, port: 8920, path: '/emby', userAgent: 'DTV-Test').toJson(),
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
          return _json({'AccessToken': 'tok', 'User': {'Id': 'u'}});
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
          return _json({'AccessToken': 'tok', 'User': {'Id': 'u'}});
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
      expect(url, 'https://nas.example.com/emby/videos/ep9/master.m3u8?api_key=tok');
    });
  });
}
