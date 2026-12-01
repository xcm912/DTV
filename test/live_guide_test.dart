import 'dart:convert';
import 'dart:io';

import 'package:echotv/models/live.dart';
import 'package:echotv/services/live_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'live request identifiers reach the M3U and gzip XMLTV servers',
    () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String, List<String?>>{};
      server.listen((request) async {
        requests[request.uri.path] = [
          request.headers.value('user-agent'),
          request.headers.value('referer'),
        ];
        if (request.uri.path == '/list.m3u') {
          request.response.write('''
#EXTM3U
#EXTINF:-1 tvg-id="one" group-title="Kids, News",Channel One
stream/one.m3u8
#EXTINF:-1,Channel Two
stream/two.m3u8
''');
        } else if (request.uri.path == '/guide.xml.gz') {
          request.response.add(
            gzip.encode(
              utf8.encode('''
<tv>
  <channel id="one"><display-name>One</display-name></channel>
  <channel id="two"><display-name>Channel Two</display-name></channel>
  <programme channel="one" start="20261201163000 +0800" stop="20261201170000 +0800"><title>News &amp; Weather</title></programme>
  <programme channel="two" start="20261201083000 +0000" stop="20261201090000 +0000"><title>Concert</title></programme>
</tv>
'''),
            ),
          );
        }
        await request.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final source = LiveSource.fromJson({
        'name': '测试直播',
        'url': '$base/list.m3u',
        'ua': 'DTV guide test',
        'referer': '$base/watch',
        'epg': '$base/guide.xml.gz',
      });
      final restored = LiveSource.fromJson(source.toJson());
      expect(restored.requestHeaders, {
        'user-agent': 'DTV guide test',
        'referer': '$base/watch',
      });
      expect(restored.epg, source.epg);
      expect(
        LiveSource.fromJson({'api': '$base/list.m3u'}).requestHeaders,
        isEmpty,
      );

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(liveServiceProvider);
      final channels = await service.fetchChannels(restored);
      expect(channels.map((channel) => channel.name), [
        'Channel One',
        'Channel Two',
      ]);
      expect(channels.first.group, 'Kids, News');
      expect(channels.first.url, '$base/stream/one.m3u8');
      final guide = await service.fetchGuide(restored, channels);
      final news = guide['one']!.single;
      expect(news.title, 'News & Weather');
      expect(news.isOnAir(DateTime.utc(2026, 12, 1, 8, 45)), isTrue);
      expect(guide['Channel Two']!.single.start, news.start);
      expect(requests, {
        '/list.m3u': ['DTV guide test', '$base/watch'],
        '/guide.xml.gz': ['DTV guide test', '$base/watch'],
      });
    },
  );
}
