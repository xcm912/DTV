import 'dart:async';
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
import 'hiker_media_proxy.dart';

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
typedef HikerDetail = ({
  List<PlayGroup> lines,
  String description,
  Map<String, Map<String, String>> headers,
  List<HikerContent> content,
});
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

class HikerContent {
  const HikerContent({this.text = '', this.image = '', this.target});

  final String text;
  final String image;
  final String? target;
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
        : await _readShare(HikerRuleImport.address(input));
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

  Future<String> _readShare(Uri address) async {
    try {
      return await _read(address);
    } on HandshakeException {
      throw FormatException('无法建立到 ${address.host} 的 HTTPS 连接，请重试或导入规则文件');
    } on SocketException {
      throw FormatException('无法连接 ${address.host}，请重试或导入规则文件');
    } on TimeoutException {
      throw FormatException('${address.host} 响应超时，请重试或导入规则文件');
    }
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
    void Function(Uri, String)? onRead,
    Duration limit = const Duration(seconds: 22),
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
        onRead: onRead,
        limit: limit,
        requestLimit: _isOne(source) ? const Duration(seconds: 3) : const Duration(seconds: 12),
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
  static bool _isOne(HikerSource source) =>
      _field(source, 'find_rule').contains('require("onev").home()') &&
      _field(source, 'searchFind').contains('require("onev").search()');
  static String _substitute(String value, int page, String keyword) {
    final firstPage = RegExp(r'\[firstPage=([^\]]+)\]').firstMatch(value);
    if (firstPage != null) {
      value = page == 1 ? firstPage.group(1)! : value.replaceRange(firstPage.start, firstPage.end, '');
    }
    return value.replaceAll('fypage', '$page').replaceAll('**', Uri.encodeComponent(keyword));
  }
  static final _rule = RegExp(r'@rule=(?:js:)?');
  static final _lazy = RegExp(r'@lazyRule=(?:\.?js:)?');
  static final _moduleHome = RegExp(
    r'''^\s*(?:@?js:\s*)?\$\.require\(\s*(["'])([^"']+)\1\s*\)\.home\s*\(\s*\)\s*;?\s*$''',
  );
  static final _flags = RegExp(
    r'#(?:no[A-Za-z]+|immersiveTheme|autoCache|isVideo=true|isMusic=true|\.m3u8|\.mp4|\.mp3|\.m4a)#',
    caseSensitive: false,
  );
  static final _media = RegExp(
    r'\.(m3u8|mp4|m4v|flv|webm|mkv|mpd|mov|ts|mp3|m4a|aac|ogg|opus|wav|flac)(?:$|[?#])',
    caseSensitive: false,
  );
  static final _inlineHeaders = RegExp(r';\{([^}]*)\}');
  static final _mediaMarker = RegExp(r'#(?:isVideo=true|isMusic=true|\.m3u8|\.mp4|\.mp3|\.m4a)#', caseSensitive: false);
  static const _videoPrefix = 'video://';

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

  // This saved rule targets a site that replaced its old row-item markup.
  // Apply the adapter only to the identified legacy rule and its own host.
  static Uri? _legacyMenHost(HikerSource source) {
    if (source.name != '男人本色' || !_field(source, 'find_rule').contains('row-item-content')) return null;
    return HikerHttp.url(RegExp(r'https://nanrenbense\d+\.buzz/')
        .firstMatch(_field(source, 'preRule'))?.group(0));
  }

  static bool _isLegacyMenAddress(HikerSource source, Uri address) {
    final host = _legacyMenHost(source);
    return host != null && address.scheme == host.scheme &&
        address.port == host.port &&
        RegExp(r'^nanrenbense\d+\.buzz$').hasMatch(address.host);
  }

  static Uri? _legacyMenPlayPage(HikerSource source, String target) {
    final address = HikerHttp.url(target);
    if (address == null || !_isLegacyMenAddress(source, address) ||
        !address.path.startsWith('/video/info/')) return null;
    return address.replace(path: address.path.replaceFirst('/video/info/', '/video/play/'));
  }

  Future<HikerPageData?> _legacyMenCatalog(HikerSource source, Uri address) async {
    final content = await _read(address, headers: const {
      'user-agent':'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36',
    });
    final document = html.parse(content);
    if (document.querySelector('.card-grid, .cat-nav-all') == null) return null;
    final items = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final link in document.querySelectorAll('.cn-tags a, .cat-group-row a')) {
      final uri = HikerHttp.url(link.attributes['href'], address);
      final title = link.text.trim();
      if (uri == null || uri.origin != address.origin || title.isEmpty || !seen.add(uri.toString())) continue;
      items.add({'title':title, 'url':uri.toString(), 'col_type':'scroll_button'});
    }
    for (final card in document.querySelectorAll('article.card, .card-grid .card')) {
      final link = card.querySelector('a[href]');
      final uri = HikerHttp.url(link?.attributes['href'], address);
      final title = card.querySelector('.card-title')?.text.trim() ?? link?.attributes['title'] ?? '';
      if (uri == null || uri.origin != address.origin || title.isEmpty || !seen.add(uri.toString())) continue;
      final image = card.querySelector('img');
      final poster = HikerHttp.url(image?.attributes['data-original'] ?? image?.attributes['src'], address);
      items.add({'title':title, 'url':uri.toString(), 'col_type':'movie_3',
        'pic_url':poster?.toString() ?? '', 'desc':card.querySelector('.card-cat')?.text.trim() ?? ''});
    }
    return _list(source, items, address.toString(), null);
  }

