import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/hls_ad_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final enabled in [true, false]) {
    test(
      'CMS master applies OK detection to its child (enabled: $enabled)',
      () async {
        SharedPreferences.setMockInitialValues({
          ConfigService.keyAdBlockEnabled: enabled,
        });
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final service = container.read(adBlockServiceProvider);
        await service.init();
        addTearDown(service.dispose);
        final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => source.close(force: true));
        source.listen((request) async {
          expect(
            request.headers.value('referer'),
            'https://fixture.test/watch',
          );
          if (request.uri.path == '/master.m3u8') {
            request.response.write(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nvariant.m3u8',
            );
          } else {
            request.response.write(
              [
                '#EXTM3U',
                for (var i = 0; i < 20; i++) ...[
                  '#EXTINF:6,',
                  '/movie/seg_${i.toString().padLeft(4, '0')}.ts?auth=keep',
                ],
                '#EXT-X-DISCONTINUITY',
                '#EXTINF:5,',
                '/insert/clip_0000.ts?auth=keep',
                '#EXTINF:5,',
                '/insert/clip_0001.ts?auth=keep',
                '#EXT-X-ENDLIST',
              ].join('\n'),
            );
          }
          await request.response.close();
        });
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        Future<String> fetch(String url) async => utf8.decoder
            .bind(await (await client.getUrl(Uri.parse(url))).close())
            .join();
        final master = await fetch(
          service.getProxyUrl(
            'http://127.0.0.1:${source.port}/master.m3u8',
            headers: {'referer': 'https://fixture.test/watch'},
          ),
        );
        final media = await fetch(master.split('\n').last);
        final urls = media
            .split('\n')
            .where((line) => line.isNotEmpty && !line.startsWith('#'))
            .toList();
        expect(urls, hasLength(enabled ? 20 : 22));
        // Loopback segments bypass the ad proxy and point straight at
        // the local source; only the playlist was filtered here.
        final targets = urls;
        expect(
          targets.every(
            (url) => Uri.parse(url).queryParameters['auth'] == 'keep',
          ),
          isTrue,
        );
        expect(targets.any((url) => url.contains('/insert/')), !enabled);
      },
    );
  }

  test(
    'resume reuses a completed VOD playlist and live playlists stay fresh',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final proxy = container.read(adBlockServiceProvider);
      await proxy.init();
      addTearDown(proxy.dispose);
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final requests = <String, int>{};
      upstream.listen((request) async {
        requests.update(
          request.uri.path,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        request.response.write(
          '#EXTM3U\n#EXTINF:4,\npart.ts\n'
          '${request.uri.path == '/vod.m3u8' ? '#EXT-X-ENDLIST' : ''}',
        );
        await request.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> fetch(String url) async => utf8.decoder
          .bind(await (await client.getUrl(Uri.parse(url))).close())
          .join();
      final origin = 'http://127.0.0.1:${upstream.port}/vod.m3u8';
      final first = proxy.getProxyUrl(
        origin,
        headers: {'Referer': 'https://fixture.test/'},
      );
      final second = proxy.getProxyUrl(
        origin,
        headers: {'referer': 'https://fixture.test/'},
      );
      expect(second, first);
      final initial = await fetch(first);
      expect(await fetch(second), initial);
      expect(requests['/vod.m3u8'], 1);
      final authenticated = proxy.getProxyUrl(
        origin,
        headers: {'Authorization': 'other-source'},
      );
      await fetch(authenticated);
      expect(requests['/vod.m3u8'], 2);
      final live = proxy.getProxyUrl(
        'http://127.0.0.1:${upstream.port}/live.m3u8',
      );
      await fetch(live);
      await fetch(live);
      expect(requests['/live.m3u8'], 2);
    },
  );

  test(
    'retries a disconnected HLS playlist and transient segment response',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final proxy = container.read(adBlockServiceProvider);
      await proxy.init();
      addTearDown(proxy.dispose);

      final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => source.close(force: true));
      var variantRequests = 0;
      var segmentRequests = 0;
      var deniedRequests = 0;
      source.listen((request) async {
        final response = request.response;
        switch (request.uri.path) {
          case '/master.m3u8':
            response.write(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nvariant.m3u8',
            );
          case '/variant.m3u8':
            if (++variantRequests == 1) {
              final socket = await response.detachSocket(writeHeaders: false);
              socket.destroy();
              return;
            }
            response.write(
              '#EXTM3U\n#EXTINF:4,\npart.ts\n#EXTINF:4,\ndenied.ts\n#EXT-X-ENDLIST',
            );
          case '/part.ts':
            if (++segmentRequests == 1) {
              response.statusCode = HttpStatus.serviceUnavailable;
            } else {
              expect(request.headers.value('range'), 'bytes=0-3');
              response.statusCode = HttpStatus.partialContent;
              response.headers.set('content-range', 'bytes 0-3/10');
              response.write('data');
            }
          case '/denied.ts':
            deniedRequests++;
            response.statusCode = HttpStatus.forbidden;
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> fetch(String url) async {
        final response = await (await client.getUrl(Uri.parse(url))).close();
        expect(response.statusCode, HttpStatus.ok);
        return utf8.decoder.bind(response).join();
      }

      final master = await fetch(
        proxy.getProxyUrl(
          'http://127.0.0.1:${source.port}/master.m3u8',
          referer: 'https://fixture.test/',
        ),
      );
      final variant = await fetch(master.split('\n').last);
      final segments = variant
          .split('\n')
          .where((line) => !line.startsWith('#'))
          .toList();
      // Loopback segments go direct, so the transient 503 reaches the
      // player (which retries) instead of the ad proxy retrying.
      final firstTry = await client.getUrl(Uri.parse(segments.first));
      firstTry.headers.set('range', 'bytes=0-3');
      final failed = await firstTry.close();
      expect(failed.statusCode, HttpStatus.serviceUnavailable);
      await failed.drain<void>();
      final segment = await client.getUrl(Uri.parse(segments.first));
      segment.headers.set('range', 'bytes=0-3');
      final response = await segment.close();
      expect(response.statusCode, HttpStatus.partialContent);
      expect(await utf8.decoder.bind(response).join(), 'data');
      final denied = await (await client.getUrl(
        Uri.parse(segments.last),
      )).close();
      expect(denied.statusCode, HttpStatus.forbidden);
      await denied.drain<void>();
      expect(variantRequests, 2);
      expect(segmentRequests, 2);
      expect(deniedRequests, 1);
    },
  );

  for (final externalAudio in [false, true]) {
    test(
      'redirected master keeps the right timeline (external audio: $externalAudio)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final store = container.read(configServiceProvider);
        await store.saveHlsAdRules(
          HlsAdRules.parse(r'''
    {"rules":[{"hosts":["127.0.0.1"],"regex":["drop\\.(ts|aac)$","drop\\.(ts|aac)$"]}]}
    '''),
        );
        expect(
          (await store.getHlsAdRules()).rules.single.patterns,
          hasLength(1),
        );

        const referer = 'https://example.test/watch';
        const videoPlaylist = '''
#EXTM3U
#EXTINF:8,
keep1.ts
#EXTINF:8,
drop.ts
#EXTINF:8,
keep2.ts
#EXT-X-ENDLIST
''';
        final requests = <String>[];
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        upstream.listen((request) async {
          requests.add(request.headers.value('referer') ?? '');
          if (request.uri.path == '/start.m3u8') {
            await request.response.redirect(Uri.parse('/redirect/master.m3u8'));
            return;
          }
          if (request.uri.path == '/redirect/master.m3u8') {
            request.response.write(
              [
                '#EXTM3U',
                if (externalAudio)
                  '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Audio",URI="audio/index.m3u8"',
                '#EXT-X-STREAM-INF:BANDWIDTH=1000${externalAudio ? ',AUDIO="audio"' : ''}',
                'tracks/index.m3u8',
              ].join('\n'),
            );
          } else if (request.uri.path == '/redirect/tracks/index.m3u8') {
            request.response.write(videoPlaylist);
          } else if (request.uri.path == '/redirect/audio/index.m3u8') {
            request.response.write(videoPlaylist.replaceAll('.ts', '.aac'));
          } else if (request.uri.path == '/redirect/tracks/keep1.ts') {
            request.response.write('segment');
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        });

        final service = container.read(adBlockServiceProvider);
        await service.init();
        addTearDown(service.dispose);
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        Future<String> fetch(String url) async {
          final request = await client.getUrl(Uri.parse(url));
          final response = await request.close();
          expect(response.statusCode, HttpStatus.ok);
          return utf8.decoder.bind(response).join();
        }

        List<String> segmentsOf(String manifest) => manifest
            .split('\n')
            .where((line) => line.isNotEmpty && !line.startsWith('#'))
            .toList();
        String targetOf(String url) => utf8.decode(
          base64Url.decode(Uri.parse(url).queryParameters['url']!),
        );

        final port = upstream.port;
        final origin = 'http://127.0.0.1:$port';
        final masterUrl = service.getProxyUrl(
          '$origin/start.m3u8',
          referer: referer,
        );
        expect(Uri.parse(masterUrl).path, endsWith('.m3u8'));
        final master = await fetch(masterUrl);
        if (externalAudio) {
          final audio = RegExp(r'URI="([^"]+)"').firstMatch(master)!.group(1)!;
          final audioUrl = Uri.parse(audio);
          expect(audioUrl.path, endsWith('.m3u8'));
          expect(targetOf(audio), '$origin/redirect/audio/index.m3u8');
          final audioPlaylist = await fetch(audio);
          expect(segmentsOf(audioPlaylist), [
            '$origin/redirect/audio/keep1.aac',
            '$origin/redirect/audio/drop.aac',
            '$origin/redirect/audio/keep2.aac',
          ]);
        }
        final mediaUrl = master.trim().split('\n').last;
        expect(Uri.parse(mediaUrl).path, endsWith('.m3u8'));
        final media = await fetch(mediaUrl);
        final segments = segmentsOf(media);

        expect(segments, [
          '$origin/redirect/tracks/keep1.ts',
          if (externalAudio) '$origin/redirect/tracks/drop.ts',
          '$origin/redirect/tracks/keep2.ts',
        ]);
        expect(
          RegExp('#EXTINF:8,').allMatches(media),
          hasLength(externalAudio ? 3 : 2),
        );
        if (!externalAudio) {
          expect(
            media,
            contains('#EXT-X-DISCONTINUITY\n#EXTINF:8,\n${segments.last}'),
          );
        }
        expect(media, endsWith('#EXT-X-ENDLIST'));
        expect(await fetch(segments.first), 'segment');
        // Playlist fetches carry the referer through the proxy; the
        // loopback segment is fetched directly without it.
        expect(requests, [
          ...List.filled(externalAudio ? 4 : 3, referer),
          '',
        ]);
      },
    );
  }

  test(
    'authenticated HLS relays keys, media HEAD and ranges with scoped headers',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final proxy = container.read(adBlockServiceProvider);
      await proxy.init();
      addTearDown(proxy.dispose);

      const cookie = 'session=fixture';
      const authorization = 'Bearer fixture';
      const referer = 'https://example.test/watch';
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      addTearDown(() => cdn.close(force: true));
      final requests = <String>[];
      final crossOriginHeaders = <String?>[];
      cdn.listen((request) async {
        crossOriginHeaders.addAll([
          request.headers.value('cookie'),
          request.headers.value('authorization'),
          request.headers.value('referer'),
        ]);
        request.response.write('cdn');
        await request.response.close();
      });
      origin.listen((request) async {
        final path = request.uri.path;
        final response = request.response;
        requests.add('${request.method} $path');
        // Playlists arrive via the proxy with session headers; loopback
        // media is fetched directly by the player without them.
        if (path.endsWith('.m3u8') &&
            (request.headers.value('cookie') != cookie ||
                request.headers.value('authorization') != authorization ||
                request.headers.value('referer') != referer)) {
          response.statusCode = HttpStatus.forbidden;
        } else if (path == '/master.m3u8') {
          response.write('''
#EXTM3U
#EXT-X-SESSION-KEY:METHOD=AES-128,URI="keys/asset"
#EXT-X-STREAM-INF:BANDWIDTH=1000
media.m3u8
''');
        } else if (path == '/media.m3u8') {
          response.write('''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="keys/asset",IV=0x00000000000000000000000000000000
#EXT-X-MAP:URI="init.mp4"
#EXTINF:8,
segment.m4s
#EXTINF:8,
redirect.m4s
#EXT-X-ENDLIST
''');
        } else if (path == '/redirect.m4s') {
          await response.redirect(
            Uri.http('127.0.0.1:${cdn.port}', '/segment.m4s'),
          );
          return;
        } else if (path == '/segment.m4s') {
          response.headers.contentType = ContentType('video', 'mp4');
          response.headers.set('accept-ranges', 'bytes');
          if (request.headers.value('range') == 'bytes=2-4' &&
              request.headers.value('if-range') == '"v1"') {
            response.statusCode = HttpStatus.partialContent;
            response.headers.set('content-range', 'bytes 2-4/10');
            response.write('234');
          } else {
            response.contentLength = 10;
            if (request.method != 'HEAD') response.write('0123456789');
          }
        } else if (path == '/keys/asset' || path == '/init.mp4') {
          response.write(path);
        } else {
          response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> fetch(String url) async {
        final response = await (await client.getUrl(Uri.parse(url))).close();
        expect(response.statusCode, HttpStatus.ok);
        return utf8.decoder.bind(response).join();
      }

      final start = proxy.getProxyUrl(
        'http://127.0.0.1:${origin.port}/master.m3u8',
        headers: {
          'Cookie': cookie,
          'Authorization': authorization,
          'Referer': referer,
        },
      );
      expect(
        Uri.parse(start).queryParameters.keys,
        unorderedEquals(['url', 'session', 'signature']),
      );
      final master = await fetch(start);
      final uriAttribute = RegExp(r'URI="([^"]+)"');
      expect(
        await fetch(uriAttribute.firstMatch(master)!.group(1)!),
        '/keys/asset',
      );
      final media = await fetch(master.split('\n').last);
      final resources = uriAttribute
          .allMatches(media)
          .map((m) => m.group(1)!)
          .toList();
      expect(await fetch(resources[0]), '/keys/asset');
      expect(await fetch(resources[1]), '/init.mp4');
      final segments = media
          .split('\n')
          .where((line) => !line.startsWith('#'))
          .toList();
      final segment = Uri.parse(segments.first);
      expect(segment.path, endsWith('.m4s'));
      final head = await (await client.headUrl(segment)).close();
      expect(head.statusCode, HttpStatus.ok);
      expect(head.contentLength, 10);
      expect(await utf8.decoder.bind(head).join(), isEmpty);

      final rangeRequest = await client.getUrl(segment);
      rangeRequest.headers.set('range', 'bytes=2-4');
      rangeRequest.headers.set('if-range', '"v1"');
      final ranged = await rangeRequest.close();
      expect(ranged.statusCode, HttpStatus.partialContent);
      expect(ranged.headers.value('content-range'), 'bytes 2-4/10');
      expect(await utf8.decoder.bind(ranged).join(), '234');
      expect(await fetch(segments.last), 'cdn');
      expect(crossOriginHeaders, [null, null, null]);
      // Variant prefetch (1.1.62) may fetch /media.m3u8 right
      // after the master, before the player's key request;
      // the set of upstream requests is unchanged.
      expect(requests.first, 'GET /master.m3u8');
      expect(requests.toSet(), {
        'GET /master.m3u8',
        'GET /keys/asset',
        'GET /media.m3u8',
        'GET /init.mp4',
        'HEAD /segment.m4s',
        'GET /segment.m4s',
        'GET /redirect.m4s',
      });
      expect(requests.where((r) => r == 'GET /keys/asset'), hasLength(2));
      expect(requests.where((r) => r == 'GET /media.m3u8'), hasLength(1));
    },
  );

  test('loopback detection and timeout policy', () {
    for (final host in ['127.0.0.1', '127.0.0.2', 'localhost', '[::1]']) {
      final uri = Uri.parse('http://$host:8080/index.m3u8');
      expect(AdBlockService.isLoopbackUri(uri), isTrue, reason: host);
      expect(
        AdBlockService.receiveTimeoutFor(uri),
        AdBlockService.localReceiveTimeout,
      );
      expect(
        AdBlockService.playlistDeadlineFor(uri),
        AdBlockService.localPlaylistDeadline,
      );
    }
    final remote = Uri.parse('https://cdn.example.com/index.m3u8');
    expect(AdBlockService.isLoopbackUri(remote), isFalse);
    expect(
      AdBlockService.receiveTimeoutFor(remote),
      const Duration(seconds: 12),
    );
    expect(
      AdBlockService.connectTimeoutFor(remote),
      const Duration(seconds: 7),
    );
    expect(
      AdBlockService.playlistDeadlineFor(remote),
      const Duration(seconds: 18),
    );
    expect(
      AdBlockService.localReceiveTimeout,
      greaterThan(AdBlockService.remoteReceiveTimeout),
    );
  });

  test(
    'local spider playlist is ad-filtered but segments go direct',
    () async {
      SharedPreferences.setMockInitialValues({
        ConfigService.keyAdBlockEnabled: true,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final proxy = container.read(adBlockServiceProvider);
      await proxy.init();
      addTearDown(proxy.dispose);
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => local.close(force: true));
      local.listen((request) async {
        if (request.uri.path == '/index.m3u8') {
          request.response.write(
            [
              '#EXTM3U',
              '#EXT-X-MEDIA-SEQUENCE:100',
              for (var i = 0; i < 20; i++) ...[
                '#EXTINF:6,',
                'seg_${i.toString().padLeft(4, '0')}.ts',
              ],
              '#EXT-X-DISCONTINUITY',
              '#EXTINF:5,',
              '/ads/clip_0000.ts',
              '#EXTINF:5,',
              '/ads/clip_0001.ts',
              '#EXT-X-DISCONTINUITY',
              '#EXTINF:6,',
              'seg_0020.ts',
              '#EXTINF:6,',
              'https://cdn.example.com/remote.ts',
              '#EXT-X-ENDLIST',
            ].join('\n'),
          );
        } else {
          request.response.write('segment');
        }
        await request.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      // Headers force a session, which previously relayed every segment
      // through the ad proxy (the double-proxy freeze).
      final playlistUrl = proxy.getProxyUrl(
        'http://127.0.0.1:${local.port}/index.m3u8',
        headers: {'Referer': 'https://fixture.test/'},
      );
      final response = await (await client.getUrl(
        Uri.parse(playlistUrl),
      )).close();
      expect(response.statusCode, HttpStatus.ok);
      final playlist = await utf8.decoder.bind(response).join();
      final urls = playlist
          .split('\n')
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .toList();
      // Ad segments removed, filtering fully preserved.
      expect(urls.any((url) => url.contains('/ads/')), isFalse);
      expect(urls, hasLength(22));
      // Local segments point straight at the local proxy, no ad-proxy hop.
      final localUrls = urls.where(
        (url) => Uri.parse(url).port == local.port,
      );
      expect(localUrls, hasLength(21));
      for (final url in localUrls) {
        final uri = Uri.parse(url);
        expect(uri.port, local.port);
        expect(uri.path, isNot(startsWith('/proxy/')));
        expect(uri.queryParameters.containsKey('session'), isFalse);
      }
      // A remote segment inside a local playlist still relays so session
      // headers reach the CDN (remote behaviour unchanged).
      final remote = urls.singleWhere(
        (url) => Uri.parse(url).port != local.port,
      );
      final remoteUri = Uri.parse(remote);
      expect(remoteUri.path, startsWith('/proxy/media.'));
      expect(
        utf8.decode(base64Url.decode(remoteUri.queryParameters['url']!)),
        'https://cdn.example.com/remote.ts',
      );
      // Direct segment fetch works end to end.
      final segment = await (await client.getUrl(
        Uri.parse(localUrls.first),
      )).close();
      expect(segment.statusCode, HttpStatus.ok);
      expect(await utf8.decoder.bind(segment).join(), 'segment');
    },
  );
}
