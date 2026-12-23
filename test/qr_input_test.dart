import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/qr_input_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter_test/flutter_test.dart';

Future<(int, String)> request(String method, String url, {String? body}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    if (body != null) {
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      req.write(body);
    }
    final response = await req.close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('QrInputSession', () {
    test('serves form, rejects wrong token, accepts submit once', () async {
      Map<String, String>? received;
      final session = await QrInputSession.start(
        title: '添加订阅',
        fields: const [
          QrFormField(key: 'name', label: '名称'),
          QrFormField(key: 'url', label: '订阅链接', required: true),
          QrFormField(
            key: 'autoUpdate',
            label: '自动更新',
            isSwitch: true,
            initialSwitch: true,
          ),
        ],
        lanAddressOverride: '127.0.0.1',
        onSubmit: (values) async {
          received = values;
          return null;
        },
      );
      addTearDown(session.close);

      final (wrongStatus, _) = await request(
        'GET',
        session.url.replaceAll(session.token, 'wrongtokenwrongtoken12'),
      );
      expect(wrongStatus, 404);

      final (formStatus, form) = await request('GET', session.url);
      expect(formStatus, 200);
      expect(form, contains('添加订阅'));
      expect(form, contains('name="name"'));
      expect(form, contains('name="url"'));
      expect(form, contains('name="autoUpdate"'));
      expect(form, contains('checked'));

      // Missing required field: form re-renders with an error, no callback.
      final (_, missing) = await request(
        'POST',
        session.url,
        body: 'name=test',
      );
      expect(missing, contains('请填写'));
      expect(received, isNull);

      final (okStatus, ok) = await request(
        'POST',
        session.url,
        body: Uri(
          queryParameters: {
            'name': '我的订阅',
            'url': 'https://example.com/sub.json',
            'autoUpdate': 'on',
          },
        ).query,
      );
      expect(okStatus, 200);
      expect(ok, contains('添加成功'));
      expect(received?['name'], '我的订阅');
      expect(received?['url'], 'https://example.com/sub.json');
      expect(received?['autoUpdate'], 'true');
      expect(await session.done, isTrue);

      // One-shot: server stops shortly after success.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(session.isClosed, isTrue);
      await expectLater(
        request('GET', session.url),
        throwsA(isA<SocketException>()),
      );
    });

    test('submit error re-renders form and allows retry', () async {
      var attempts = 0;
      final session = await QrInputSession.start(
        title: '在线添加站源',
        fields: const [QrFormField(key: 'url', label: '链接', required: true)],
        lanAddressOverride: '127.0.0.1',
        onSubmit: (values) async {
          attempts++;
          return attempts == 1 ? '链接无效' : null;
        },
      );
      addTearDown(session.close);

      final (_, first) = await request(
        'POST',
        session.url,
        body: 'url=https%3A%2F%2Fexample.com%2Fa.py',
      );
      expect(first, contains('链接无效'));
      final (_, second) = await request(
        'POST',
        session.url,
        body: 'url=https%3A%2F%2Fexample.com%2Fa.py',
      );
      expect(second, contains('添加成功'));
      expect(attempts, 2);
    });

    test('close releases the port and completes done as false', () async {
      final session = await QrInputSession.start(
        title: '添加订阅',
        fields: const [],
        lanAddressOverride: '127.0.0.1',
        onSubmit: (_) async => null,
      );
      await session.close();
      expect(await session.done, isFalse);
      await expectLater(
        request('GET', session.url),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('TvBoxService.downloadOnlineSource', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        switch (req.uri.path) {
          case '/good.py':
            req.response.write(
              'class Spider:\n    def homeContent(self, filter):\n        return {}\n',
            );
          case '/redirect':
            req.response.statusCode = HttpStatus.found;
            req.response.headers.set('location', '/good.py');
          case '/named':
            req.response.headers.set(
              'content-disposition',
              'attachment; filename="my-source.py"',
            );
            req.response.write('class Spider:\n    pass\n');
          case '/big.py':
            req.response.write('class Spider:\n    pass\n');
            req.response.write('x' * (2 * 1024 * 1024));
          case '/notpy.py':
            req.response.write('<html>not python</html>');
          default:
            req.response.statusCode = HttpStatus.notFound;
        }
        await req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('downloads a valid source and derives filename', () async {
      final result = await TvBoxService.downloadOnlineSource('$base/good.py');
      expect(result.filename, 'good.py');
      expect(utf8.decode(result.bytes), contains('class Spider'));
    });

    test('follows redirects', () async {
      final result = await TvBoxService.downloadOnlineSource('$base/redirect');
      expect(result.filename, 'redirect.py');
    });

    test('uses content-disposition and de-duplicates filename', () async {
      final result = await TvBoxService.downloadOnlineSource(
        '$base/named',
        existingFilenames: {'my-source.py'},
      );
      expect(result.filename, 'my-source (1).py');
    });

    test('name override wins', () async {
      final result = await TvBoxService.downloadOnlineSource(
        '$base/good.py',
        name: '橘汁视频4K',
      );
      expect(result.filename, '橘汁视频4K.py');
    });

    test('rejects oversized, non-spider, 404 and bad urls', () async {
      await expectLater(
        TvBoxService.downloadOnlineSource('$base/big.py'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        TvBoxService.downloadOnlineSource('$base/notpy.py'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        TvBoxService.downloadOnlineSource('$base/missing.py'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        TvBoxService.downloadOnlineSource('ftp://example.com/a.py'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