  Future<HikerPageData> browse(
    HikerSource source, {
    int page = 1,
    String? target,
  }) async {
    final link = target == null ? null : _split(target, _rule);
    final template = link?.url ?? _field(source, 'url');
    final classes = source.rule['class_url'];
    final firstClass = classes is String ? classes.split('&').first.trim() : '';
    final url = _substitute(
      firstClass.isEmpty ? template : template.replaceAll('fyclass', firstClass),
      page,
      '',
    );
    final legacyPage = target != null && link?.code == null && HikerHttp.url(url) != null &&
        _field(source, 'detail_find_rule').trim().isNotEmpty;
    final code = link?.code ?? _pageCode(source, url) ??
        _field(source, legacyPage ? 'detail_find_rule' : 'find_rule');
    final menHost = _legacyMenHost(source);
    if (menHost != null) {
      final address = HikerHttp.url(url) ?? menHost;
      if (_isLegacyMenAddress(source, address)) {
        final modern = await _legacyMenCatalog(source, address);
        if (modern != null) return modern;
      }
    }
    final tryOneSearch = target == null && _isOne(source);
    HikerPageData? home;
    Object? failure;
    try {
      final result = await _evaluate(source, code, url, 'home', page: page,
        limit: tryOneSearch ? const Duration(seconds: 13) : const Duration(seconds: 22));
      home = _list(source, _items(result), url, result['networkMessage'] as String?);
      if (!tryOneSearch || home.videos.isNotEmpty) return home;
    } catch (error) {
      if (!tryOneSearch) rethrow;
      failure = error;
    }
    try {
      final backup = await searchPage(source, '生活', page: page);
      if (backup.videos.isNotEmpty) {
        return (videos: backup.videos, controls: home?.controls ?? backup.controls, message: '推荐接口暂不可用，展示「生活」搜索结果');
      }
      return home ?? backup;
    } catch (_) {
      if (home != null) return home;
      throw failure ?? const FormatException('ONE一个暂未返回内容');
    }
  }

