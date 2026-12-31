import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// FM 电台 (Jason 1.1.67, mobile only): subscription playlists in
/// the shape iPlayr uses — JSON `{title, data: [{name, logo, url}]}`
/// — plus the common aliases and plain m3u/m3u8 playlists
/// (#EXTINF with tvg-logo / group-title). Parsing is pure and
/// unit-tested; nothing here touches existing playback paths.
class FmStation {
  const FmStation({
    required this.name,
    required this.url,
    this.logo,
    this.group,
  });

  final String name;
  final String url;
  final String? logo;
  final String? group;

  String get identity => '$name|$url';
}

class FmSubscription {
  const FmSubscription({
    required this.id,
    required this.name,
    required this.url,
  });

  final String id;
  final String name;
  final String url;

  Map<String, String> toJson() => {'id': id, 'name': name, 'url': url};

  static FmSubscription? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    final url = value['url']?.toString() ?? '';
    if (id.isEmpty || url.isEmpty) return null;
    final name = value['name']?.toString().trim() ?? '';
    return FmSubscription(id: id, name: name.isEmpty ? 'FM订阅' : name, url: url);
  }
}

class FmRadioException implements Exception {
  const FmRadioException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Normalises a user-typed subscription link: trims, adds https://
/// when the scheme is missing, percent-encodes non-ASCII path
/// segments (Chinese file names like 国内电台.json).
Uri parseFmSubscriptionUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) {
    throw const FormatException('请输入 FM 订阅链接');
  }
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw const FormatException('请输入有效的 HTTP 或 HTTPS 订阅链接');
  }
  return uri;
}

String _resolve(String value, Uri? base) {
  final text = value.trim();
  if (text.isEmpty || base == null) return text;
  return base.resolve(text).toString();
}

String? _firstString(Map<dynamic, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is num) return value.toString();
  }
  return null;
}

FmStation? _stationFromMap(
  Map<dynamic, dynamic> map,
  Uri? base,
  String? group,
) {
  final url = _firstString(map, const [
    'url',
    'stream',
    'src',
    'playUrl',
    'play_url',
    'address',
    'link',
    'href',
  ]);
  if (url == null) return null;
  final name =
      _firstString(map, const [
        'name',
        'title',
        'label',
        'station',
        'name_cn',
      ]) ??
      '未命名电台';
  final logo = _firstString(map, const [
    'logo',
    'icon',
    'image',
    'pic',
    'cover',
    'thumb',
    'tvg-logo',
  ]);
  final ownGroup =
      _firstString(map, const ['group', 'category', 'type', 'genre']) ?? group;
  return FmStation(
    name: name,
    url: _resolve(url, base),
    logo: logo == null ? null : _resolve(logo, base),
    group: ownGroup,
  );
}

void _collectJson(
  Object? node,
  Uri? base,
  String? group,
  List<FmStation> out,
  int depth,
) {
  if (depth > 6 || node == null) return;
  if (node is List) {
    for (final item in node) {
      _collectJson(item, base, group, out, depth + 1);
    }
    return;
  }
  if (node is Map) {
    final station = _stationFromMap(node, base, group);
    if (station != null) {
      out.add(station);
      return;
    }
    // Group containers: {title/name: 分组名, data/list/channels: [...]}
    final groupName =
        _firstString(node, const ['group', 'category', 'genre']) ??
        (node.containsKey('data') ||
                node.containsKey('list') ||
                node.containsKey('channels') ||
                node.containsKey('stations') ||
                node.containsKey('children')
            ? _firstString(node, const ['name', 'title', 'label'])
            : null);
    for (final key in const [
      'data',
      'list',
      'channels',
      'stations',
      'items',
      'radio',
      'fm',
      'children',
    ]) {
      if (node.containsKey(key)) {
        _collectJson(node[key], base, groupName ?? group, out, depth + 1);
      }
    }
    // {分组名: [...], 分组名2: [...]} shape.
    if (out.isEmpty || group == null) {
      for (final entry in node.entries) {
        if (entry.value is List &&
            !const {
              'data',
              'list',
              'channels',
              'stations',
              'items',
              'radio',
              'fm',
              'children',
            }.contains(entry.key)) {
          _collectJson(entry.value, base, entry.key.toString(), out, depth + 1);
        }
      }
    }
  }
}

