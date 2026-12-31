import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bs58/bs58.dart';
import 'package:dio/dio.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/models/subscription.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/live_service.dart';
import 'package:echotv/services/subscription_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final config = ConfigService();
  final lastUpdate = DateTime.utc(2026, 12, 1);
  final subscription = Subscription(
    id: 'fixture',
    name: '测试订阅',
    url: 'https://fixture.test/?format=0&source=jin18',
    lastUpdate: lastUpdate,
  );
  final oldSite = SiteConfig(
    key: 'old', name: '旧站源', api: 'https://old.test/', subscriptionId: subscription.id,
  );
  final customSite = SiteConfig(key: 'custom', name: '自定义', api: 'https://custom.test/');
  const valid = '{"api_site":{"new":{"name":"新站源","api":"https://new.test/"}}}';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await config.saveSubscriptions([subscription]);
    await config.saveSites([oldSite, customSite]);
  });

  SubscriptionService service(FutureOr<String> Function() body) {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) async {
      expect(request.uri.query, 'format=0&source=jin18');
      expect(request.responseType, ResponseType.plain);
      try {
        final text = await body();
        handler.resolve(Response<String>(data: text, statusCode: 200, requestOptions: request));
      } catch (error) {
        handler.reject(DioException(requestOptions: request, error: error));
      }
    }));
    return SubscriptionService(config, dio: dio);
  }

  test('failed TLS refresh keeps the previous configuration and timestamp', () async {
    final sync = service(() => throw const HandshakeException('internal stack details'));
    await expectLater(
      sync.refreshSubscription(subscription),
      throwsA(isA<SubscriptionSyncException>().having(
        (error) => error.message, 'message', contains('HTTPS 握手失败'),
      )),
    );
    expect((await config.getSitesAll()).map((site) => site.key), ['old', 'custom']);
    expect((await config.getSubscriptions()).single.lastUpdate, lastUpdate);
  });

  test('HTML and partially invalid configuration cannot replace cached data', () async {
    for (final content in [
      '<html>unavailable</html>',
      '{"error":"expired"}',
      '{"api_site":{"valid":{"api":"https://new.test/"}},"lives":[]}',
    ]) {
      await expectLater(service(() => content).refreshSubscription(subscription), throwsFormatException);
      expect((await config.getSitesAll()).map((site) => site.key), ['old', 'custom']);
      expect((await config.getSubscriptions()).single.lastUpdate, lastUpdate);
    }
  });

  for (final encoded in [false, true]) {
    test('concurrent refreshes import a valid configuration once, Base58=$encoded', () async {
      var requests = 0;
      final sync = service(() {
        requests++;
        return encoded ? base58.encode(utf8.encode(valid)) : '\uFEFF$valid';
      });
      await Future.wait([
        sync.refreshSubscription(subscription),
        sync.refreshSubscription(subscription),
      ]);
      final sites = await config.getSitesAll();
      expect(sites.map((site) => site.key), ['custom', 'new']);
      expect(sites.last.subscriptionId, subscription.id);
      expect((await config.getSubscriptions()).single.lastUpdate!.isAfter(lastUpdate), isTrue);
      expect(requests, 1);
    });
  }

  test('a response from a previous URL cannot replace the current configuration', () async {
    final response = Completer<String>();
    final sync = service(() => response.future);
    final pending = expectLater(sync.refreshSubscription(subscription),
        throwsA(isA<SubscriptionSyncException>()));
    await sync.saveSubscription(subscription.copyWith(url: 'https://new.test/changed'));
    response.complete(valid);
    await pending;
    expect((await config.getSitesAll()).map((site) => site.key), ['old', 'custom']);
    expect((await config.getSubscriptions()).single.url, 'https://new.test/changed');
  });

  test('short codes expand, ordinary addresses pass through', () {
    expect(SubscriptionService.parseAddress('1111').toString(),
        'https://api.sxdd.eu.org?format=1&source=jin18');
    expect(SubscriptionService.parseAddress(' 2222 ').toString(),
        'https://api.sxdd.eu.org?format=1&source=jingjian');
    expect(SubscriptionService.parseAddress('8888').toString(),
        'https://api.sxdd.eu.org?format=1&source=full');
    expect(SubscriptionService.parseAddress('https://example.test/sub').toString(),
        'https://example.test/sub');
    expect(() => SubscriptionService.parseAddress('9999'),
        throwsA(isA<FormatException>()));
  });

  test('built-in live shortcut adds a live source and selects it', () async {
    final sync = SubscriptionService(config);
    final source = await sync.addBuiltinLiveSource('1');
    expect(source.name, '1');
    expect(source.url, builtinLiveUrl);
    expect(source.epg, builtinLiveEpg);
    final lives = await config.getLiveSourcesAll();
    expect(lives.map((s) => s.url), [builtinLiveUrl]);
    // The live page opens the just-added source.
    expect(await config.getSelectedLiveSourceKey(), source.key);
    // Adding again updates in place, never duplicates.
    final again = await sync.addBuiltinLiveSource('2');
    expect(again.key, source.key);
    expect((await config.getLiveSourcesAll()).length, 1);
    expect((await config.getLiveSourcesAll()).single.name, '2');
  });

  test('subscription handing down the shortcut code stores canonical live url',
      () async {
    final sync = SubscriptionService(config);
    await sync.importFromJson({
      'lives': {
        'a': {'name': '内置', 'url': '3333'},
        'b': {'name': '普通', 'url': 'https://example.test/live.m3u'},
      },
    });
    final lives = await config.getLiveSourcesAll();
    expect(lives.firstWhere((s) => s.key == 'a').url, builtinLiveUrl);
    expect(lives.firstWhere((s) => s.key == 'a').epg, builtinLiveEpg);
    expect(lives.firstWhere((s) => s.key == 'b').url,
        'https://example.test/live.m3u');
  });
}
