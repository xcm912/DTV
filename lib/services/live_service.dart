import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xml/xml.dart';
import '../models/live.dart';
import '../providers/settings_provider.dart';

final liveServiceProvider = Provider((ref) => LiveService(ref));

/// Built-in live subscription (Jason 1.1.69): adding a live source
/// whose link is the shortcut code stores this URL instead; the
/// channel list ships in the app bundle so it lists offline. The
/// guide still comes from the public EPG the list declares.
const builtinLiveUrl = 'builtin://3333';
const builtinLiveEpg = 'https://live.fanmingming.com/e.xml.gz';
const builtinLiveAsset = 'assets/live_builtin.m3u';

bool isBuiltinLiveUrl(String url) =>
    url.trim() == '3333' || url.trim() == builtinLiveUrl;

class LiveService {
  final Ref _ref;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );

  LiveService(this._ref);

  /// Why the most recent [fetchChannels] returned no channels, in
  /// words the user can act on. Null when channels loaded fine.
  String? lastError;

  Future<List<LiveChannel>> fetchChannels(LiveSource source) async {
    lastError = null;
    try {
      if (isBuiltinLiveUrl(source.url)) {
        final String content;
        try {
          content = await rootBundle.loadString(builtinLiveAsset);
        } catch (_) {
          lastError = '内置直播频道文件缺失，请更新应用后重试';
          return [];
        }
        final channels = parseLiveChannels(
          content,
          Uri.parse('https://live.fanmingming.com/tv/m3u/itv.m3u'),
        );
        if (channels.isEmpty) {
          lastError = '内置直播频道解析为空，请更新应用后重试';
          return channels;
        }
        final visible = _filterTeenage(channels);
        if (visible.isEmpty) {
          lastError = '频道已被青少年模式过滤，请在设置中检查过滤词';
        }
        return visible;
      }
      final response = await _dio.get<List<int>>(
        source.url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: source.requestHeaders,
        ),
      );
      final content = decodeLiveContent(response.data ?? const []);
      // Sniff the content, not the file name: txt sources are often
      // served from links with no .txt suffix (and vice versa).
      final channels = parseLiveChannels(content, response.realUri);
      if (channels.isEmpty) {
        lastError = content.trim().isEmpty
            ? '直播源返回了空内容，请检查链接是否有效'
            : '没有识别出频道：该链接既不是 M3U 也不是 TXT 直播格式，'
                  '请确认链接指向直播源文件（支持 M3U 与 TXT）';
        return channels;
      }

      return _filterTeenage(channels);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      lastError = status != null
          ? '直播源请求失败（HTTP $status），请检查链接或稍后重试'
          : '直播源连接失败，请检查网络和链接后重试';
      return [];
    } catch (e) {
      lastError = '直播源加载失败，请检查链接后重试';
      return [];
    }
  }

  List<LiveChannel> _filterTeenage(List<LiveChannel> channels) {
    if (!_ref.read(teenageModeProvider)) return channels;
    final filteredKeywords = _ref.read(filteredKeywordsProvider);
    return channels.where((c) {
      final content = '${c.name}${c.group ?? ''}'.toLowerCase();
      return !filteredKeywords.any((kw) => content.contains(kw.toLowerCase()));
    }).toList();
  }

  /// Decode a live source body: UTF-8 first, GBK fallback (many txt
  /// sources are GBK-encoded), lossy UTF-8 as the last resort so the
  /// ASCII URLs still parse even if names come out garbled.
  static String decodeLiveContent(List<int> bytes) {
    if (bytes.isEmpty) return '';
    var data = bytes;
    if (data.length >= 3 &&
        data[0] == 0xef &&
        data[1] == 0xbb &&
        data[2] == 0xbf) {
      data = data.sublist(3);
    }
    try {
      return utf8.decode(data);
    } on FormatException {
      // Not UTF-8; try GBK below.
    }
    try {
      return gbk.decode(data);
    } catch (_) {
      return utf8.decode(data, allowMalformed: true);
    }
  }

  /// Parse either supported live format by content: M3U
  /// (#EXTM3U/#EXTINF) or the common TXT format
  /// (「分组,#genre#」/「台名,地址」). The other parser is tried as a
  /// fallback so a mislabelled or mixed file still yields channels.
  static List<LiveChannel> parseLiveChannels(String content, Uri base) {
    final upper = content.toUpperCase();
    final looksM3u = upper.contains('#EXTINF') || upper.contains('#EXTM3U');
    final first = looksM3u
        ? _parseM3U(content, base)
        : _parseTxt(content, base);
    if (first.isNotEmpty) return first;
    return looksM3u ? _parseTxt(content, base) : _parseM3U(content, base);
  }

  static final _genrePattern = RegExp(
    r'^(.+?)\s*[,，]?\s*#genre#\s*[,，]?\s*$',
    caseSensitive: false,
  );
  static final _urlSplitPattern = RegExp(r'#(?=[a-zA-Z][a-zA-Z0-9+.-]*://)');
  static const _liveSchemes = {
    'http',
    'https',
    'rtsp',
    'rtmp',
    'udp',
    'rtp',
    'mms',
  };

  /// TXT live format:
  ///   央视,#genre#            ← group header
  ///   CCTV-1,http://…         ← channel
  ///   CCTV-1,http://…#http://… ← same channel, several lines
  /// Same-name rows are alternate lines, exactly like duplicate
  /// names in M3U, so line switching and zapping behave the same.
  static List<LiveChannel> _parseTxt(String content, Uri base) {
    final channels = <LiveChannel>[];
    final seen = <String>{};
    String? group;
    for (var rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final genre = _genrePattern.firstMatch(line);
      if (genre != null) {
        group = genre.group(1)!.trim();
        if (group.isEmpty) group = null;
        continue;
      }
      if (line.startsWith('#') || line.startsWith('//')) continue;
      final separator = _firstComma(line);
      if (separator <= 0) continue;
      final name = line.substring(0, separator).trim();
      final rest = line.substring(separator + 1).trim();
      if (name.isEmpty || rest.isEmpty) continue;
      for (final part in rest.split(_urlSplitPattern)) {
        final candidate = part.trim();
        if (candidate.isEmpty) continue;
        final pipe = candidate.indexOf('|');
        final address = (pipe < 0 ? candidate : candidate.substring(0, pipe))
            .trim();
        final uri = Uri.tryParse(address);
        if (uri == null || !_liveSchemes.contains(uri.scheme.toLowerCase())) {
          continue;
        }
        if (uri.host.isEmpty && uri.path.isEmpty) continue;
        final headers = <String, String>{};
        if (pipe >= 0) {
          for (final entry in candidate.substring(pipe + 1).split('&')) {
            final eq = entry.indexOf('=');
            if (eq < 0) continue;
            final raw = entry.substring(eq + 1);
            String value;
            try {
              value = Uri.decodeComponent(raw);
            } on FormatException {
              value = raw;
            }
            _channelHeader(headers, entry.substring(0, eq), value);
          }
        }
        final url = base.resolveUri(uri).toString();
        if (!seen.add('$name|$url')) continue;
        channels.add(
          LiveChannel(
            name: name,
            url: url,
            group: group,
            requestHeaders: Map.unmodifiable(headers),
          ),
        );
      }
    }
    return channels;
  }

  static int _firstComma(String line) {
    final half = line.indexOf(',');
    final full = line.indexOf('，');
    if (half < 0) return full;
    if (full < 0) return half;
    return half < full ? half : full;
  }

  Future<Map<String, List<LiveProgramme>>> fetchGuide(
    LiveSource source,
    List<LiveChannel> channels,
  ) async {
    final url = source.epg?.trim();
    if (url == null || url.isEmpty || channels.isEmpty) return {};
    final response = await _dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: source.requestHeaders,
      ),
    );
    final data = await _collect(response.data!.stream);
    final xml = data.length >= 2 && data[0] == 0x1f && data[1] == 0x8b
        ? await _collect(gzip.decoder.bind(Stream.value(data)))
        : data;
    return compute(_parseGuide, (xml, channels));
  }

  static Future<Uint8List> _collect(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > 40 * 1024 * 1024) {
        throw const FormatException('节目单超过 40 MB');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static List<LiveChannel> _parseM3U(String content, Uri base) {
    final List<LiveChannel> channels = [];
    final lines = content.split('\n');

    String? currentName;
    String? currentGroup;
    String? currentLogo;
    String? currentId;
    final headers = <String, String>{};

    for (var line in lines) {
      line = line.trim();
      if (line.startsWith('#EXTINF:')) {
        headers.clear();
        final marker = RegExp(r'^(?:[^",]|"[^"]*")*,').matchAsPrefix(line)?.end;
        final attributes = marker == null ? line : line.substring(0, marker);
        String? attribute(String name) => RegExp(
          '$name="([^"]+)"',
          caseSensitive: false,
        ).firstMatch(attributes)?.group(1);
        currentName = marker == null
            ? attribute('tvg-name')
            : line.substring(marker).trim();
        currentGroup = attribute('group-title');
        currentLogo = attribute('tvg-logo');
        currentId = attribute('tvg-id');
      } else if (line.startsWith('#EXTVLCOPT:')) {
        final option = line.substring('#EXTVLCOPT:'.length).split('=');
        if (option.length >= 2) {
          _channelHeader(headers, option.first, option.skip(1).join('='));
        }
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        final pipe = line.indexOf('|');
        final url = Uri.tryParse(pipe < 0 ? line : line.substring(0, pipe));
        if (pipe >= 0) {
          for (final entry in line.substring(pipe + 1).split('&')) {
            final separator = entry.indexOf('=');
            if (separator < 0) continue;
            final raw = entry.substring(separator + 1);
            String value;
            try {
              value = Uri.decodeComponent(raw);
            } on FormatException {
              value = raw;
            }
            _channelHeader(headers, entry.substring(0, separator), value);
          }
        }
        if (currentName != null && currentName.isNotEmpty && url != null) {
          channels.add(
            LiveChannel(
              name: currentName,
              url: base.resolveUri(url).toString(),
              group: currentGroup,
              logo: currentLogo == null
                  ? null
                  : base.resolve(currentLogo).toString(),
              epgId: currentId,
              requestHeaders: Map.unmodifiable(headers),
            ),
          );
        }
        currentName = null;
        currentGroup = null;
        currentLogo = null;
        currentId = null;
        headers.clear();
      }
    }
    return channels;
  }

  static void _channelHeader(
    Map<String, String> headers,
    String key,
    String value,
  ) {
    final name = key.trim().toLowerCase().replaceFirst(RegExp(r'^http-'), '');
    final normalized = name == 'referrer' ? 'referer' : name;
    if (const {'user-agent', 'referer'}.contains(normalized) &&
        value.trim().isNotEmpty &&
        value.length <= 4096 &&
        !value.contains(RegExp(r'[\r\n]'))) {
      headers[normalized] = value.trim();
    }
  }
}

