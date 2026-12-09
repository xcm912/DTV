import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cancelling a quality probe releases a pending HTTP response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = Completer<void>();
    server.listen((request) async {
      request.response.headers.contentType = ContentType('video', 'mp2t');
      request.response.add(List.filled(32, 0x47));
      await request.response.flush();
      received.complete();
      // Keep the stream open until the probe cancels it.
    });
    final token = CancelToken();
    final pending = VideoQualityService().detectQuality(
        'http://127.0.0.1:${server.port}/part.ts', cancelToken: token);
    await received.future;
    token.cancel('Playback started');
    expect((await pending.timeout(const Duration(seconds: 1))).hasError, isTrue);
  });
}
