import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:shared_preferences/shared_preferences.dart';

import 'hiker_http.dart';

class WebSource {
  const WebSource(this.id, this.title, this.content);

  final String id;
  final String title;
  final String content;
}

class WebSourceService {
  static const maxBytes = 2 * 1024 * 1024;
  static const _prefix = 'dtv_web_source_';
  static const _index = 'dtv_web_sources';

  Future<List<WebSource>> sources() async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final entry in prefs.getStringList(_index) ?? const <String>[])
        if (prefs.getString('$_prefix$entry') case final String content)
          _parse(entry, content),
    ];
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
    return source;
  }

  Future<void> remove(WebSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getStringList(_index) ?? [];
    if (!await prefs.setStringList(_index, index.where((id) => id != source.id).toList())) {
      throw StateError('无法删除网页源');
    }
    await prefs.remove('$_prefix${source.id}');
    await prefs.remove(_storageKey(source));
  }

  static WebSource _parse(String id, String content) {
    final title = html.parse(content).querySelector('title')?.text.trim() ?? '';
    return WebSource(id, title.isEmpty ? '网页源' : String.fromCharCodes(title.runes.take(80)), content);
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

  static String prepare(String content, String sdk, String token, Map<String, String> storage) {
    String literal(Object value) => jsonEncode(value).replaceAll('<', r'\u003c');
    final script = '<script>${sdk.replaceFirst('__DTV_TOKEN__', literal(token)).replaceFirst('__DTV_STORAGE__', literal(storage))}</script>';
    final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(content);
    if (head != null) return content.replaceRange(head.end, head.end, script);
    final doctype = RegExp(r'^\s*<!doctype\s+html[^>]*>', caseSensitive: false).firstMatch(content);
    final start = doctype?.end ?? 0;
    return content.replaceRange(start, start, script);
  }

  static Future<Map<String, Object>> request(Object? address, Object? options) async {
    final url = HikerHttp.url(address);
    if (url == null) throw const FormatException('网页请求需要公网 HTTP(S) 地址');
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
          ? base64Encode(await HikerHttp.readBytes(url, method: method, headers: headers, body: body, timeout: timeout))
          : await HikerHttp.read(url, method: method, headers: headers, body: body, timeout: timeout);
      return {'ok': true, 'status': 200, 'body': payload};
    } on HttpException catch (error) {
      return {'ok': false, 'status': int.tryParse(error.message.replaceFirst('HTTP ', '')) ?? 0, 'body': ''};
    }
  }
}