List<FmStation> _parseM3u(String text, Uri? base) {
  final stations = <FmStation>[];
  String? name;
  String? logo;
  String? group;
  final attr = RegExp(r'([\w-]+)="([^"]*)"');
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF')) {
      final attrs = {
        for (final m in attr.allMatches(line)) m.group(1)!: m.group(2)!,
      };
      logo = attrs['tvg-logo'] ?? attrs['logo'];
      group = attrs['group-title'] ?? attrs['group'];
      final comma = line.lastIndexOf(',');
      name = comma >= 0 ? line.substring(comma + 1).trim() : null;
      if (name == null || name.isEmpty) name = attrs['tvg-name'];
      continue;
    }
    if (line.startsWith('#')) continue;
    // Plain "台名,地址" / "分组,#genre#" text lists.
    if (name == null && line.contains(',')) {
      final split = line.indexOf(',');
      final left = line.substring(0, split).trim();
      final right = line.substring(split + 1).trim();
      if (right == '#genre#') {
        group = left;
        continue;
      }
      if (right.startsWith('http')) {
        stations.add(
          FmStation(
            name: left.isEmpty ? '未命名电台' : left,
            url: _resolve(right, base),
            group: group,
          ),
        );
        continue;
      }
    }
    stations.add(
      FmStation(
        name: (name == null || name.isEmpty) ? '未命名电台' : name,
        url: _resolve(line, base),
        logo: logo == null ? null : _resolve(logo, base),
        group: group,
      ),
    );
    name = null;
    logo = null;
  }
  return stations;
}

/// Parses an FM subscription body: iPlayr-style JSON first, then
/// m3u/m3u8 / plain text lists. Duplicates (same name+url) drop.
List<FmStation> parseFmPlaylist(String body, {Uri? sourceUrl}) {
  final text = body.trim();
  if (text.isEmpty) return const [];
  List<FmStation> stations;
  if (text.startsWith('{') || text.startsWith('[')) {
    try {
      final decoded = jsonDecode(text);
      final out = <FmStation>[];
      _collectJson(decoded, sourceUrl, null, out, 0);
      stations = out;
    } on FormatException {
      stations = _parseM3u(text, sourceUrl);
    }
  } else {
    stations = _parseM3u(text, sourceUrl);
  }
  final seen = <String>{};
  return [
    for (final station in stations)
      if (station.url.isNotEmpty && seen.add(station.identity)) station,
  ];
}

/// Subscription storage + fetching. Subscriptions live only on
/// this device (SharedPreferences), like every other source list.
class FmRadioStore {
  FmRadioStore({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {'User-Agent': 'DTV FM Radio'},
            ),
          );

  final Dio _dio;
  static const _subsKey = 'fm_subscriptions_v1';
  static const _selectedKey = 'fm_selected_subscription_v1';

  Future<List<FmSubscription>> subscriptions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_subsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (FmSubscription.fromJson(item) case final sub?) sub,
      ];
    } on FormatException {
      return const [];
    }
  }

  Future<void> _save(List<FmSubscription> subs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _subsKey,
      jsonEncode([for (final sub in subs) sub.toJson()]),
    );
  }

  Future<FmSubscription> add(String name, String url) async {
    final uri = parseFmSubscriptionUrl(url);
    final subs = [...await subscriptions()];
    final sub = FmSubscription(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim().isEmpty ? uri.host : name.trim(),
      url: uri.toString(),
    );
    subs.add(sub);
    await _save(subs);
    await select(sub.id);
    return sub;
  }

  Future<void> remove(String id) async {
    final subs = [...await subscriptions()]..removeWhere((s) => s.id == id);
    await _save(subs);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_selectedKey) == id) {
      if (subs.isEmpty) {
        await prefs.remove(_selectedKey);
      } else {
        await prefs.setString(_selectedKey, subs.first.id);
      }
    }
  }

  Future<String?> selectedId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_selectedKey);
  }

  Future<void> select(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_selectedKey, id);
  }

  Future<List<FmStation>> fetchStations(FmSubscription sub) async {
    final uri = parseFmSubscriptionUrl(sub.url);
    final Response<String> response;
    try {
      response = await _dio.getUri<String>(
        uri,
        options: Options(responseType: ResponseType.plain),
      );
    } on DioException catch (error) {
      throw FmRadioException(switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '连接订阅超时，请检查网络后重试',
        DioExceptionType.badResponse =>
          '订阅服务器返回 HTTP ${error.response?.statusCode ?? '错误'}',
        _ => '无法下载 FM 订阅，请检查链接和网络',
      });
    }
    final stations = parseFmPlaylist(response.data ?? '', sourceUrl: uri);
    if (stations.isEmpty) {
      throw const FmRadioException('这个订阅里没有解析到电台，请确认链接是 FM 的 JSON 或 m3u 订阅');
    }
    return stations;
  }
}
