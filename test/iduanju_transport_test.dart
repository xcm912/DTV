import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/hiker_http.dart';
import 'package:echotv/services/iduanju_session.dart';
import 'package:echotv/services/iduanju_windows_http.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final native in [false, if (Platform.isWindows) true]) {
    test(
      '${native ? 'Windows native' : 'Dart'} transport handles large gzip pages, redirects, cookies and binary POST',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = Uri.parse('http://127.0.0.1:${server.port}/');
        final payload = 'x' * (3 * 1024 * 1024);
        final seen = <String>[];
        server.listen((r) async {
          seen.add(r.uri.path);
          switch (r.uri.path) {
            case '/redirect':
              r.response.statusCode = 302;
              r.response.headers.set('location', '/large');
              // Domain cookies are used here because localhost test origins use IPs.
              r.response.cookies.add(Cookie('verified', 'yes')..path = '/');
            case '/large':
              expect(r.headers.value('cookie'), 'verified=yes');
              r.response.headers.set('content-encoding', 'gzip');
              r.response.add(gzip.encode(utf8.encode(payload)));
            case '/post':
              expect(r.method, 'POST');
              final bytes = await r.fold<List<int>>(
                [],
                (all, chunk) => all..addAll(chunk),
              );
              expect(bytes, [0, 255, 128]);
              r.response.add(bytes);
            case '/forbidden':
              r.response.statusCode = 403;
              r.response.write('verification required');
            case '/outside':
              r.response.statusCode = 302;
              r.response.headers.set(
                'location',
                'https://not-authorized.test/',
              );
          }
          await r.response.close();
        });
        final session = IduanJuSession([]);
        String cookieHeader(Uri uri) => session.header(uri);
        void onCookies(Uri uri, List<Cookie> cookies) {
          // Exercise redirect propagation with a domain fixture, then copy its cookie to the test origin.
          session.receive(Uri.parse('https://fixture.test/'), cookies);
          for (final row in session.cookies) {
            row['domain'] = uri.host;
          }
        }

        final request = native ? IduanJuWindowsHttp.request : HikerHttp.request;
        final result = await request(
          origin.resolve('/redirect'),
          localOrigin: origin,
          allowUri: (uri) => uri.origin == origin.origin,
          cookieHeader: cookieHeader,
          onCookies: onCookies,
          responseType: 'text',
        );
        expect(result['body'], payload);
        expect(result['status'], 200);
        expect(result['finalUrl'], origin.resolve('/large').toString());
        expect(seen.take(2), ['/redirect', '/large']);
        final binary = await request(
          origin.resolve('/post'),
          localOrigin: origin,
          allowUri: (uri) => uri.origin == origin.origin,
          method: 'POST',
          body: [0, 255, 128],
          responseType: 'base64',
        );
        expect(binary['body'], 'AP+A');
        final denied = await request(
          origin.resolve('/forbidden'),
          localOrigin: origin,
          allowUri: (uri) => uri.origin == origin.origin,
          responseType: 'text',
        );
        expect(denied['status'], 403);
        expect(denied['body'], 'verification required');
        final manual = await request(
          origin.resolve('/outside'),
          localOrigin: origin,
          allowUri: (uri) => uri.origin == origin.origin,
          followRedirects: false,
        );
        expect(manual['status'], 302);
        await expectLater(
          request(
            origin.resolve('/outside'),
            localOrigin: origin,
            allowUri: (uri) => uri.origin == origin.origin,
          ),
          throwsFormatException,
        );
      },
    );
  }
}
