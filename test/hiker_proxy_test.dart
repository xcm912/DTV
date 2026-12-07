import 'dart:io';

import 'package:echotv/services/hiker_http.dart';
import 'package:echotv/services/hiker_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows manual proxy supports both schemes and bypass rules', () {
    final https = Uri.parse('https://jable.tv/');
    expect(HikerProxy.resolve(https, '127.0.0.1:7890'), 'PROXY 127.0.0.1:7890');
    expect(
      HikerProxy.resolve(https, 'http=127.0.0.1:8080;https=127.0.0.1:7890'),
      'PROXY 127.0.0.1:7890',
    );
    expect(
      HikerProxy.resolve(
        Uri.parse('http://example.com/'),
        'http=127.0.0.1:8080;https=127.0.0.1:7890',
      ),
      'PROXY 127.0.0.1:8080',
    );
    expect(HikerProxy.resolve(https, 'http=127.0.0.1:8080'), 'DIRECT');
    expect(
      HikerProxy.resolve(https, '127.0.0.1:7890', bypass: '*.tv;<local>'),
      'DIRECT',
    );
    expect(
      HikerProxy.resolve(https, '127.0.0.1:7890', bypass: '*.jable.tv'),
      'PROXY 127.0.0.1:7890',
    );
    expect(
      HikerProxy.resolve(
        Uri.parse('http://intranet/'),
        '127.0.0.1:7890',
        bypass: '<local>',
      ),
      'DIRECT',
    );
    expect(HikerProxy.resolve(https, 'socks=127.0.0.1:1080'), 'DIRECT');
    expect(HikerProxy.resolve(https, '127.0.0.1:99999'), 'DIRECT');
    expect(HikerProxy.resolve(https, '[::1]:7890'), 'PROXY [::1]:7890');
  });

  test(
    'VPN Fake-IP works for DNS names while literal and private addresses stay blocked',
    () {
      final domain = Uri.parse('https://huangguoai.ai/');
      final fake = [
        InternetAddress('198.18.1.2'),
        InternetAddress('198.19.255.254'),
      ];
      expect(HikerHttp.connectionAddresses(domain, fake), fake);
      for (final ip in [
        '198.18.1.2',
        '198.19.255.254',
        '127.0.0.1',
        '10.0.0.1',
        '192.168.1.1',
        '169.254.169.254',
        '172.16.0.1',
        '100.64.0.1',
        '::1',
        'fd00::1',
      ]) {
        final address = InternetAddress(ip);
        expect(
          () => HikerHttp.connectionAddresses(domain, [address]),
          ip.startsWith('198.') ? returnsNormally : throwsFormatException,
        );
        expect(
          () => HikerHttp.connectionAddresses(Uri(scheme: 'https', host: ip), [
            address,
          ]),
          throwsFormatException,
        );
      }
      final public = InternetAddress('1.1.1.1');
      expect(
        HikerHttp.connectionAddresses(domain, [
          InternetAddress('10.0.0.1'),
          public,
        ]),
        [public],
      );
    },
  );

  test(
    'HTTP bridge connects to a configured proxy and preserves the site and headers',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <HttpRequest>[];
      server.listen((request) async {
        requests.add(request);
        request.response.write('through proxy');
        await request.response.close();
      });
      final overrides = _ProxyOverrides('PROXY 127.0.0.1:${server.port}');
      final uri = Uri.parse('http://localhost/plugin');
      final body = await HttpOverrides.runZoned(
        () => HikerHttp.read(
          uri,
          localOrigin: uri,
          headers: const {'referer': 'https://fixture.test/'},
        ),
        createHttpClient: overrides.createHttpClient,
      );
      expect(body, 'through proxy');
      expect(requests.single.uri.toString(), uri.toString());
      expect(requests.single.headers.value('referer'), 'https://fixture.test/');
      expect(requests.single.headers.value('host'), 'localhost');
    },
  );
  test('HTTPS bridge uses CONNECT with the original hostname', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <HttpRequest>[];
    server.listen((request) async {
      requests.add(request);
      request.response.statusCode = 502;
      await request.response.close();
    });
    final overrides = _ProxyOverrides('PROXY 127.0.0.1:${server.port}');
    final uri = Uri.parse('https://localhost/plugin');
    await expectLater(HttpOverrides.runZoned(() => HikerHttp.read(uri,
      localOrigin: uri), createHttpClient: overrides.createHttpClient),
      throwsA(isA<HttpException>()));
    expect(requests.single.method, 'CONNECT');
    expect(requests.single.uri.toString(), 'localhost:443');
  });
}

class _ProxyOverrides extends HttpOverrides {
  _ProxyOverrides(this.proxy);
  final String proxy;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _ProxyClient(super.createHttpClient(context), proxy);
}

class _ProxyClient extends Fake implements HttpClient {
  _ProxyClient(this.client, this.proxy);
  final HttpClient client;
  final String proxy;
  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;
  @override
  set findProxy(String Function(Uri)? callback) =>
      client.findProxy = (_) => proxy;
  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? callback,
  ) => client.connectionFactory = callback;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      client.openUrl(method, url);
  @override
  void close({bool force = false}) => client.close(force: force);
}
