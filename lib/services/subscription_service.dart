import 'dart:convert';
import 'dart:io';

import 'package:bs58/bs58.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/live.dart';
import '../models/site.dart';
import '../models/subscription.dart';
import 'config_service.dart';
import 'live_service.dart' show builtinLiveEpg, builtinLiveUrl, isBuiltinLiveUrl;

final subscriptionServiceProvider = Provider((ref) {
  return SubscriptionService(ref.read(configServiceProvider));
});

class SubscriptionSyncException implements Exception {
  const SubscriptionSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef _SourceConfiguration = ({
  List<SiteConfig>? sites,
  List<LiveSource>? lives,
  List<CustomCategory>? categories,
});

class SubscriptionService {
  SubscriptionService(this._configService, {Dio? dio})
    : _dio = dio ?? Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 15),
      ));

  final ConfigService _configService;
  final Dio _dio;
  final _refreshes = <(String, String), Future<void>>{};
  Future<void> _writes = Future.value();

  static Uri parseAddress(String url) {
    final uri = Uri.tryParse(_expandAddress(url.trim()));
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入有效的 HTTP 或 HTTPS 订阅链接');
    }
    return uri.removeFragment();
  }

  static String _expandAddress(String url) => switch (url) {
    '1111' => 'https://api.sxdd.eu.org?format=1&source=jin18',
    '2222' => 'https://api.sxdd.eu.org?format=1&source=jingjian',
    '8888' => 'https://api.sxdd.eu.org?format=1&source=full',
    _ => url,
  };

  Future<_SourceConfiguration> _download(String url, String? subscriptionId) async {
    final uri = parseAddress(url);
    final Response<String> response;
    try {
      response = await _dio.getUri<String>(
        uri,
        options: Options(responseType: ResponseType.plain),
      );
    } on DioException catch (error) {
      final message = switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '连接或下载超时',
        DioExceptionType.badCertificate => 'HTTPS 证书验证失败',
        DioExceptionType.badResponse => '服务器返回 HTTP ${error.response?.statusCode ?? '错误'}',
        _ when error.error is TlsException => 'HTTPS 握手失败，请检查发布方的订阅链接',
        _ when error.type == DioExceptionType.connectionError ||
            error.error is SocketException => '无法连接订阅服务器',
        _ => '无法下载订阅配置',
      };
      throw SubscriptionSyncException('${uri.host}：$message');
    }
    return _parse(_decode(response.data ?? ''), subscriptionId);
  }

  Map<String, dynamic> _decode(String content) {
    final text = content.trim();
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      try {
        json = jsonDecode(utf8.decode(base58.decode(text)));
      } on FormatException {
        throw const FormatException('订阅地址未返回有效的 JSON 或 Base58 配置');
      } on ArgumentError {
        throw const FormatException('订阅地址未返回有效的 JSON 或 Base58 配置');
      }
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('订阅配置必须是一个 JSON 对象');
    }
    return json;
  }

  _SourceConfiguration _parse(Map<String, dynamic> json, String? subscriptionId) {
    final sites = json['api_site'];
    final lives = json['lives'];
    final categories = json['custom_category'];
    if (sites == null && lives == null && categories == null) {
      throw const FormatException('配置缺少视频源、直播源或分类映射');
    }
    final from = subscriptionId == null ? 'custom' : 'subscription';
    try {
      return (
        sites: sites == null ? null : [
          for (final entry in (sites as Map<String, dynamic>).entries)
            SiteConfig(
              key: entry.key,
              name: entry.value['name'] ?? entry.key,
              api: entry.value['api'] ?? '',
              detail: entry.value['detail'],
              from: from,
              subscriptionId: subscriptionId,
            ),
        ],
        lives: lives == null ? null : [
          for (final entry in (lives as Map<String, dynamic>).entries)
            LiveSource(
              key: entry.key,
              name: entry.value['name'] ?? entry.key,
              // A subscription may hand down the built-in shortcut
              // code as a live url; store the canonical form.
              url: isBuiltinLiveUrl(
                    '${entry.value['url'] ?? entry.value['api'] ?? ''}',
                  )
                  ? builtinLiveUrl
                  : entry.value['url'] ?? entry.value['api'] ?? '',
              ua: entry.value['ua'] ?? entry.value['userAgent'],
              referer: entry.value['referer'] ?? entry.value['referrer'],
              epg:
                  entry.value['epg'] ??
                  (isBuiltinLiveUrl(
                        '${entry.value['url'] ?? entry.value['api'] ?? ''}',
                      )
                      ? builtinLiveEpg
                      : null),
              from: from,
              subscriptionId: subscriptionId,
            ),
        ],
        categories: categories == null ? null : [
          for (final category in categories as List<dynamic>)
            CustomCategory.fromJson({
              ...category as Map<String, dynamic>,
              'from': from,
              'subscriptionId': subscriptionId,
            }),
        ],
      );
    } on TypeError {
      throw const FormatException('视频源、直播源或分类映射的配置格式有误');
    } on NoSuchMethodError {
      throw const FormatException('视频源、直播源或分类映射的配置格式有误');
    }
  }

  Future<void> _apply(
    _SourceConfiguration data, {
    String? replaceId,
    List<Subscription>? subscriptions,
  }) async {
    final replace = replaceId != null;
    final sites = replace || data.sites != null
        ? {
            for (final site in await _configService.getSitesAll())
              if (!replace || site.subscriptionId != replaceId) site.api: site,
            for (final site in data.sites ?? const <SiteConfig>[]) site.api: site,
          }.values.toList()
        : null;
    final lives = replace || data.lives != null
        ? {
            for (final source in await _configService.getLiveSourcesAll())
              if (!replace || source.subscriptionId != replaceId) source.url: source,
            for (final source in data.lives ?? const <LiveSource>[]) source.url: source,
          }.values.toList()
        : null;
    final categories = replace || data.categories != null
        ? {
            for (final category in await _configService.getCategoriesAll())
              if (!replace || category.subscriptionId != replaceId) category.name: category,
            for (final category in data.categories ?? const <CustomCategory>[])
              category.name: category,
          }.values.toList()
        : null;
    await _configService.saveSubscriptionConfiguration(
      sites: sites, lives: lives, categories: categories, subscriptions: subscriptions,
    );
  }

  Future<T> _write<T>(Future<T> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> syncFromUrl(String url, {String? subscriptionId}) async {
    final data = await _download(url, subscriptionId);
    await _write(() => _apply(data));
  }

  Future<void> importFromJson(Map<String, dynamic> json, {String? subscriptionId}) async {
    final data = _parse(json, subscriptionId);
    await _write(() => _apply(data));
  }

  Future<void> refreshSubscription(Subscription sub) async {
    final key = (sub.id, sub.url);
    final refresh = _refreshes.putIfAbsent(key, () => _refresh(sub));
    try {
      await refresh;
    } finally {
      if (identical(_refreshes[key], refresh)) _refreshes.remove(key);
    }
  }

  Future<void> _refresh(Subscription sub) async {
    final data = await _download(sub.url, sub.id);
    await _write(() async {
      final subs = await _configService.getSubscriptions();
      final index = subs.indexWhere((current) => current.id == sub.id && current.url == sub.url);
      if (index == -1) throw const SubscriptionSyncException('订阅已更改，请重新刷新');
      subs[index] = subs[index].copyWith(lastUpdate: DateTime.now());
      await _apply(data, replaceId: sub.id, subscriptions: subs);
    });
  }

  /// The built-in live shortcut entered in 配置订阅管理 (Jason:
  /// 名称随便、链接输快捷码）: it is not a downloadable config, so
  /// adding it creates the bundled live source directly and makes
  /// it the source the live page opens. Returns the source.
  Future<LiveSource> addBuiltinLiveSource(String name) => _write(() async {
    final lives = await _configService.getLiveSourcesAll();
    final existing = lives.where((s) => isBuiltinLiveUrl(s.url)).firstOrNull;
    final source = LiveSource(
      key: existing?.key ??
          'builtin-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? (existing?.name ?? '直播') : name.trim(),
      url: builtinLiveUrl,
      epg: existing?.epg ?? builtinLiveEpg,
      // Always a plain custom source: keeping a previous
      // subscriptionId meant getLiveSources filtered it out when
      // that subscription was disabled/deleted, so adding the
      // shortcut appeared to do nothing. Disabled likewise reset.
      from: 'custom',
      disabled: false,
    );
    final updated = [
      for (final s in lives)
        if (s.key != source.key) s,
      source,
    ];
    await _configService.saveLiveSources(updated);
    await _configService.setSelectedLiveSourceKey(source.key);
    return source;
  });

  Future<void> saveSubscription(Subscription sub) => _write(() async {
    final subs = await _configService.getSubscriptions();
    final index = subs.indexWhere((current) => current.id == sub.id);
    if (index == -1) {
      subs.add(sub);
    } else {
      final current = subs[index];
      subs[index] = Subscription(
        id: sub.id, name: sub.name, url: sub.url, autoUpdate: sub.autoUpdate,
        enabled: current.enabled,
        lastUpdate: current.url == sub.url ? current.lastUpdate : null,
      );
    }
    await _configService.saveSubscriptionConfiguration(subscriptions: subs);
  });

  Future<void> setSubscriptionEnabled(String id, bool enabled) => _write(() async {
    final subs = await _configService.getSubscriptions();
    final index = subs.indexWhere((sub) => sub.id == id);
    if (index == -1) return;
    subs[index] = subs[index].copyWith(enabled: enabled);
    await _configService.saveSubscriptionConfiguration(subscriptions: subs);
  });

  Future<void> deleteSubscription(String id) => _write(() async {
    final subs = await _configService.getSubscriptions();
    subs.removeWhere((sub) => sub.id == id);
    await _apply((sites: null, lives: null, categories: null),
      replaceId: id, subscriptions: subs,
    );
  });

  Future<void> checkAndRefreshAutoUpdateSubscriptions() async {
    final subs = await _configService.getSubscriptions();
    final now = DateTime.now();
    for (final sub in subs) {
      if (!sub.autoUpdate || !sub.enabled) continue;
      final lastUpdate = sub.lastUpdate;
      if (lastUpdate != null && now.difference(lastUpdate).inHours < 24) continue;
      try {
        await refreshSubscription(sub);
      } catch (error) {
        debugPrint('自动更新订阅失败（${sub.name}）：$error');
      }
    }
  }
}

