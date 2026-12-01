import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/site.dart';
import 'hiker_http.dart';
import 'hiker_rule_import.dart';
import 'hiker_runtime.dart';

final Provider<HikerService> hikerServiceProvider = Provider(
  (ref) => HikerService(onChanged: () => ref.invalidate(hikerSourcesProvider)),
);
final FutureProvider<List<HikerSource>> hikerSourcesProvider = FutureProvider(
  (ref) => ref.watch(hikerServiceProvider).sources(),
);

class HikerSource {
  const HikerSource(this.id, this.rule, {this.enabled = true});

  final String id;
  final Map<String, dynamic> rule;
  final bool enabled;

  String get name => rule['title'] as String;

  Map<String, dynamic> toJson() => {'id': id, 'rule': rule, 'enabled': enabled};
}

typedef HikerPlayback = ({Uri url, Map<String, String> headers});
typedef HikerPageData = ({
  List<VideoDetail> videos,
  List<HikerLink> controls,
  String? message,
});

class HikerLink {
  const HikerLink(this.title, this.url);
  final String title;
  final String url;
}

class HikerService {
  HikerService({
    HikerRuntime? runtime,
    HikerRead read = HikerHttp.read,
    this.onChanged,
  }) : _runtime = runtime ?? HikerRuntime(read: read),
       _read = read;

  static const _prefsKey = 'hiker_mini_programs_v1';
  static bool get supported =>
      Platform.isWindows || Platform.isAndroid || Platform.isIOS;

  final HikerRuntime _runtime;
  final HikerRead _read;
  final void Function()? onChanged;
  final _states = <String, Map<String, dynamic>>{};
  final _executions = <String, Future<void>>{};
  Future<void> _writes = Future.value();

