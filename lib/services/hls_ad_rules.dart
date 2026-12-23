import 'dart:convert';

/// Source-specific HLS rules from the TVBox/OK configuration format.
class HlsAdRules {
  const HlsAdRules.empty() : rules = const [], ads = const [];

  HlsAdRules._(this.rules, this.ads);

  final List<HlsAdRule> rules;
  final List<String> ads;

  // These two discontinuity groups recur byte-for-byte across Feifan titles.
  static final builtIn = HlsAdRules._([
    HlsAdRule._(
      '非凡资源',
      const [
        'feifei-kan.com',
        'feifei-play.com',
        'ffzy-bofang.com',
        'ffzy-online5.com',
        'ffzy-online6.com',
        'ffzy-play5.com',
        'ffzy-plays.com',
        'ffzy5.tv',
      ],
      const [],
      [
        _hlsDurationPattern([
          '4.866667',
          '3.333333',
          '5.600000',
          '2.866667',
          '2.966667',
        ]),
        _hlsDurationPattern(['6.033333', '3.333333', '5.766667', '2.233333']),
      ],
    ),
    // ikun collection: inserted ads live under an ad path token on
    // ikun CDN hosts (host fragment match covers its rotating domains).
    HlsAdRule._(
      'ikun资源',
      const ['ikun'],
      const [],
      const [r'/(?:ads?|advert\w*|guanggao|ggad|adserver)/'],
    ),
    HlsAdRule._(
      '鲨鱼资源',
      const ['v2024.sysybf.com'],
      const [],
      const [r'/20261009/RCP0FQBQ/9622kb/hls/[^/?#]+\.ts(?:[?#]|$)'],
    ),
  ], const []);

  static String _hlsDurationPattern(List<String> durations) {
    final segments = durations.map((duration) {
      final seconds = RegExp.escape(duration);
      return '#EXTINF:$seconds,'
          r'[^\n]*\n[^#\n][^\n]*\n';
    }).join();
    return r'#EXT-X-DISCONTINUITY\n'
        '$segments'
        r'(?=#EXT-X-(?:DISCONTINUITY|ENDLIST)(?:\n|$))';
  }

  factory HlsAdRules.parse(String text) {
    if (text.trim().isEmpty) return const HlsAdRules.empty();
    final decoded = jsonDecode(text.trim().replaceFirst('\uFEFF', ''));
    if (decoded is! Map<String, dynamic> ||
        (!decoded.containsKey('rules') && !decoded.containsKey('ads'))) {
      throw const FormatException('配置必须包含 rules 或 ads 数组');
    }

    final rawRules = decoded['rules'] ?? const [];
    if (rawRules is! List) throw const FormatException('rules 必须是数组');
    final grouped = <String, HlsAdRule>{};
    for (final item in rawRules) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('rules 中的每项必须是对象');
      }
      final hosts = _strings(item['hosts'], 'hosts')..sort();
      final excludes = _strings(item['exclude'], 'exclude')..sort();
      final patterns = _strings(item['regex'], 'regex');
      if (hosts.isEmpty || patterns.isEmpty) continue;
      final key = jsonEncode([hosts, excludes]);
      final previous = grouped[key];
      grouped[key] = HlsAdRule._(
        previous?.name ?? item['name']?.toString(),
        hosts,
        excludes,
        {...?previous?.patterns, ...patterns}.toList(),
      );
    }

    return HlsAdRules._(
      List.unmodifiable(grouped.values),
      List.unmodifiable(_strings(decoded['ads'], 'ads')),
    );
  }

  String toJsonText() => const JsonEncoder.withIndent('  ').convert({
    'rules': [for (final rule in rules) rule.toJson()],
    'ads': ads,
  });

  static List<String> _strings(Object? value, String field) {
    if (value == null) return [];
    if (value is! List) throw FormatException('$field 必须是数组');
    final result = <String>{};
    for (final entry in value) {
      if (entry is! String && !(field == 'regex' && entry is num)) {
        throw FormatException('$field 中有无效的规则');
      }
      var text = entry.toString().trim();
      if ((field == 'hosts' || field == 'ads') && _literalHost.hasMatch(text)) {
        text = text.toLowerCase();
      }
      if (text.isNotEmpty) result.add(text);
    }
    return result.toList();
  }
}

class HlsAdRule {
  HlsAdRule._(this.name, this.hosts, this.excludes, this.patterns);

  final String? name;
  final List<String> hosts;
  final List<String> excludes;
  final List<String> patterns;

  bool appliesTo(Uri uri) {
    final innerUrl = Uri.tryParse(uri.queryParameters['url'] ?? '');
    return hosts.any(
      (host) =>
          host == '*' ||
          matchesSourceHost(uri.host, host, allowFragment: true) ||
          (innerUrl != null &&
              matchesSourceHost(innerUrl.host, host, allowFragment: true)),
    );
  }

  Map<String, Object> toJson() => {
    if (name != null) 'name': name!,
    'hosts': hosts,
    'regex': patterns,
    if (excludes.isNotEmpty) 'exclude': excludes,
  };
}

final _literalHost = RegExp(r'^[a-zA-Z0-9.-]+$');
final _javaRegexFlags = RegExp(r'^\(\?([ims]+)\)');
final _javaRegexLiteral = RegExp(r'\\Q([\s\S]*?)\\E');

bool matchesSourceHost(
  String host,
  String pattern, {
  bool allowFragment = false,
}) {
  if (host.isEmpty) return false;
  if (_literalHost.hasMatch(pattern)) {
    final domain = pattern.toLowerCase();
    if (allowFragment && !domain.contains('.')) return host.contains(domain);
    return host == domain || host.endsWith('.$domain');
  }
  return tryAdRegExp(
        pattern,
        caseSensitive: false,
        wholeString: true,
      )?.hasMatch(host) ??
      false;
}

RegExp? tryAdRegExp(
  String pattern, {
  bool caseSensitive = true,
  bool wholeString = false,
}) {
  final flags = _javaRegexFlags.firstMatch(pattern);
  final options = flags?.group(1) ?? '';
  final expression = pattern
      .substring(flags?.end ?? 0)
      .replaceAllMapped(
        _javaRegexLiteral,
        (match) => RegExp.escape(match.group(1)!),
      );
  try {
    return RegExp(
      wholeString ? '^(?:$expression)\$' : expression,
      caseSensitive: caseSensitive && !options.contains('i'),
      multiLine: !wholeString && options.contains('m'),
      dotAll: options.contains('s'),
    );
  } on FormatException {
    return null;
  }
}
