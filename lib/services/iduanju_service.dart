import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';

import 'hiker_codec.dart';
import 'hiker_http.dart';
import 'hiker_media_proxy.dart';
import 'hiker_runtime.dart';
import 'iduanju_session.dart';
import 'iduanju_windows_http.dart';

typedef IduanJuObject = Map<String, dynamic>;

IduanJuObject idjObject(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

List<IduanJuObject> idjRows(Object? value) =>
    value is List ? value.whereType<IduanJuObject>().toList() : const [];

String idjText(Object? value) =>
    value is String || value is num ? value.toString().trim() : '';

class IduanJuPlugin {
  IduanJuPlugin(this.manifest, this.script, {this.enabled = true});

  final IduanJuObject manifest;
  final String script;
  final bool enabled;

  String get id => idjText(manifest['id']);
  String get name => idjText(manifest['name']);
  String get type => idjText(manifest['type']);
  String get version => idjText(manifest['version']);
  bool get adult => manifest['adult'] == true;
  IduanJuObject get permissions => idjObject(manifest['permissions']);
  bool supports(String name) =>
      manifest['capabilities'] is List && (manifest['capabilities'] as List).contains(name);

  bool allows(Uri uri, {bool media = false}) {
    final domains = (media ? permissions['media'] ?? permissions['http'] : permissions['http']);
    if (domains is! List || uri.userInfo.isNotEmpty ||
        !(uri.scheme == 'https' && uri.port == 443 || uri.scheme == 'http' && uri.port == 80) ||
        InternetAddress.tryParse(uri.host) != null || !uri.host.contains('.')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return domains.whereType<String>().any((domain) {
      final normalized = domain.toLowerCase();
      return normalized.startsWith('*.')
          ? host.endsWith(normalized.substring(1))
          : host == normalized;
    });
  }

  Uri? media(Object? value) {
    final uri = HikerHttp.url(value);
    return uri != null && allows(uri, media: true) ? uri : null;
  }

  static const types = {'shortdrama', 'video', 'comic', 'live', 'novel', 'music'};
  static final _identifier = RegExp(r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+$');
  static final _version = RegExp(r'^\d+\.\d+(?:\.\d+)?$');
  static final _entry = RegExp(r'^[A-Za-z0-9_-]+\.js$');
  static final _domain = RegExp(r'^(?:\*\.)?(?:[A-Za-z0-9-]+\.)+[A-Za-z0-9-]+$');
  static final _export = RegExp(r'^[ \t]*export[ \t]+default\s+', multiLine: true);

  factory IduanJuPlugin.parse(IduanJuObject manifest, String script, {bool enabled = true}) {
    final plugin = IduanJuPlugin(manifest, script, enabled: enabled);
    final entry = idjText(manifest['entry']);
    if (manifest['schema'] != 1 || !_identifier.hasMatch(plugin.id) ||
        plugin.id.length > 150 || plugin.name.isEmpty || plugin.name.length > 100 ||
        !_version.hasMatch(plugin.version) || !types.contains(plugin.type) ||
        manifest['adult'] is! bool || !_entry.hasMatch(entry)) {
      throw const FormatException('iDuanJu 插件清单格式无效');
    }
    for (final field in ['http', 'media']) {
      final domains = plugin.permissions[field];
      if (domains == null && field == 'media') continue;
      if (domains is! List || domains.length > 160 || domains.any((value) =>
          value is! String || !_domain.hasMatch(value))) {
        throw FormatException('插件的 $field 域名声明无效');
      }
    }
    if (script.isEmpty || utf8.encode(script).length > 1024 * 1024 ||
        !_export.hasMatch(script)) {
      throw const FormatException('插件需包含一个导出默认对象的 JS 文件');
    }
    final integrity = idjObject(manifest['integrity']);
    final checksum = integrity['files'] is Map
        ? idjObject(integrity['files'])[entry] : integrity[entry];
    if (integrity.isNotEmpty && checksum == null) {
      throw const FormatException('插件入口缺少完整性校验值');
    }
    if (checksum != null &&
        checksum != 'sha256-${base64Encode(crypto.sha256.convert(utf8.encode(script)).bytes)}') {
      throw const FormatException('插件的 SHA-256 校验失败');
    }
    return plugin;
  }

  String get executable => script.replaceFirst(_export, 'return ');
  IduanJuObject toJson() => {'manifest': manifest, 'script': script, 'enabled': enabled};
}

class IduanJuSubscription {
  IduanJuSubscription(this.url, this.name, this.entries);
  final Uri url;
  final String name;
  final List<IduanJuObject> entries;

  factory IduanJuSubscription.parse(Uri url, IduanJuObject data) {
    final entries = idjRows(data['plugins']);
    if (data['plugins'] is! List || entries.length > 500) {
      throw const FormatException('iDuanJu 订阅目录格式无效');
    }
    return IduanJuSubscription(url, idjText(data['name']).isEmpty ? url.host : idjText(data['name']), entries);
  }

  Uri pluginUrl(IduanJuObject entry) {
    final uri = HikerHttp.url(entry['manifest'] ?? entry['url'], url);
    if (uri == null) throw const FormatException('插件下载地址无效');
    return uri;
  }

  IduanJuObject toJson() => {'name': name, 'plugins': entries, 'url': url.toString()};
}

final iduanjuServiceProvider = Provider<IduanJuService>((_) => IduanJuService());

class IduanJuService {
  IduanJuService({
    Future<String> Function(String)? evaluate,
    Future<Map<String, dynamic>> Function(Uri, {
      required bool Function(Uri) allowUri, String method,
      Map<String, String> headers, List<int>? body, String responseType,
      Duration timeout, bool followRedirects,
    })? request,
  }) : _evaluate = evaluate ?? HikerRuntime.evaluateQuickJs,
       _request = request;

  static const official = 'https://my-name-is-alan.github.io/idj-plugins/subscription.json';
  static const _pluginsKey = 'iduanju_plugins_v1';
  static const _subscriptionsKey = 'iduanju_subscriptions_v1';
  final Future<String> Function(String) _evaluate;
  final Future<Map<String, dynamic>> Function(Uri, {
    required bool Function(Uri) allowUri, String method,
    Map<String, String> headers, List<int>? body, String responseType,
    Duration timeout, bool followRedirects,
  })? _request;
  final _running = <String, Future<void>>{};
  final _browse = <String, ({DateTime expires, IduanJuObject result})>{};
  Future<void> _writes = Future.value();

  Future<List<IduanJuPlugin>> _installed() async {
    final prefs = await SharedPreferences.getInstance();
    final installed = idjRows(jsonDecode(prefs.getString(_pluginsKey) ?? '[]')).map((item) =>
      IduanJuPlugin(idjObject(item['manifest']), idjText(item['script']), enabled: item['enabled'] != false),
    ).toList();
    return installed;
  }

  Future<List<IduanJuPlugin>> plugins() async => [for (final p in await _installed()) await configured(p)];

  Future<void> _saveCookies(String id, List<dynamic> before, List<dynamic> after) => _write(() async {
    final key = IduanJuSession.cookieKey;
    final old = {for (final row in before.whereType<Map>()) key(row): row};
    final fresh = {for (final row in after.whereType<Map>()) key(row): row};
    final changed = {...old.keys, ...fresh.keys}.where((k) => jsonEncode(old[k]) != jsonEncode(fresh[k]));
    final data = await options(id);
    final current = {for (final row in (data['cookies'] as List? ?? []).whereType<Map>()) key(row): row};
    for (final k in changed) {
      // Preserve a manual edit or a newer response for this same cookie.
      if (jsonEncode(current[k]) != jsonEncode(old[k])) continue;
      if (fresh[k] == null) { current.remove(k); } else { current[k] = fresh[k]!; }
    }
    final rows = current.values.toList();
    if (rows.length > 300) rows.removeRange(0, rows.length - 300);
    while (rows.isNotEmpty && utf8.encode(jsonEncode(rows)).length > 128 * 1024) { rows.removeAt(0); }
    data['cookies'] = rows;
    final value = jsonEncode(data);
    if (utf8.encode(value).length <= 256 * 1024) {
      await (await SharedPreferences.getInstance()).setString('iduanju_options_$id', value);
    }
  });

  final _logs = <String, List<String>>{};
  List<String> logs(String id) => List.unmodifiable(_logs[id] ?? const <String>[]);
  void _log(String id, String message) {
    final rows = _logs.putIfAbsent(id, () => []);
    rows.add('${DateTime.now().toIso8601String().substring(11, 19)} $message');
    if (rows.length > 80) rows.removeAt(0);
  }

  Future<IduanJuObject> options(String id) async => idjObject(jsonDecode(
    (await SharedPreferences.getInstance()).getString('iduanju_options_$id') ?? '{}'));

  Future<IduanJuPlugin> configured(IduanJuPlugin plugin) async {
    final data = await options(plugin.id);
    return IduanJuPlugin({...plugin.manifest, 'permissions': {
      ...plugin.permissions,
      for (final field in ['http', 'media']) if (data[field] is List) field: data[field],
    }}, plugin.script, enabled: plugin.enabled);
  }

  Future<void> saveOptions(IduanJuPlugin plugin, IduanJuObject data) => _write(() async {
    for (final field in ['http', 'media']) {
      final domains = data[field];
      if (domains != null && (domains is! List || domains.length > 160 || domains.any((d) =>
          d is! String || !IduanJuPlugin._domain.hasMatch(d) || d.contains('..') ||
          d.split('.').any((label) => label.startsWith('-') || label.endsWith('-')) ||
          InternetAddress.tryParse(d) != null))) {
        throw FormatException('$field 域名无效，只允许 example.com 或 *.example.com');
      }
    }
    if (data['settings'] != null && data['settings'] is! Map) throw const FormatException('设置必须为 JSON 对象');
    final userAgent = idjText(data['userAgent']);
    if (userAgent.length > 2048 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(userAgent)) {
      throw const FormatException('User-Agent 无效');
    }
    if (data['cookies'] != null) {
      if (data['cookies'] is! List) throw const FormatException('Cookie 必须为 JSON 数组');
      IduanJuSession.validate(data['cookies']);
    }
    final login = idjText(data['loginUrl']);
    final effective = IduanJuPlugin({...plugin.manifest, 'permissions': {
      ...plugin.permissions, for (final field in ['http', 'media']) if (data[field] != null) field: data[field],
    }}, plugin.script);
    var saved = data;
    if (login.isNotEmpty && (HikerHttp.url(login) == null || !effective.allows(Uri.parse(login)))) {
      final previous = await options(plugin.id);
      if (login != idjText(previous['loginUrl'])) {
        throw const FormatException('验证页必须使用已授权的 HTTP(S) 域名');
      }
      saved = {...data}..remove('loginUrl');
    }
    final text = jsonEncode(saved);
    if (utf8.encode(text).length > 256 * 1024) throw const FormatException('插件设置数据过大');
    if (!await (await SharedPreferences.getInstance()).setString('iduanju_options_${plugin.id}', text)) {
      throw const FormatException('保存失败，请重试');
    }
    _browse.clear();
  });

  Future<IduanJuObject> storage(String id) async => idjObject(jsonDecode(
    (await SharedPreferences.getInstance()).getString('iduanju_state_$id') ?? '{}'));

  Future<void> saveStorage(String id, IduanJuObject state) async {
    await (_running[id] ?? Future.value());
    final text = jsonEncode(state);
    if (utf8.encode(text).length > 1024 * 1024) throw const FormatException('插件私有存储不能超过 1 MB');
    if (!await (await SharedPreferences.getInstance()).setString('iduanju_state_$id', text)) {
      throw const FormatException('保存失败，请重试');
    }
    _browse.clear();
  }

  Future<void> clearData(IduanJuPlugin plugin) async {
    await (_running[plugin.id] ?? Future.value());
    final data = (await options(plugin.id))..remove('cookies');
    await saveOptions(plugin, data);
    await (await SharedPreferences.getInstance()).remove('iduanju_state_${plugin.id}');
    _browse.clear();
    _logs.remove(plugin.id);
  }

  Future<List<IduanJuSubscription>> subscriptions() async {
    final prefs = await SharedPreferences.getInstance();
    return idjRows(jsonDecode(prefs.getString(_subscriptionsKey) ?? '[]')).map((item) =>
      IduanJuSubscription.parse(Uri.parse(idjText(item['url'])), item),
    ).toList();
  }

  Future<T> _write<T>(Future<T> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save(String key, List<IduanJuObject> rows) async {
    final value = jsonEncode(rows);
    if (utf8.encode(value).length > 20 * 1024 * 1024) {
      throw const FormatException('插件存储空间已满');
    }
    if (!await (await SharedPreferences.getInstance()).setString(key, value)) {
      throw const FormatException('保存失败，请重试');
    }
  }

  Future<void> install(IduanJuPlugin plugin) => _write(() async {
    final installed = await _installed();
    final index = installed.indexWhere((item) => item.id == plugin.id);
    if (index < 0) {
      installed.add(plugin);
    } else {
      final old = installed[index];
      List<int> parts(String v) => v.split('.').map(int.parse).toList();
      final oldVersion = parts(old.version);
      final newVersion = parts(plugin.version);
      var compare = 0;
      for (var i=0; i<3 && compare==0; i++) {
        compare = (i < newVersion.length ? newVersion[i] : 0)
            .compareTo(i < oldVersion.length ? oldVersion[i] : 0);
      }
      if (compare < 0) throw const FormatException('版本低于已安装的插件');
      installed[index] = IduanJuPlugin(plugin.manifest, plugin.script, enabled: old.enabled);
    }
    await _save(_pluginsKey, installed.map((item) => item.toJson()).toList());
  });

  Future<void> manage(String id, {bool? enabled}) => _write(() async {
    final installed = await _installed();
    await _save(_pluginsKey, [
      for (final item in installed)
        if (item.id != id) item.toJson()
        else if (enabled != null) {...item.toJson(), 'enabled': enabled},
    ]);
    if (enabled == null) {
      await (await SharedPreferences.getInstance()).remove('iduanju_state_$id');
      await (await SharedPreferences.getInstance()).remove('iduanju_options_$id');
      _logs.remove(id);
    }
    _browse.clear();
  });

  Future<void> saveSubscription(IduanJuSubscription subscription) => _write(() async {
    final all = await subscriptions();
    await _save(_subscriptionsKey, [
      for (final item in all)
        if (item.url != subscription.url) item.toJson(),
      subscription.toJson(),
    ]);
  });

  Future<void> removeSubscription(Uri uri) => _write(() async {
    final all = await subscriptions();
    await _save(_subscriptionsKey, [for (final item in all) if (item.url != uri) item.toJson()]);
  });

  Future<Object> remote(Uri uri) async => parse(
    await HikerHttp.read(uri, maxBytes: 3 * 1024 * 1024), origin: uri,
  );

  Future<Object> parse(String input, {Uri? origin, String? name}) async {
    if (utf8.encode(input).length > 3 * 1024 * 1024) {
      throw const FormatException('插件或目录文件不能超过 3 MB');
    }
    final text = input.replaceFirst('\uFEFF', '').trim();
    if (text.startsWith('#EXTM3U')) return _m3u(text, origin, name);
    final map = idjObject(jsonDecode(text));
    if (map.containsKey('plugins') && origin != null) return IduanJuSubscription.parse(origin, map);
    final manifest = map['manifest'] is Map ? idjObject(map['manifest']) : map;
    final entry = idjText(manifest['entry']);
    if (!IduanJuPlugin._entry.hasMatch(entry)) throw const FormatException('插件入口文件无效');
    var script = idjObject(map['files'])[entry];
    if (script == null && origin != null && map['manifest'] == null) {
      script = await HikerHttp.read(origin.resolve(entry), maxBytes: 1024*1024,
        allowUri: (uri) => uri.origin == origin.origin);
    }
    return IduanJuPlugin.parse({...manifest, if (origin != null) '_dtvSource': origin.toString()}, script is String ? script : '');
  }

  IduanJuPlugin _m3u(String text, Uri? origin, String? name) {
    final rows = <IduanJuObject>[];
    final hosts = <String>{};
    String? title;
    String group = '';
    final headers = <String, String>{};
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.startsWith('#EXTINF:')) {
        final comma = line.lastIndexOf(',');
        title = comma < 0 ? null : line.substring(comma + 1).trim();
        group = RegExp(r'group-title="([^"]*)"').firstMatch(line)?.group(1) ?? '直播';
        headers.clear();
      } else if (title != null && line.startsWith('#EXTVLCOPT:')) {
        final value = line.substring(11);
        final index = value.indexOf('=');
        if (index > 0 && const {'http-user-agent', 'http-referrer', 'http-referer'}.contains(value.substring(0,index))) {
          headers[value.startsWith('http-user-agent') ? 'user-agent' : 'referer'] = value.substring(index+1);
        }
      } else if (title != null && title.isNotEmpty && line.isNotEmpty && !line.startsWith('#')) {
        final uri = HikerHttp.url(line, origin);
        if (uri != null && InternetAddress.tryParse(uri.host) == null && uri.host.contains('.') &&
            (hosts.length < 160 || hosts.contains(uri.host))) {
          hosts.add(uri.host);
          rows.add({'id':'${rows.length + 1}', 'title':title, 'group':group,
            'url':uri.toString(), 'headers':HikerHttp.headers(headers)});
        }
        title = null;
        if (rows.length >= 2000) break;
      }
    }
    if (rows.isEmpty) throw const FormatException('M3U 没有可用的公网频道');
    final id = crypto.sha256.convert(utf8.encode(origin?.toString() ?? text)).toString().substring(0, 20);
    return IduanJuPlugin.parse({
      'schema':1, 'id':'com.dtv.m3u.$id', 'name': (name ?? origin?.pathSegments.lastOrNull ?? 'M3U 频道').trim(),
      'version':'1.0.0', 'type':'live', 'entry':'main.js', 'adult':false,
      'capabilities':['home','category','search','detail','play'],
      'permissions':{'http':hosts.toList()},
    }, '''
const channels = ${jsonEncode(rows)};
function list(items,page) {
  return {items:items.slice((page-1)*50,page*50),hasMore:page*50<items.length};
}
export default {
  home(){return {categories:[...new Set(channels.map(x=>x.group))].map(x=>({id:x,name:x})), ...list(channels,1)};},
  category({id,page}){return list(channels.filter(x=>x.group===id),page);},
  search({keyword,page}){return list(channels.filter(x=>x.title.toLowerCase().includes(keyword.toLowerCase())),page);},
  detail({id}){const item=channels.find(x=>x.id===id); return {title:item.title,lines:[{name:item.group,episodes:[{id,name:item.title}]}]};},
  play({episodeId}){return {streams:[channels.find(x=>x.id===episodeId)]};}
};
''');
  }

  Future<IduanJuObject> call(IduanJuPlugin plugin, String action, [IduanJuObject args = const {}]) {
    final previous = _running[plugin.id] ?? Future.value();
    final next = previous.then((_) => _invoke(plugin, action, args));
    final tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _running[plugin.id] = tail;
    tail.then((_) { if (identical(_running[plugin.id], tail)) _running.remove(plugin.id); });
    return next;
  }

  Future<IduanJuObject> browse(IduanJuPlugin plugin, String action, IduanJuObject args, {
    bool refresh = false,
  }) async {
    final key = jsonEncode([plugin.id, plugin.version, action, args]);
    final cached = _browse[key];
    if (!refresh && cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.result;
    }
    final result = await call(plugin, action, args);
    if (const ['items', 'tracks', 'categories'].any((key) => idjRows(result[key]).isNotEmpty)) {
      _browse.remove(key);
      _browse[key] = (expires: DateTime.now().add(const Duration(minutes: 2)), result: result);
      if (_browse.length > 32) _browse.remove(_browse.keys.first);
    }
    return result;
  }

  Future<({Uri url, Map<String, String> headers})> openMedia(
    IduanJuPlugin plugin, Uri upstream, IduanJuObject stream, Map<String, String> headers,
  ) async {
    if (!plugin.allows(upstream, media: true)) throw const FormatException('插件未声明该媒体域名');
    final drm = idjObject(idjObject(stream['proxy'])['drm']);
    final key = idjText(drm['type'] == 'cenc-ctr' ? drm['key'] : stream['key']);
    if (key.isEmpty) return (url: upstream, headers: headers);
    if (idjText(stream['format']).toLowerCase() != 'mp4' &&
        !upstream.path.toLowerCase().endsWith('.mp4')) {
      throw const FormatException('当前线路的加密媒体格式暂不支持');
    }
    final local = await HikerMediaProxy.openMp4(upstream, key, headers,
      allowUri: (uri) => plugin.allows(uri, media: true),
    ).timeout(const Duration(seconds: 7),
      onTimeout: () => throw const FormatException('短剧播放索引读取超时'));
    return (url: local, headers: const <String, String>{});
  }

  Future<IduanJuObject> _invoke(IduanJuPlugin plugin, String action, IduanJuObject args) async {
    plugin = await configured(plugin);
    final prefs = await SharedPreferences.getInstance();
    final stateKey = 'iduanju_state_${plugin.id}';
    final bootstrap = await rootBundle.loadString('assets/iduanju_runtime.js');
    final random = Random.secure();
    final responses = <String, IduanJuObject>{};
    final spec = {
      'state': jsonDecode(prefs.getString(stateKey) ?? '{}'),
      'storage': plugin.permissions['storage'] == true,
      'settings': {for (final item in idjRows(plugin.manifest['settings']))
        idjText(item['key']):item['default'], ...idjObject((await options(plugin.id))['settings'])},
      'now': DateTime.now().millisecondsSinceEpoch,
      'seed': random.nextInt(1 << 30),
      'entropy': List.generate(2048, (_) => random.nextInt(256).toRadixString(16).padLeft(2,'0')).join(),
      'responses': responses,
      'action': action,
      'args': args,
    };
    final limit = Stopwatch()..start();
    final timeout = Duration(seconds: action == 'danmaku' ? 6 : 38);
    var size = 0;
    for (var round = 0; round < 96 && limit.elapsed < timeout; round++) {
      final source = '$bootstrap\niduanjuRun(${jsonEncode(spec)}, '
          '(host) => {"use strict";\n${plugin.executable}\n});';
      if (source.length > 16 * 1024 * 1024 && utf8.encode(source).length > 64 * 1024 * 1024) {
        throw const FormatException('插件累计响应数据过大');
      }
      final output = await _evaluate(source).timeout(
            timeout - limit.elapsed,
            onTimeout: () => throw const FormatException('插件执行超时，请重试'),
          );
      final result = idjObject(jsonDecode(output));
      final requests = idjRows(result['pending']);
      if (requests.isEmpty) {
        if (result['error'] case final String error) throw FormatException(error);
        if (spec['storage'] == true && result['state'] is Map) {
          final state = jsonEncode(result['state']);
          if (utf8.encode(state).length <= 1024*1024) await prefs.setString(stateKey, state);
        }
        return idjObject(result['value']);
      }
      final unseen = requests.where((r) => r['key'] is String && !responses.containsKey(r['key'])).take(8).toList();
      if (unseen.isEmpty || unseen.length + responses.length > 160) break;
      final remaining = timeout - limit.elapsed;
      if (remaining <= Duration.zero) break;
      final answers = await Future.wait(unseen.map((r) async {
        final answer = await _answer(plugin, r, remaining);
        if (r['kind'] == 'http') answer['elapsedMs'] = limit.elapsedMilliseconds;
        return answer;
      }));
      for (final (i, request) in unseen.indexed) {
        final key = request['key'] as String;
        size += utf8.encode(key).length + utf8.encode(jsonEncode(answers[i])).length;
        if (size > 48 * 1024 * 1024) throw const FormatException('插件响应数据过大');
        responses[key] = answers[i];
      }
    }
    throw const FormatException('插件访问超时或超过请求次数');
  }

  Future<IduanJuObject> _answer(IduanJuPlugin plugin, IduanJuObject request, Duration remaining) async {
    try {
      final value = await _operation(plugin, idjText(request['kind']), request['data'], remaining);
      return {'value':value};
    } on TimeoutException {
      final uri = HikerHttp.url(idjObject(request['data'])['url']);
      return {'error': '插件网络请求超时${uri == null ? '' : '（${uri.host}）'}，请检查系统代理或站点连接'};
    } on TlsException {
      return {'error': '插件 HTTPS 连接失败，请检查代理或站点证书'};
    } on SocketException {
      return {'error': '插件连接失败，请检查系统代理是否开启及站点是否可访问'};
    } catch (error) {
      return {'error':error is FormatException ? error.message :
          error is HttpException ? error.message : '插件请求失败，请检查网络'};
    }
  }

  Future<Object?> _operation(IduanJuPlugin plugin, String kind, Object? data, Duration remaining) async {
    if (kind == 'allowed' || kind == 'http') {
      final options = idjObject(data);
      final uri = HikerHttp.url(kind == 'allowed' ? data : options['url']);
      if (kind == 'allowed') {
        final allowed = uri != null && plugin.allows(uri);
        if (!allowed && uri != null) _log(plugin.id, '未授权 ${uri.host}');
        return allowed;
      }
      if (uri == null || !plugin.allows(uri)) {
        if (uri != null) _log(plugin.id, '未授权 ${uri.host}');
        throw FormatException('插件未声明该网络域名${uri == null ? '' : '：${uri.host}'}，请到插件编辑中添加授权');
      }
      final method = idjText(options['method'] ?? 'GET').toUpperCase();
      if (!const {'GET', 'HEAD', 'POST'}.contains(method)) {
        throw const FormatException('插件请求方法不受支持');
      }
      final headers = HikerHttp.headers(options['headers']);
      final raw = options['body'];
      final bodyType = options['bodyType'];
      if (raw is String && raw.length > 176 * 1024) {
        throw const FormatException('插件请求体过大');
      }
      final body = switch ((raw, bodyType)) {
        (null, _) => null,
        (final String text, 'base64') => base64Decode(text),
        (final String text, _) => utf8.encode(text),
        (_, _) => utf8.encode(jsonEncode(raw)),
      };
      if (body != null && body.length > 128 * 1024) {
        throw const FormatException('插件请求体过大');
      }
      if (bodyType == 'json' || raw != null && raw is! String) {
        headers.putIfAbsent('content-type', () => 'application/json');
      }
      final requested = (double.tryParse(idjText(options['timeout'])) ?? 20000)
          .clamp(750, 30000).round();
      final duration = Duration(milliseconds: min(requested, remaining.inMilliseconds));
      final responseType = idjText(options['responseType']).toLowerCase();
      _log(plugin.id, '$method ${uri.host}');
      try {
        final request = _request;
        final IduanJuObject result;
        if (request != null) {
          result = await request(uri, allowUri: plugin.allows, method: method, headers: headers,
            body: body, responseType: responseType, timeout: duration, followRedirects: options['redirect'] != 'manual');
        } else {
          final data = await this.options(plugin.id);
          final session = IduanJuSession(data['cookies'] is List ? data['cookies'] : []);
          final agent = idjText(data['userAgent']);
          if (agent.isNotEmpty) headers['user-agent'] = agent;
          try {
            result = await (Platform.isWindows ? IduanJuWindowsHttp.request : HikerHttp.request)(uri,
              allowUri: plugin.allows, method: method, headers: headers, body: body,
              responseType: responseType, timeout: duration, followRedirects: options['redirect'] != 'manual',
              cookieHeader: session.header, onCookies: session.receive);
          } finally {
            // Merge into current preferences, preserving edits made while a request was in flight.
            await _saveCookies(plugin.id, data['cookies'] as List? ?? [], session.cookies);
          }
        }
        _log(plugin.id, '${result['status']} ${uri.host}');
        return result;
      } catch (error) {
        _log(plugin.id, '${error.runtimeType} ${uri.host}');
        rethrow;
      }
    }
    if (kind == 'digest' && data is List && data.length == 3) {
      final opt = idjObject(data[2]);
      return _encode(_hash(idjText(data[0])).convert(_decode(idjText(data[1]), opt['in'] ?? opt['input'] ?? opt['from'])).bytes,
          opt['out'] ?? opt['output'] ?? opt['to'] ?? 'hex');
    }
    if (kind == 'hmac' && data is List && data.length == 4) {
      final opt = idjObject(data[3]);
      final hash = crypto.Hmac(_hash(idjText(data[0])), _decode(idjText(data[1]), opt['keyEncoding']));
      return _encode(hash.convert(_decode(idjText(data[2]), opt['input'])).bytes,opt['output'] ?? 'hex');
    }
    if (kind == 'aes') {
      final opt = idjObject(data);
      final mode = idjText(opt['mode']).toUpperCase();
      final input = _decode(idjText(opt['data']), opt['in'] ?? opt['input'] ?? opt['dataEncoding']);
      final key = _decode(idjText(opt['key']), opt['keyEncoding']);
      final iv = _decode(idjText(opt['iv']), opt['ivEncoding']);
      final encrypt = opt['op'] == 'encrypt' || opt['operation'] == 'encrypt';
      final output = opt['out'] ?? opt['output'] ?? 'base64';
      if (opt['padding'] == 'none') {
        final cipher = switch (mode) {
          'ECB' => pc.AESEngine()..init(encrypt, pc.KeyParameter(Uint8List.fromList(key))),
          'CBC' || '' => pc.CBCBlockCipher(pc.AESEngine())..init(encrypt,
            pc.ParametersWithIV(pc.KeyParameter(Uint8List.fromList(key)), Uint8List.fromList(iv))),
          _ => throw const FormatException('插件 AES 模式不受支持'),
        };
        if (input.length % cipher.blockSize != 0) throw const FormatException('插件 AES 数据长度无效');
        final bytes = Uint8List.fromList(input);
        final result = Uint8List(bytes.length);
        for (var i=0; i<bytes.length; i+=cipher.blockSize) { cipher.processBlock(bytes,i,result,i); }
        return _encode(result, output);
      }
      final result = HikerCodec.run({'args':['aes',
        base64Encode(input),
        'AES/${mode.isEmpty ? 'CBC' : mode}/PKCS5Padding',
        base64Encode(key), base64Encode(iv), encrypt,
      ]});
      if (result == 'error') throw const FormatException('插件 AES 参数不受支持');
      return _encode(base64Decode(result), output);
    }
    if (kind == 'url' && data is List && data.length == 2) {
      return Uri.parse(idjText(data[0])).resolve(idjText(data[1])).toString();
    }
    if (kind == 'html' && data is List && data.length == 3) {
      final document = html.parseFragment(idjText(data[0]));
      return switch (data[2]) {
        'select' => document.querySelectorAll(idjText(data[1])).take(60).map((item) => item.outerHtml).toList(),
        'text' => document.text,
        'inner' => document.children.length == 1 ? document.children.first.innerHtml : document.outerHtml,
        final String attr => document.children.firstOrNull?.attributes[attr],
        _ => null,
      };
    }
    throw const FormatException('插件调用了未支持的宿主接口');
  }

  crypto.Hash _hash(String alg) => switch (alg.toLowerCase().replaceAll('-', '')) {
    'md5'=>crypto.md5, 'sha1'=>crypto.sha1, 'sha256'=>crypto.sha256, 'sha512'=>crypto.sha512,
    _=>throw const FormatException('插件摘要算法不受支持'),
  };

  List<int> _decode(String value, Object? encoding) => switch (encoding) {
    'base64' => base64Decode(value),
    'hex' => [for (var i=0; i+1<value.length; i+=2) int.parse(value.substring(i,i+2),radix:16)],
    _ => utf8.encode(value),
  };

  String _encode(List<int> value, Object? encoding) => switch (encoding) {
    'base64' => base64Encode(value),
    'utf8' => utf8.decode(value,allowMalformed:true),
    _ => value.map((x)=>x.toRadixString(16).padLeft(2,'0')).join(),
  };
}
