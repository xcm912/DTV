import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/site.dart';
import 'hiker_http.dart';

class WebSource {
  const WebSource(this.id, this.title, this.content, {this.address, this.enabled = true});

  final String id;
  final String title;
  final String content;
  final Uri? address;
  final bool enabled;

  String get location => address?.toString() ?? '本地 HTML 网页';

  Map<String, Object?> toJson({bool withContent = false}) => {
    'title': title, if (address != null) 'url': address.toString(),
    'enabled': enabled, if (withContent && address == null) 'html': content,
  };
}

typedef WebSourceLookup = Future<Object?> Function(WebSource source, Map<String, Object?> job);
typedef WebPlayback = ({Uri url, Map<String, String> headers});

class WebSourceService {
  WebSourceService({this.lookup, this.onChanged});
  final WebSourceLookup? lookup;
  final void Function()? onChanged;
  static const maxBytes = 2 * 1024 * 1024;
  static const maxBundleBytes = 16 * 1024 * 1024;
  static const _prefix = 'dtv_web_source_';
  static const _index = 'dtv_web_sources';
  static String _metadata(String id) => '${_prefix}metadata_$id';

  Future<List<WebSource>> sources() async {
    final prefs = await SharedPreferences.getInstance();
    final sources = <WebSource>[];
    for (final id in prefs.getStringList(_index) ?? const <String>[]) {
      final content = prefs.getString('$_prefix$id');
      final stored = prefs.getString(_metadata(id));
      final metadata = stored == null ? const {} : jsonDecode(stored) as Map;
      final online = HikerHttp.url(metadata['url']);
      if (content == null && online == null) continue;
      final title = metadata['title'] as String? ?? _parse(id, content ?? '').title;
      sources.add(WebSource(id, title, content ?? '', address: online, enabled: metadata['enabled'] != false));
    }
    return sources;
  }

