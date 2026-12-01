import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/hls_ad_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'proxy follows a redirected master and filters its media playlist',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final store = container.read(configServiceProvider);
      await store.saveHlsAdRules(
        HlsAdRules.parse(r'''
    {"rules":[{"hosts":["127.0.0.1"],"regex":["drop\\.ts$","drop\\.ts$"]}]}
    '''),
      );
      expect((await store.getHlsAdRules()).rules.single.patterns, hasLength(1));

      const referer = 'https://example.test/watch';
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
          request.response.write('''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Audio",URI="audio/index.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=1000,AUDIO="audio"
tracks/index.m3u8
''');
        } else if (request.uri.path == '/redirect/tracks/index.m3u8') {
          request.response.write('''
#EXTM3U
#EXTINF:8,
keep1.ts
#EXTINF:8,
drop.ts
#EXTINF:8,
keep2.ts
#EXT-X-ENDLIST
''');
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

      final port = upstream.port;
      final origin = 'http://127.0.0.1:$port';
      final masterUrl = service.getProxyUrl(
        '$origin/start.m3u8',
        referer: referer,
      );
      expect(Uri.parse(masterUrl).path, endsWith('.m3u8'));
      final master = await fetch(masterUrl);
      final audio = RegExp(r'URI="([^"]+)"').firstMatch(master)!.group(1)!;
      final audioTarget = Uri.parse(audio).queryParameters['url']!;
      expect(
        utf8.decode(base64Url.decode(audioTarget)),
        '$origin/redirect/audio/index.m3u8',
      );
      final mediaUrl = master.trim().split('\n').last;
      expect(Uri.parse(audio).path, endsWith('.m3u8'));
      expect(Uri.parse(mediaUrl).path, endsWith('.m3u8'));
      final media = await fetch(mediaUrl);

      expect(media, contains('$origin/redirect/tracks/keep1.ts'));
      expect(media, contains('$origin/redirect/tracks/keep2.ts'));
      expect(media, isNot(contains('drop.ts')));
      expect(media, endsWith('#EXT-X-ENDLIST'));
      expect(requests, [referer, referer, referer]);
    },
  );
}
