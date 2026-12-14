import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

/// HTML selectors used by legacy Hiker rules, evaluated outside the JS worker.
class HikerDom {
  static final _index = RegExp(r':eq\((-?\d+)\)');
  static final _literalSelector = RegExp(r'''\b(pdfa|pdfh|pd)\([^,\n]+,\s*(['"])([^'"]+)\2''');

  /// Resolve literal attribute selectors for returned fragments in one host
  /// pass, rather than restarting the JS worker once per field of every item.
  static Map<String, String> prefetch(Map request, String output, Map<String, dynamic> rule) {
    final args = request['args'] as List;
    if (args[0] != 'array') return {};
    final fragments = jsonDecode(output) as List;
    final code = [rule['find_rule'], rule['searchFind'], rule['detail_find_rule'],
      for (final page in (rule['pages'] as List? ?? const []).whereType<Map>()) page['rule'],
    ].whereType<String>().join('\n');
    final selectors = <(String, String)>{
      for (final match in _literalSelector.allMatches(code))
        if (match.group(1) != 'pdfa') (match.group(1) == 'pd' ? 'url' : 'value', match.group(3)!),
    }.take(24).toList();
    final cache = <String, String>{};
    var chars = 0;
    for (final fragment in fragments.whereType<String>()) {
      for (final (mode, selector) in selectors) {
        final query = [mode, fragment, selector, args[3]];
        final key = jsonEncode(['dom', ...query]);
        final String value;
        try {
          value = run({'args':query});
        } catch (_) {
          // An unused selector must not break the page during prefetch.
          continue;
        }
        chars += key.length + value.length;
        if (cache.length >= 512 || chars > 1024 * 1024) return cache;
        cache[key] = value;
      }
    }
    return cache;
  }

  static String run(Map request) {
    final args = request['args'];
    if (args is! List || args.length != 4 || args.any((arg) => arg is! String)) {
      throw const FormatException('HTML 选择器参数无效');
    }
    final mode = args[0] as String;
    final source = args[1] as String;
    final selector = args[2] as String;
    final base = Uri.tryParse(args[3] as String);
    if (!const {'array', 'value', 'url'}.contains(mode) ||
        source.length > 512 * 1024 || selector.length > 1024) {
      throw const FormatException('HTML 选择器参数过大或不支持');
    }
    final parts = selector.split('&&').map((part) => part.trim()).toList();
    final property = mode == 'array' ? '' : parts.removeLast();
    final document = html.parse(source);
    var roots = <Element>[document.documentElement!];
    var first = true;
    for (final part in parts.where((part) => part.isNotEmpty)) {
      final index = _index.firstMatch(part);
      final css = part.replaceAll(_index, '').replaceAll('||', ',');
      final next = <Element>[];
      for (final root in roots) {
        final matches = first ? document.querySelectorAll(css) : root.querySelectorAll(css);
        if (index == null) {
          next.addAll(matches);
        } else {
          var position = int.parse(index.group(1)!);
          if (position < 0) position += matches.length;
          if (position >= 0 && position < matches.length) next.add(matches[position]);
        }
      }
      roots = next.toSet().toList();
      first = false;
    }
    if (mode == 'array') return jsonEncode(roots.take(500).map((element) => element.outerHtml).toList());
    final element = roots.firstOrNull;
    var value = element == null ? '' : switch (property.toLowerCase()) {
      'text' => element.text.trim(),
      'html' => element.innerHtml,
      'outerhtml' => element.outerHtml,
      _ => element.attributes[property] ?? '',
    };
    if (mode == 'url' && value.isNotEmpty && base != null &&
        const {'http', 'https'}.contains(base.scheme)) {
      value = base.resolve(value).toString();
    }
    return jsonEncode(value);
  }
}