  Future<WebSource> add(List<int> bytes) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('请选择不超过 2 MB 的 HTML 文件');
    }
    final content = utf8.decode(bytes);
    if (!RegExp(r'<(?:!doctype\s+html|html\b|head\b|body\b|script\b)', caseSensitive: false)
        .hasMatch(content)) {
      throw const FormatException('文件中没有 HTML 页面');
    }
    final source = _parse(sha256.convert(bytes).toString(), content);
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getStringList(_index) ?? [];
    if (index.contains(source.id)) return source;
    if (!await prefs.setString('$_prefix${source.id}', content)) {
      throw StateError('无法保存网页源');
    }
    if (!await prefs.setStringList(_index, [...index, source.id])) {
      await prefs.remove('$_prefix${source.id}');
      throw StateError('无法保存网页源列表');
    }
    onChanged?.call();
    return source;
  }

  Future<WebSource> addOnline(String input, {String? title}) async {
    final address = HikerHttp.url(input.trim());
    if (address == null) throw const FormatException('请输入完整的 HTTP(S) 网页地址');
    final existing = (await sources()).where((source) => source.address == address).firstOrNull;
    if (existing != null) return existing;
    final random = Random.secure();
    final id = 'online_${base64UrlEncode(List<int>.generate(18, (_) => random.nextInt(256)))}';
    final source = WebSource(id, _title(title ?? '', address.host), '', address: address);
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getStringList(_index) ?? [];
    if (!await prefs.setString(_metadata(id), jsonEncode(source.toJson()))) {
      throw StateError('无法保存网页源');
    }
    if (!await prefs.setStringList(_index, [...index, id])) {
      await prefs.remove(_metadata(id));
      throw StateError('无法保存网页源列表');
    }
    onChanged?.call();
    return source;
  }

  Future<void> update(WebSource source, {String? title, String? url, bool? enabled}) async {
    final address = url == null ? source.address : HikerHttp.url(url.trim());
    if (url != null && address == null) {
      throw const FormatException('请输入完整的 HTTP(S) 网页地址');
    }
    if (address != null && address != source.address &&
        (await sources()).any((item) => item.id != source.id && item.address == address)) {
      throw const FormatException('已有相同网页地址的来源');
    }
    final updated = WebSource(
      source.id, _title(title ?? source.title, source.title), source.content,
      address: address, enabled: enabled ?? source.enabled,
    );
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_metadata(source.id), jsonEncode(updated.toJson()))) {
      throw StateError('无法更新网页源');
    }
    onChanged?.call();
  }

  Future<void> move(WebSource source, int direction) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(_index) ?? [];
    final index = ids.indexOf(source.id);
    final next = index + direction;
    if (index < 0 || next < 0 || next >= ids.length) return;
    ids.insert(next, ids.removeAt(index));
    if (!await prefs.setStringList(_index, ids)) throw StateError('无法保存网页源顺序');
    onChanged?.call();
  }

  Future<void> remove(WebSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getStringList(_index) ?? [];
    if (!await prefs.setStringList(_index, index.where((id) => id != source.id).toList())) {
      throw StateError('无法删除网页源');
    }
    await prefs.remove('$_prefix${source.id}');
    await prefs.remove(_storageKey(source));
    await prefs.remove(_metadata(source.id));
    onChanged?.call();
  }

  static WebSource _parse(String id, String content) {
    final title = html.parse(content).querySelector('title')?.text.trim() ?? '';
    return WebSource(id, _title(title, '网页源'), content);
  }

  static String _title(String input, String fallback) =>
      input.trim().isEmpty ? fallback : String.fromCharCodes(input.trim().runes.take(80));

  Future<String> document(WebSource source) {
    if (source.address case final address?) {
      return HikerHttp.read(address, maxBytes: maxBytes, timeout: const Duration(seconds: 8), localOrigin: address);
    }
    return Future.value(source.content);
  }

  Future<List<VideoDetail>> search(WebSource source, String query) async {
    if (!source.enabled || lookup == null) return [];
    final value = await lookup!(source, {'method': 'search', 'query': query});
    return _rows(value).take(100)
        .map((row) => _video(source, row))
        .nonNulls
        .toList();
  }

  Future<VideoDetail> detail(WebSource source, VideoDetail item) async {
    if (item.playGroups.isNotEmpty || lookup == null) return item;
    final value = await lookup!(source, {'method': 'detail', 'id': item.id});
    final rows = _rows(value);
    final detail = rows.isEmpty ? null : _video(source, rows.first, fallback: item);
    if (detail == null || detail.playGroups.isEmpty) {
      throw const FormatException('网页未提供可播放剧集，请在网页源中打开');
    }
    return detail;
  }

  Future<WebPlayback> playback(WebSource source, String episode) async {
    final token = jsonDecode(episode) as Map;
    Object? result = token;
    if (token['url'] == null && lookup != null) {
      result = await lookup!(source, {'method': 'play', 'id': token['id']});
    }
    final record = result is Map ? result : {'url': result};
    final url = HikerHttp.url(record['url'], source.address);
    if (url == null) throw const FormatException('网页未返回可播放地址');
    return (url: url, headers: HikerHttp.headers(record['headers'] ?? record['header']));
  }

  static Iterable<Map> _rows(Object? data) {
    if (data is List) return data.whereType<Map>();
    if (data is! Map) return const [];
    final rows = data['items'] ?? data['list'] ?? data['videos'];
    return rows is List ? rows.whereType<Map>() : [data];
  }

  static VideoDetail? _video(WebSource source, Map row, {VideoDetail? fallback}) {
    final id = (row['vod_id'] ?? row['id'] ?? fallback?.id)?.toString().trim() ?? '';
    final title = (row['vod_name'] ?? row['title'] ?? fallback?.title)?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final groups = <PlayGroup>[];
    final direct = row['episodes'];
    if (direct is List) {
      final episodes = direct.whereType<Map>().where((entry) => entry['url'] != null || entry['id'] != null).take(300).toList();
      if (episodes.isNotEmpty) {
        groups.add(PlayGroup(
          name: '网页线路',
          titles: episodes.map((e) => (e['name'] ?? e['title'] ?? '播放').toString()).toList(),
          urls: episodes.map((e) => jsonEncode({
            if (e['url'] != null) 'url': e['url'], 'id': e['id'],
            'headers': e['headers'] ?? row['headers'],
          })).toList(),
        ));
      }
    }
    final playFrom = (row['vod_play_from'] ?? '网页线路').toString().split(r'$$$');
    final playUrls = (row['vod_play_url'] ?? '').toString().split(r'$$$');
    for (var i = 0; i < playUrls.length; i++) {
      final urls = <String>[];
      final titles = <String>[];
      for (final entry in playUrls[i].split('#')) {
        final divider = entry.indexOf(r'$');
        if (divider < 0 || divider == entry.length - 1) continue;
        final value = entry.substring(divider + 1);
        titles.add(entry.substring(0, divider));
        final direct = HikerHttp.url(value);
        urls.add(jsonEncode(direct == null ? {'id': value} : {'url': value, 'headers': row['headers']}));
      }
      if (urls.isNotEmpty) {
        groups.add(PlayGroup(name: i < playFrom.length ? playFrom[i] : '网页线路', urls: urls, titles: titles));
      }
    }
    final url = row['url'];
    if (groups.isEmpty && url is String) {
      groups.add(PlayGroup(name: '网页线路', urls: [jsonEncode({'url': url, 'headers': row['headers']})], titles: ['播放']));
    }
    final poster = HikerHttp.url(row['vod_pic'] ?? row['poster'] ?? fallback?.poster, source.address);
    return VideoDetail(
      id: id, title: title, poster: poster?.toString() ?? '',
      source: source.id, sourceName: source.title, playGroups: groups,
      year: (row['vod_year'] ?? row['year'] ?? fallback?.year)?.toString(),
      desc: (row['vod_content'] ?? row['description'] ?? fallback?.desc)?.toString(),
      isWebSource: true,
    );
  }

  static String _storageKey(WebSource source) => '${_prefix}storage_${source.id}';

  Future<Map<String, String>> storage(WebSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey(source));
    return raw == null ? {} : Map<String, String>.from(jsonDecode(raw) as Map);
  }

  Future<void> store(WebSource source, Object? key, Object? value) async {
    if (key is! String || key.length > 512 || (value != null && value is! String)) {
      throw const FormatException('网页缓存格式无效');
    }
    final prefs = await SharedPreferences.getInstance();
    final snapshot = await storage(source);
    if (value == null) {
      snapshot.remove(key);
    } else {
      snapshot[key] = value as String;
    }
    final data = jsonEncode(snapshot);
    if (data.length > 512 * 1024) throw const FormatException('网页缓存已满');
    if (!await prefs.setString(_storageKey(source), data)) {
      throw StateError('无法保存网页缓存');
    }
  }

  static String prepare(String content, String sdk, String token, Map<String, String> storage, {Uri? base}) {
    final baseTag = base == null ? '' : '<base href="${const HtmlEscape(HtmlEscapeMode.attribute).convert(base.toString())}">';
    final script = '$baseTag<script>${bootstrap(sdk, token, storage)}</script>';
    final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(content);
    if (head != null) return content.replaceRange(head.end, head.end, script);
    final doctype = RegExp(r'^\s*<!doctype\s+html[^>]*>', caseSensitive: false).firstMatch(content);
    final start = doctype?.end ?? 0;
    return content.replaceRange(start, start, script);
  }

  static String bootstrap(String sdk, String token, Map<String, String> storage, {bool online = false}) {
    String literal(Object value) => jsonEncode(value).replaceAll('<', r'\u003c');
    return 'window.__dtvKeepOriginStorage=$online;\n${sdk.replaceFirst('__DTV_TOKEN__', literal(token)).replaceFirst('__DTV_STORAGE__', literal(storage))}';
  }

  static Future<Map<String, Object>> request(Object? address, Object? options, {Uri? base}) async {
    final url = HikerHttp.url(address, base);
    if (url == null) throw const FormatException('网页请求需要 HTTP(S) 地址');
    final args = options is Map ? options : const {};
    final method = (args['method'] ?? 'GET').toString().toUpperCase();
    if (!const {'GET', 'POST', 'HEAD'}.contains(method)) {
      throw const FormatException('网页请求方法不受支持');
    }
    final headers = HikerHttp.headers(args['headers']);
    final data = args['data'] ?? args['body'];
    final body = method == 'POST' && data != null
        ? (data is String ? data : jsonEncode(data)) : null;
    if (body != null && body.length > 128 * 1024) {
      throw const FormatException('网页请求内容过大');
    }
    if (data is Map) headers.putIfAbsent('content-type', () => 'application/json');
    final millis = args['timeout'];
    final timeout = Duration(milliseconds: millis is num ? millis.toInt().clamp(500, 20000) : 12000);
    try {
      final payload = args['responseType'] == 'arraybuffer'
          ? base64Encode(await HikerHttp.readBytes(url, method: method, headers: headers, body: body, timeout: timeout, localOrigin: base))
          : await HikerHttp.read(url, method: method, headers: headers, body: body, timeout: timeout, localOrigin: base);
      return {'ok': true, 'status': 200, 'body': payload};
    } on HttpException catch (error) {
      return {'ok': false, 'status': int.tryParse(error.message.replaceFirst('HTTP ', '')) ?? 0, 'body': ''};
    }
  }
}