Map<String, List<LiveProgramme>> _parseGuide(
  (Uint8List, List<LiveChannel>) input,
) {
  final document = XmlDocument.parse(utf8.decode(input.$1));
  final tv = document.rootElement;
  if (tv.name.local != 'tv') throw const FormatException('节目单须为 XMLTV 格式');
  String normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[\s_\-]+'), '');

  final aliases = <String, String>{};
  for (final entry in tv.findElements('channel')) {
    final id = entry.getAttribute('id');
    if (id == null) continue;
    aliases[normalize(id)] = id;
    for (final name in entry.findElements('display-name')) {
      aliases.putIfAbsent(normalize(name.innerText), () => id);
    }
  }
  final channelIds = {
    for (final channel in input.$2)
      channel.guideKey:
          aliases[normalize(channel.epgId ?? '')] ??
          aliases[normalize(channel.name)] ??
          channel.guideKey,
  };
  final requested = channelIds.values.toSet();
  final byId = <String, List<LiveProgramme>>{};
  for (final entry in tv.findElements('programme')) {
    final id = entry.getAttribute('channel');
    if (id == null || !requested.contains(id)) continue;
    final title = entry.getElement('title')?.innerText.trim() ?? '';
    final start = _xmltvTime(entry.getAttribute('start'));
    final stop = _xmltvTime(entry.getAttribute('stop'));
    if (title.isEmpty || start == null || stop == null || !stop.isAfter(start))
      continue;
    (byId[id] ??= []).add(LiveProgramme(title, start, stop));
  }
  for (final list in byId.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return {
    for (final entry in channelIds.entries)
      if (byId[entry.value] case final list?) entry.key: list,
  };
}

DateTime? _xmltvTime(String? value) {
  if (value == null) return null;
  final match = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?(?:\s*([+-])(\d{2})(\d{2}))?$',
  ).firstMatch(value.trim());
  if (match == null) return null;
  int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
  final time = DateTime.utc(
    part(1),
    part(2),
    part(3),
    part(4),
    part(5),
    part(6),
  );
  final offset = part(8) * 60 + part(9);
  return time.subtract(
    Duration(minutes: match.group(7) == '-' ? -offset : offset),
  );
}
