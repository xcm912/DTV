import 'dart:convert';

import 'package:html/parser.dart' as html;

class HikerRuleImport {
  static const maxBytes = 8 * 1024 * 1024;
  static const _hosts = {
    '1': 'pastebin.com',
    '2': 'netcut.cn',
    '5': 'cmd.im',
    '6': 'pasteme.tyrantg.com',
    '7': 'note.ms',
    '9': 'txtpbbd.cn',
  };
  static final _cloud = RegExp(r'''(?:云)?(\d+)oooole(/[^\s\\￥¥<>"'，。；）】]+)''');
  static final _link = RegExp(r'https?://[^\s￥¥<>]+', caseSensitive: false);
  static final _export = RegExp(
    r'base64://(?:@[^@\r\n]*@)?([A-Za-z0-9+/_-]+={0,2})',
  );
  static const _fields = [
    'find_rule',
    'searchFind',
    'detail_find_rule',
    'preRule',
    'url',
    'search_url',
  ];

  static bool isInline(String input) {
    final text = input.replaceFirst('\uFEFF', '').trimLeft();
    return text.startsWith('{') ||
        text.startsWith('[') ||
        text.startsWith('"') ||
        _export.hasMatch(text);
  }

  static Uri address(String input) {
    final share = _cloud.firstMatch(input);
    String? address;
    if (share != null) {
      final host = _hosts[share.group(1)];
      if (host == null) throw const FormatException('此云口令服务暂不支持');
      address = 'https://$host${share.group(2)}';
    } else {
      address = _link.firstMatch(input)?.group(0);
    }
    final uri = Uri.tryParse(address ?? '');
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入完整云口令或 HTTP(S) 规则地址');
    }
    final path = uri.path;
    return switch (uri.host.toLowerCase()) {
      'pasteme.tyrantg.com' when path.startsWith('/xxxxxx/') => uri.replace(
        path: '/api/getContent/${path.substring(8)}',
      ),
      'pastebin.com' when !path.startsWith('/raw/') => uri.replace(
        path: '/raw$path',
      ),
      'netcut.cn' when path.startsWith('/p/') => uri.replace(
        path: '/api/note2/info/',
        queryParameters: {'note_id': path.substring(3)},
      ),
      'netcut.cn' when path.startsWith('/apidb/') => uri.replace(
        scheme: 'https',
        host: 'textdb.online',
        path: path.substring(6),
      ),
      'note.ms' when path.endsWith('/x/y') => uri.replace(
        path: path.substring(0, path.length - 4),
      ),
      'pasteme.cn' when !path.startsWith('/_api/backend/') => uri.replace(
        path: '/_api/backend$path',
      ),
      'paste.yuchen.tech' when !path.startsWith('/api/') => uri.replace(
        path: '/api$path',
      ),
      _ => uri,
    };
  }

  static List<Map<String, dynamic>> parse(String text) {
    final rules = <Map<String, dynamic>>[];
    _read(text, rules, 0);
    if (rules.isEmpty) throw const FormatException('没有找到海阔规则');
    return rules;
  }

  static void _read(
    Object? value,
    List<Map<String, dynamic>> rules,
    int depth,
  ) {
    if (depth > 8) throw const FormatException('海阔规则嵌套过深');
    if (value is String) {
      if (utf8.encode(value).length > maxBytes) {
        throw const FormatException('规则文件不能超过 8 MB');
      }
      final raw = value.replaceFirst('\uFEFF', '').trim();
      if (raw.startsWith('{') || raw.startsWith('[') || raw.startsWith('"')) {
        _read(jsonDecode(raw), rules, depth + 1);
        return;
      }
      if (raw.startsWith('<')) {
        final doc = html.parse(raw);
        for (final element in doc.querySelectorAll(
          'textarea, pre, .test_box, .txt_content',
        )) {
          if (!isInline(element.text)) continue;
          _read(element.text, rules, depth + 1);
          return;
        }
      }
      final payload = _export.firstMatch(raw)?.group(1);
      if (payload != null) {
        _read(utf8.decode(base64.decode(payload)), rules, depth + 1);
        return;
      }
    } else if (value is List) {
      for (final item in value) {
        _read(item, rules, depth + 1);
      }
      return;
    } else if (value is Map<String, dynamic>) {
      final title = value['title'];
      if (title is String && [..._fields, 'pages'].any(value.containsKey)) {
        if (title.trim().isEmpty || title.trim().length > 100) {
          throw const FormatException('小程序名称须为 1–100 个字符');
        }
        for (final field in _fields) {
          if (value[field] != null && value[field] is! String) {
            throw FormatException('海阔规则字段 $field 应为文本');
          }
        }
        var pages = value['pages'];
        if (pages is String) {
          pages = pages.trim().isEmpty ? null : jsonDecode(pages);
        }
        if (pages != null &&
            (pages is! List ||
                pages.length > 100 ||
                pages.any(
                  (page) =>
                      page is! Map ||
                      page['path'] is! String ||
                      page['rule'] is! String,
                ))) {
          throw const FormatException('小程序子页面格式错误');
        }
        if (rules.length >= 100) throw const FormatException('一次最多导入 100 条规则');
        rules.add(
          Map.unmodifiable({
            ...value,
            'title': title.trim(),
            'pages': pages ?? const [],
          }),
        );
        return;
      }
      for (final key in [
        'data',
        'rules',
        'rule',
        'content',
        'result',
        'note_content',
      ]) {
        final child = value[key];
        if (child is Map || child is List || child is String) {
          _read(child, rules, depth + 1);
          return;
        }
      }
    }
    throw const FormatException('规则内容不完整，请检查口令或导出的规则文件');
  }
}
