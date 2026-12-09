import 'dart:io';

import 'package:echotv/services/live_playback_service.dart';
import 'package:echotv/services/live_stall_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'does not reopen during brief stalls or reset retries after brief playback',
    () {
      final monitor = LiveStallMonitor();
      LivePlaybackHealth observe(int seconds, {bool playing = true}) =>
          monitor.sample(Duration(seconds: seconds), expectsProgress: playing);
      expect(observe(3), LivePlaybackHealth.progressing);
      for (var i = 0; i < 7; i++) {
        expect(observe(3), LivePlaybackHealth.waiting);
      }
      expect(observe(6), LivePlaybackHealth.progressing);
      for (var i = 0; i < 7; i++) {
        expect(observe(6), LivePlaybackHealth.waiting);
      }
      expect(observe(6), LivePlaybackHealth.stalled);
      monitor.reset(Duration.zero);
      for (var i = 0; i < 12; i++) {
        expect(observe(0, playing: false), LivePlaybackHealth.waiting);
      }
      for (var i = 1; i < 10; i++) {
        expect(observe(i * 3), LivePlaybackHealth.progressing);
      }
      expect(observe(30), LivePlaybackHealth.stable);
    },
  );

  test(
    'a reconnect obtains a new FLV redirect from the original channel',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final cacheHeaders = <String?>[];
      final agents = <String?>[];
      server.listen((request) {
        cacheHeaders.add(request.headers.value(HttpHeaders.cacheControlHeader));
        agents.add(request.headers.value(HttpHeaders.userAgentHeader));
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(
            HttpHeaders.locationHeader,
            '/live.flv?session=${agents.length}',
          );
        request.response.close();
      });
      final service = LivePlaybackService();
      final channel = Uri.http('127.0.0.1:${server.port}', '/huya/channel');
      const headers = {'user-agent': 'Fixture Player'};
      final first = await service.resolve(channel, headers);
      final reconnected = await service.resolve(
        channel,
        headers,
        refresh: true,
      );

      expect(first.uri.queryParameters['session'], '1');
      expect(reconnected.uri.queryParameters['session'], '2');
      expect(reconnected.format, LiveMediaFormat.flv);
      expect(cacheHeaders, [null, 'no-cache']);
      expect(agents, ['Fixture Player', 'Fixture Player']);
    },
  );

  test('detects media without a matching filename or content type', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = switch (request.uri.path) {
        '/playlist' => '#EXTM3U\n#EXTINF:4,\npart.ts\n'.codeUnits,
        '/progressive' => [0, 0, 0, 24, ...'ftyp'.codeUnits],
        '/flash' => 'FLV'.codeUnits,
        _ => '<html>'.codeUnits,
      };
      request.response.headers.contentType = ContentType.binary;
      request.response.add(body);
      await request.response.close();
    });
    final resolver = LivePlaybackService();
    for (final (path, expected) in [
      ('/playlist', LiveMediaFormat.hls),
      ('/progressive', LiveMediaFormat.progressive),
      ('/flash', LiveMediaFormat.flv),
      ('/html', LiveMediaFormat.unknown),
    ]) {
      final address = Uri.http('127.0.0.1:${server.port}', path);
      expect(await resolver.resolve(address, const {}), (
        uri: address,
        format: expected,
      ));
    }
  });

  test(
    'identifies redirected HLS and FLV and carries the channel headers',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String, String?>{};
      server.listen((request) {
        requests[request.uri.path] = request.headers.value('referer');
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(
            'location',
            request.uri.path == '/hls' ? '/cdn/index.m3u8' : '/cdn/channel.flv',
          );
        request.response.close();
      });
      final resolver = LivePlaybackService();
      final base = Uri.parse('http://127.0.0.1:${server.port}');
      const headers = {'referer': 'https://channel.test/'};

      final hls = await resolver.resolve(base.resolve('/hls'), headers);
      expect(hls.uri.path, '/cdn/index.m3u8');
      expect(hls.format, LiveMediaFormat.hls);
      final flv = await resolver.resolve(base.resolve('/flv'), headers);
      expect(flv.uri.path, '/cdn/channel.flv');
      expect(flv.format, LiveMediaFormat.flv);
      expect(requests, {
        '/hls': headers['referer'],
        '/flv': headers['referer'],
      });
    },
  );
}