  Future<HikerPageData> searchPage(
    HikerSource source,
    String keyword, {
    int page = 1,
  }) async {
    final url = _substitute(_field(source, 'search_url'), page, keyword);
    final menHost = _legacyMenHost(source);
    if (menHost != null) {
      final address = menHost.resolve('video/search/${Uri.encodeComponent(keyword)}.html');
      final modern = await _legacyMenCatalog(source, address);
      if (modern != null) return modern;
    }
    final pages = source.rule['pages'];
    final searchPath = url.split(RegExp(r'[?#]')).first;
    final bundled = pages is List ? pages.whereType<Map>() : const <Map>[];
    var search = _field(source, 'searchFind');
    if (search.trim().isEmpty) {
      for (final path in ['search', '搜索', if (searchPath.isNotEmpty) searchPath]) {
        final entry = bundled.where((item) => item['path'] == path && item['rule'] is String).firstOrNull;
        search = entry?['rule'] as String? ?? '';
        if (search.trim().isNotEmpty) break;
      }
    }
    if (search.trim().isEmpty && url.isNotEmpty && pages is List) {
      final module = _moduleHome.firstMatch(_field(source, 'find_rule'))?.group(2);
      final name = module?.replaceFirst('hiker://page/', '').split(RegExp(r'[?#]')).first;
      if (module != null && pages.whereType<Map>().any((item) => item['path'] == name)) {
        search = 'const engine = \$.require(${jsonEncode(module)}); '
            'if (typeof engine?.search === "function") engine.search();';
      }
    }
    final result = await _evaluate(
      source,
      search,
      url,
      'search',
      keyword: keyword,
      page: page,
    );
    return _list(source, _items(result), url, result['networkMessage'] as String?);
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
    String? networkMessage,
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
      if (kind == 'scroll_button' || kind == 'flex_button' ||
          kind.startsWith('icon_') ||
          kind == 'text_center_1' && address.contains(_lazy)) {
        if (address.contains(_lazy) || address.contains(_rule) ||
            address.startsWith('hiker://page/') || HikerHttp.url(address) != null) {
          controls.add(HikerLink(title, address));
        }
        continue;
      }
      if (kind.startsWith('x5_') || kind == 'input') continue;
      final resolved = _resolve(address, base);
      if (resolved == null ||
          (!kind.startsWith('movie') &&
              poster.isEmpty &&
              !address.startsWith('hiker://page/') &&
              !address.contains(_rule) &&
              !_isMedia(address))) {
        if (message == null &&
            (title.startsWith('⚠') || title.startsWith('未找到') ||
                (address == 'hiker://empty' && title.startsWith('暂无')))) {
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
      message: videos.isEmpty ? networkMessage ?? message : message,
    );
  }

  static String? _resolve(String value, Uri? base) {
    if (value.isEmpty) return null;
    if (value.startsWith('hiker://')) {
      return value.startsWith('hiker://page/') ||
              value.contains(_rule) || value.contains(_lazy)
          ? value
          : null;
    }
    final marker = RegExp(r'@(?:rule|lazyRule)=').firstMatch(value);
    final head = marker == null ? value : value.substring(0, marker.start);
    final sniff = head.startsWith(_videoPrefix);
    final urlWithHeaders = _splitHeaders(
      sniff ? head.substring(_videoPrefix.length) : head,
    );
    final url = HikerHttp.url(urlWithHeaders.url, base);
    return url == null
        ? null
        : '${sniff ? _videoPrefix : ''}$url${urlWithHeaders.suffix}'
          '${_mediaMarker.hasMatch(head) ? '#isVideo=true#' : ''}'
          '${marker == null ? '' : value.substring(marker.start)}';
  }

  static String? _pageCode(HikerSource source, String address) {
    if (!address.startsWith('hiker://page/')) return null;
    final name = address.substring('hiker://page/'.length).split(RegExp(r'[?#]')).first;
    final pages = source.rule['pages'];
    if (pages is List) {
      for (final page in pages.whereType<Map>()) {
        if (page['path'] != name) continue;
        if (page['rule'] case final String code) return code;
      }
    }
    throw const FormatException('规则未附带此子页面');
  }

  static final _numberedEpisode = RegExp(r'^第\s*(\d+)\s*集');
  static final _episodeLabel = RegExp(r'^(?:第\s*)?\d+(?:\s*集)?$');

  static Map<int, Uri?>? _publicShortDramaEpisodes(Uri uri, String text, String? id) {
    if (id == null || uri.origin != 'https://above.pirelto.cc' ||
        uri.path != '/api/toc/v1/dramas/$id') {
      return null;
    }
    try {
      final response = jsonDecode(text);
      if (response is! Map || response['id'] != id || response['episodes'] is! List) {
        return null;
      }
      final episodes = <int, Uri?>{};
      for (final episode in (response['episodes'] as List).whereType<Map>()) {
        final number = int.tryParse('${episode['indexNo']}');
        if (number == null || number <= 0) continue;
        final address = HikerHttp.url(episode['seoContentUrl']);
        if (episode['locked'] == true) {
          episodes[number] = null;
        } else if (episode['locked'] == false && address != null &&
            address.scheme == 'https' && _isMedia(address.toString())) {
          episodes[number] = address;
        }
      }
      return episodes;
    } on FormatException {
      return null;
    }
  }

  static bool _isMedia(String value) =>
      _mediaMarker.hasMatch(value) ||
      _media.hasMatch(_splitHeaders(value).url);

  static ({String url, String suffix}) _splitHeaders(String value) {
    final raw = value.replaceAll(_flags, '');
    final suffix = _inlineHeaders.firstMatch(raw);
    return suffix == null
        ? (url: raw, suffix: '')
        : (url: raw.replaceRange(suffix.start, suffix.end, ''), suffix: suffix.group(0)!);
  }

  Future<String?> browseAction(HikerSource source, String target) async {
    final link = _split(target, _lazy);
    if (link.code == null) return target;
    final result = await _evaluate(source, link.code!, link.url, 'lazy');
    final next = result['result'];
    return next is String &&
            (next.contains(_rule) || next.startsWith('hiker://page/'))
        ? next
        : null;
  }

  Future<HikerDetail> detail(HikerSource source, VideoDetail item) async {
    final address = _split(item.id, _rule);
    final menPlayPage = _legacyMenPlayPage(source, address.url);
    final dramaId = Uri.tryParse(address.url)?.queryParameters['id'];
    Map<int, Uri?>? shortDramaEpisodes;
    final episodeHeaders = <String, Map<String, String>>{};
    if (address.code == null &&
        (_isMedia(item.id) || item.id.contains(_lazy))) {
      return (
        lines: [
          PlayGroup(name: '默认线路', urls: [item.id], titles: ['播放']),
        ],
        description: item.desc ?? '',
        headers: episodeHeaders,
        content: const <HikerContent>[],
      );
    }
    final result = await _evaluate(
      source,
      address.code ?? (menPlayPage == null
          ? _pageCode(source, address.url) ?? _field(source, 'detail_find_rule')
          : 'eval(JSON.parse(request("hiker://page/lazy")).rule); '
              'setResult([{title:"播放",url:MY_URL+lazy,col_type:"text_1"}]);'),
      menPlayPage?.toString() ?? address.url,
      'detail',
      onRead: (uri, text) {
        shortDramaEpisodes ??= _publicShortDramaEpisodes(uri, text, dramaId);
      },
    );
    final base =
        HikerHttp.url(address.url) ?? HikerHttp.url(source.rule['url']);
    final groups = <PlayGroup>[];
    final content = <HikerContent>[];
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
      final number = int.tryParse(_numberedEpisode.firstMatch(title)?.group(1) ?? '');
      final published = shortDramaEpisodes?[number];
      if (published == null && shortDramaEpisodes?.containsKey(number) == true) {
        continue;
      }
      final target = published?.toString() ?? _resolve(url, base);
      if (kind.startsWith('pic_')) {
        final image = _poster(entry, base);
        if (image.isNotEmpty) content.add(HikerContent(image: image));
        continue;
      }
      if (target != null && (target.startsWith('hiker://page/') ||
          target.contains(_rule)) && !target.contains(_lazy) && title.isNotEmpty) {
        content.add(HikerContent(text: title, target: target));
        continue;
      }
      if (url.isEmpty &&
          title.isNotEmpty &&
          (title.startsWith('▶') || title.contains('线路'))) {
        finishLine();
        name = title.replaceFirst(RegExp(r'^[▶️\s]+'), '');
      }
      final directEpisode = kind.startsWith('text_') &&
          _episodeLabel.hasMatch(title) && HikerHttp.url(target) != null;
      if (!_isMedia(url) && !url.startsWith(_videoPrefix) && !directEpisode &&
          !(url.contains(_lazy) &&
              (kind.startsWith('text_') || kind.startsWith('movie')))) {
        if (kind.startsWith('rich_text') || kind == 'long_text') {
          final text = _text(entry['desc'] ?? entry['title']);
          if (text.isNotEmpty && text != description) {
            content.add(HikerContent(text: text));
          }
        }
        continue;
      }
      if (target == null || title.isEmpty) continue;
      episodes[target] = title;
      episodeHeaders[target] = HikerHttp.headers(entry['headers']);
    }
    finishLine();
    return (lines: groups, description: description, headers: episodeHeaders, content: content);
  }

