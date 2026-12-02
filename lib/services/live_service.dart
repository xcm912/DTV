import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xml/xml.dart';
import '../models/live.dart';
import '../providers/settings_provider.dart';

final liveServiceProvider = Provider((ref) => LiveService(ref));

class LiveService {
  final Ref _ref;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );

  LiveService(this._ref);

  Future<List<LiveChannel>> fetchChannels(LiveSource source) async {
    try {
      final response = await _dio.get<String>(
        source.url,
        options: Options(
          responseType: ResponseType.plain,
          headers: source.requestHeaders,
        ),
      );
      final content = response.data ?? '';
      final channels = _parseM3U(content, response.realUri);

      final isTeenageMode = _ref.read(teenageModeProvider);
      if (!isTeenageMode) return channels;

      final filteredKeywords = _ref.read(filteredKeywordsProvider);

      return channels.where((c) {
        final content = '${c.name}${c.group ?? ''}'.toLowerCase();
        return !filteredKeywords.any(
          (kw) => content.contains(kw.toLowerCase()),
        );
      }).toList();
    } catch (e) {
      return [];
    }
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

  List<LiveChannel> _parseM3U(String content, Uri base) {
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

  static void _channelHeader(Map<String, String> headers, String key, String value) {
    final name = key.trim().toLowerCase().replaceFirst(RegExp(r'^http-'), '');
    final normalized = name == 'referrer' ? 'referer' : name;
    if (const {'user-agent', 'referer'}.contains(normalized) &&
        value.trim().isNotEmpty && value.length <= 4096 &&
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