  Future<List<HikerSource>> sources() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefsKey);
    if (stored == null) return [];
    return [
      for (final entry in jsonDecode(stored) as List)
        HikerSource(
          entry['id'] as String,
          entry['rule'] as Map<String, dynamic>,
          enabled: entry['enabled'] as bool,
        ),
    ];
  }

  Future<T> _change<T>(Future<T> Function(List<HikerSource>) update) {
    final previous = _writes;
    final next = previous.then((_) async {
      final list = await sources();
      final result = await update(list);
      final saved = jsonEncode(list.map((source) => source.toJson()).toList());
      if (utf8.encode(saved).length > 16 * 1024 * 1024) {
        throw const FormatException('已达到小程序存储上限');
      }
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_prefsKey, saved)) throw StateError('无法保存小程序');
      onChanged?.call();
      return result;
    });
    _writes = next.then((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<int> importText(String input, {bool local = false}) async {
    if (input.trim().isEmpty) throw const FormatException('请填写海阔口令或规则地址');
    final inline = local || HikerRuleImport.isInline(input);
    final content = inline
        ? input
        : await _read(HikerRuleImport.address(input));
    final rules = HikerRuleImport.parse(content);
    return _change((list) async {
      var imported = 0;
      final ids = list.map((source) => source.id).toSet();
      for (final rule in rules) {
        final id = sha256
            .convert(utf8.encode(jsonEncode(_ordered(rule))))
            .toString();
        if (!ids.add(id)) continue;
        if (list.length >= 100) throw const FormatException('最多保存 100 个小程序');
        list.add(HikerSource(id, rule));
        imported++;
      }
      return imported;
    });
  }

  static Object? _ordered(Object? value) => switch (value) {
    Map<String, dynamic>() => {
      for (final key in value.keys.toList()..sort()) key: _ordered(value[key]),
    },
    List() => value.map(_ordered).toList(),
    _ => value,
  };

  Future<void> setEnabled(HikerSource source, bool enabled) =>
      _change((list) async {
        final index = list.indexWhere((item) => item.id == source.id);
        if (index >= 0) {
          list[index] = HikerSource(source.id, source.rule, enabled: enabled);
        }
      });

  Future<void> remove(HikerSource source) async {
    await _change(
      (list) async => list.removeWhere((item) => item.id == source.id),
    );
    _states.remove(source.id);
  }

  Future<Map<String, dynamic>> _evaluate(
    HikerSource source,
    String code,
    String url,
    String action, {
    String keyword = '',
    int page = 1,
  }) {
    final previous = _executions[source.id] ?? Future.value();
    final next = previous.then((_) async {
      final result = await _runtime.run(
        rule: source.rule,
        code: code,
        url: url,
        action: action,
        state: _states[source.id] ?? const {},
        page: page,
        keyword: keyword,
      );
      if (result['state'] case final Map<String, dynamic> state) {
        if (jsonEncode(state).length <= 2 * 1024 * 1024) {
          _states[source.id] = state;
        }
      }
      return result;
    });
    final finished = next.then((_) {}, onError: (Object _, StackTrace _) {});
    _executions[source.id] = finished;
    finished.then((_) {
      if (identical(_executions[source.id], finished)) {
        _executions.remove(source.id);
      }
    });
    return next;
  }

  static String _field(HikerSource source, String key) =>
      (source.rule[key] as String?) ?? '';
  static String _substitute(String value, int page, String keyword) => value
      .replaceAll('fypage', '$page')
      .replaceAll('**', Uri.encodeComponent(keyword));
  static final _rule = RegExp(r'@rule=(?:js:)?');
  static final _lazy = RegExp(r'@lazyRule=(?:\.?js:)?');
  static final _flags = RegExp(
    r'#(?:no[A-Za-z]+|immersiveTheme|autoCache|isVideo=true|\.m3u8|\.mp4)#',
    caseSensitive: false,
  );
  static final _media = RegExp(
    r'\.(m3u8|mp4|m4v|flv|webm|mkv|mpd|mov|ts)(?:$|[?#])',
    caseSensitive: false,
  );

  static ({String url, String? code}) _split(String value, RegExp marker) {
    final match = marker.firstMatch(value);
    return (
      url: (match == null ? value : value.substring(0, match.start)).replaceAll(
        _flags,
        '',
      ),
      code: match == null ? null : value.substring(match.end),
    );
  }

  Future<HikerPageData> browse(
    HikerSource source, {
    int page = 1,
    String? target,
  }) async {
    final link = target == null ? null : _split(target, _rule);
    final code = link?.code ?? _field(source, 'find_rule');
    final url = _substitute(link?.url ?? _field(source, 'url'), page, '');
    final result = await _evaluate(source, code, url, 'home', page: page);
    return _list(source, _items(result), url);
  }

  Future<HikerPageData> searchPage(
    HikerSource source,
    String keyword, {
    int page = 1,
  }) async {
    final url = _substitute(_field(source, 'search_url'), page, keyword);
    final result = await _evaluate(
      source,
      _field(source, 'searchFind'),
      url,
      'search',
      keyword: keyword,
      page: page,
    );
    return _list(source, _items(result), url);
  }

  Future<List<VideoDetail>> search(HikerSource source, String keyword) async =>
      (await searchPage(source, keyword)).videos;

  static List<Map<String, dynamic>> _items(Map<String, dynamic> result) =>
      (result['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ??
      [];

  static String _text(Object? raw) => raw is String
      ? (raw.contains('<') || raw.contains('&')
                ? html.parseFragment(raw).text ?? ''
                : raw)
            .replaceAll('‘‘’’', '')
            .trim()
      : '';

  static String _poster(Map<String, dynamic> item, Uri? base) {
    final raw = _text(item['pic_url'] ?? item['img'] ?? item['pic']);
    if (raw.startsWith('data:image/')) return raw;
    final parts = raw.split('@Referer=');
    final poster = HikerHttp.url(parts.first, base);
    if (poster == null) return '';
    return parts.length == 2 ? '$poster@Referer=${parts.last}' : '$poster';
  }

  static HikerPageData _list(
    HikerSource source,
    List<Map<String, dynamic>> items,
    String url,
  ) {
    final base = HikerHttp.url(url) ?? HikerHttp.url(source.rule['url']);
    final videos = <VideoDetail>[];
    final controls = <HikerLink>[];
    final seen = <String>{};
    String? message;
    for (final item in items) {
      final title = _text(item['title']);
      if (title.isEmpty) continue;
      final address = item['url'] as String? ?? '';
      final kind = item['col_type'] as String? ?? '';
      final poster = _poster(item, base);
      if (kind == 'scroll_button' || kind == 'flex_button') {
        if (address.contains(_lazy) || address.contains(_rule)) {
          controls.add(HikerLink(title, address));
        }
        continue;
      }
      if (kind.startsWith('x5_') || kind == 'input') continue;
      final resolved = _resolve(address, base);
      if (resolved == null ||
          (!kind.startsWith('movie') &&
              poster.isEmpty &&
              !address.contains(_rule) &&
              !_isMedia(address))) {
        if (message == null &&
            (title.startsWith('⚠') || title.startsWith('未找到'))) {
          message = title;
        }
        continue;
      }
      if (!seen.add(resolved)) continue;
      videos.add(
        VideoDetail(
          id: resolved,
          title: title,
          poster: poster,
          playGroups: const [],
          source: source.id,
          sourceName: source.name,
          desc: _text(item['desc']),
          isHiker: true,
        ),
      );
    }
    return (
      videos: videos,
      controls: controls.take(32).toList(),
      message: message,
    );
  }

  static String? _resolve(String value, Uri? base) {
    if (value.isEmpty) return null;
    if (value.startsWith('hiker://')) {
      return value.contains(_rule) || value.contains(_lazy) ? value : null;
    }
    final marker = RegExp(r'@(?:rule|lazyRule)=').firstMatch(value);
    final head = marker == null ? value : value.substring(0, marker.start);
    final url = HikerHttp.url(head.replaceAll(_flags, ''), base);
    return url == null
        ? null
        : marker == null
        ? url.toString()
        : '$url${value.substring(marker.start)}';
  }

  static bool _isMedia(String value) =>
      value.contains('#isVideo=true#') ||
      _media.hasMatch(value.replaceAll(_flags, ''));

  Future<String?> browseAction(HikerSource source, String target) async {
    final link = _split(target, _lazy);
    if (link.code == null) return target;
    final result = await _evaluate(source, link.code!, link.url, 'lazy');
    final next = result['result'];
    return next is String && next.contains(_rule) ? next : null;
  }

  Future<
    ({
      List<PlayGroup> lines,
      String description,
      Map<String, Map<String, String>> headers,
    })
  >
  detail(HikerSource source, VideoDetail item) async {
    final address = _split(item.id, _rule);
    final episodeHeaders = <String, Map<String, String>>{};
    if (address.code == null &&
        (_isMedia(item.id) || item.id.contains(_lazy))) {
      return (
        lines: [
          PlayGroup(name: '默认线路', urls: [item.id], titles: ['播放']),
        ],
        description: item.desc ?? '',
        headers: episodeHeaders,
      );
    }
    final result = await _evaluate(
      source,
      address.code ?? _field(source, 'detail_find_rule'),
      address.url,
      'detail',
    );
    final base =
        HikerHttp.url(address.url) ?? HikerHttp.url(source.rule['url']);
    final groups = <PlayGroup>[];
    var name = '默认线路';
    var description = item.desc ?? '';
    final episodes = <String, String>{};

    void finishLine() {
      if (episodes.isEmpty) return;
      groups.add(
        PlayGroup(
          name: name,
          urls: episodes.keys.toList(),
          titles: episodes.values.toList(),
        ),
      );
      episodes.clear();
    }

    for (final entry in _items(result)) {
      final title = _text(entry['title']);
      final url = entry['url'] as String? ?? '';
      final kind = entry['col_type'] as String? ?? '';
      if ((kind == 'long_text' || kind.contains('vertical_pic')) &&
          _text(entry['desc']).isNotEmpty) {
        description = _text(entry['desc']);
      } else if (kind == 'long_text' && title.isNotEmpty) {
        description = title;
      }
      if (kind == 'scroll_button' || kind == 'flex_button') continue;
      if (url.isEmpty &&
          title.isNotEmpty &&
          (title.startsWith('▶') || title.contains('线路'))) {
        finishLine();
        name = title.replaceFirst(RegExp(r'^[▶️\s]+'), '');
      }
      if (!_isMedia(url) &&
          !(url.contains(_lazy) &&
              (kind.startsWith('text_') || kind.startsWith('movie')))) {
        continue;
      }
      final target = _resolve(url, base);
      if (target == null || title.isEmpty) continue;
      episodes[target] = title;
      episodeHeaders[target] = HikerHttp.headers(entry['headers']);
    }
    finishLine();
    return (lines: groups, description: description, headers: episodeHeaders);
  }

  Future<HikerPlayback> playback(
    HikerSource source,
    String target, {
    Map<String, String> headers = const {},
  }) async {
    final link = _split(target, _lazy);
    Object? raw = link.url;
    if (link.code != null) {
      raw = (await _evaluate(source, link.code!, link.url, 'lazy'))['result'];
    }
    if (raw is String && raw.startsWith('{')) {
      try {
        raw = jsonDecode(raw);
      } on FormatException {
        /* show parse failure below */
      }
    }
    if (raw is Map) {
      if (raw['urls'] case final List urls when urls.isNotEmpty) {
        if (raw['headers'] case final List values when values.isNotEmpty) {
          headers = {...headers, ...HikerHttp.headers(values.first)};
        }
        raw = urls.first;
      } else {
        headers = {...headers, ...HikerHttp.headers(raw['headers'])};
        raw = raw['url'];
      }
    }
    if (raw is! String) throw const FormatException('小程序未返回可播放地址');
    if (raw.startsWith('toast://')) throw FormatException(raw.substring(8));
    final suffix = RegExp(r';\{([^}]*)\}').firstMatch(raw);
    if (suffix != null) {
      final values = <String, String>{};
      for (final pair in suffix.group(1)!.split('&&')) {
        final separator = pair.indexOf('@');
        if (separator > 0) {
          values[pair.substring(0, separator)] = pair.substring(separator + 1);
        }
      }
      headers = {...headers, ...HikerHttp.headers(values)};
      raw = raw.substring(0, suffix.start) + raw.substring(suffix.end);
    }
    final uri = HikerHttp.url(
      raw.replaceAll(_flags, ''),
      HikerHttp.url(link.url),
    );
    if (uri == null) throw const FormatException('小程序未返回可播放的 HTTP(S) 视频');
    return (url: uri, headers: headers);
  }
}