  Future<HikerPlayback> playback(
    HikerSource source,
    String target, {
    Map<String, String> headers = const {},
    Uri? exclude,
  }) async {
    final link = _split(target, _lazy);
    Object? raw = target;
    if (link.code != null) {
      raw = (await _evaluate(source, link.code!, link.url, 'lazy'))['result'];
    }
    if (raw is String) {
      final path = _splitHeaders(raw).url;
      final file = _states[source.id]?['mediafile:$path'];
      if (file is Map) raw = file;
    }
    if (raw is String && (raw.trimLeft().startsWith('{') || raw.trimLeft().startsWith('['))) {
      try {
        raw = jsonDecode(raw);
      } on FormatException {
        /* show parse failure below */
      }
    }
    final entries = raw is Map ? raw['urls'] : raw;
    final base = HikerHttp.url(link.url) ?? HikerHttp.url(source.rule['url']);
    if (entries is List) {
      final rootHeaders = raw is Map ? raw['headers'] : null;
      for (var index = 0; index < entries.length && index < 24; index++) {
        final candidate = _playbackAddress(entries[index], base, {
          ...headers,
          ...HikerHttp.headers(rootHeaders is List
              ? (index < rootHeaders.length ? rootHeaders[index] : null)
              : rootHeaders),
        });
        if (candidate != null && candidate.url != exclude) return _nativePlayback(candidate);
      }
    }
    final candidate = _playbackAddress(raw, base, headers);
    if (candidate != null && candidate.url != exclude) return _nativePlayback(candidate);
    if (raw is String && raw.startsWith('toast://')) {
      throw FormatException(raw.substring(8));
    }
    throw const FormatException('小程序未返回可播放的 HTTP(S) 媒体地址');
  }

  static Future<HikerPlayback> _nativePlayback(HikerPlayback playback) async {
    if (!HikerMediaProxy.matches(playback.url)) return playback;
    return (url: await HikerMediaProxy.open(playback.url, playback.headers), headers: const <String,String>{});
  }

  static HikerPlayback? _playbackAddress(
    Object? raw, Uri? base, Map<String, String> headers,
  ) {
    if (raw is Map) {
      headers = {...headers, ...HikerHttp.headers(raw['headers'] ?? raw['header'])};
      raw = raw['url'];
    }
    if (raw is! String) return null;
    final value = raw.trim();
    if (const {'', 'error', 'null', 'undefined'}.contains(value)) return null;
    final sniff = value.startsWith(_videoPrefix);
    final media = sniff ? value.substring(_videoPrefix.length) : value;
    if (sniff && !_isMedia(media)) return null;
    final parts = _splitHeaders(media);
    final suffix = _inlineHeaders.firstMatch(parts.suffix);
    if (suffix != null) {
      final values = <String, String>{};
      for (final pair in suffix.group(1)!.split('&&')) {
        final separator = pair.indexOf('@');
        if (separator > 0) {
          values[pair.substring(0, separator)] = pair.substring(separator + 1);
        }
      }
      headers = {...headers, ...HikerHttp.headers(values)};
    }
    final uri = HikerHttp.url(parts.url, base);
    if (uri == null) return null;
    return (url: uri, headers: headers);
  }
}
