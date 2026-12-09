import 'dart:math' as math;

import 'hls_ad_rules.dart';

const _discontinuity = '#EXT-X-DISCONTINUITY';
const _endList = '#EXT-X-ENDLIST';
const _cueOut = '#EXT-X-CUE-OUT';
const _cueIn = '#EXT-X-CUE-IN';
final _uriAttribute = RegExp(r'\bURI="([^"]+)"');
final _numberInFilename = RegExp(r'\d+');

String rewriteHlsUris(
  String line,
  Uri baseUri, {
  String Function(String)? wrap,
}) => line.replaceAllMapped(_uriAttribute, (match) {
  final url = resolveHlsUrl(baseUri, match.group(1)!);
  final rewritten = wrap == null ? url : wrap(url);
  return 'URI="$rewritten"';
});

String resolveHlsUrl(Uri baseUri, String url) {
  if (url.contains(r'{$')) return url;
  try {
    return baseUri.resolve(url).toString();
  } on FormatException {
    return url;
  }
}

String filterHlsAds(
  String content,
  Uri baseUri, {
  required Iterable<String> adKeywords,
  required Iterable<String> whitelist,
  HlsAdRules sourceRules = const HlsAdRules.empty(),
  Uri? originalUri,
}) {
  final lines = content.split('\n').map((line) => line.trim()).toList();
  final segments = <_Segment>[];
  final groups = <List<_Segment>>[[]];
  final offsets = <int>[];
  var offset = 0;
  var durationLine = -1;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    offsets.add(offset);
    offset += line.length + 1;
    if (line == _discontinuity) {
      if (groups.last.isNotEmpty) groups.add([]);
    } else if (line.startsWith('#EXTINF:')) {
      durationLine = i;
    } else if (line.isNotEmpty && !line.startsWith('#') && durationLine >= 0) {
      final seconds = lines[durationLine].substring(8).split(',').first;
      final decimalPoint = seconds.indexOf('.');
      final precision = decimalPoint < 0 ? 0 : seconds.length - decimalPoint - 1;
      final segment = _Segment(
        durationLine,
        i,
        Uri.tryParse(resolveHlsUrl(baseUri, line)),
        _positiveSeconds(seconds),
        math.min(precision, 9),
      );
      segments.add(segment);
      groups.last.add(segment);
      durationLine = -1;
    }
  }
  groups.removeWhere((group) => group.isEmpty);

  // Removing entries changes sequence numbers and implicit byte offsets/IVs.
  // Delta updates also depend on positions in the original playlist.
  final canRemove = !lines.any((line) =>
      line.startsWith('#EXT-X-BYTERANGE:') ||
      line == '#EXT-X-GAP' ||
      line.startsWith('#EXT-X-PART:') ||
      line.startsWith('#EXT-X-SKIP:') ||
      line.startsWith('#EXT-X-DEFINE:') ||
      (line.startsWith('#EXT-X-KEY:') &&
          line.contains('METHOD=AES-128') &&
          !line.contains(',IV=')));

  final removed = <_Segment>{};
  final removedCues = <int>{};
  if (canRemove && segments.isNotEmpty) {
    final hostCounts = <String, int>{};
    for (final segment in segments) {
      final host = _rootHost(segment.host);
      hostCounts.update(host, (count) => count + 1, ifAbsent: () => 1);
    }
    final mainHost = hostCounts.entries.reduce(
      (a, b) => a.value >= b.value ? a : b,
    ).key;
    final allow = _normalizedKeywords(whitelist);
    final block = _normalizedKeywords(adKeywords);
    final activeRules = [...HlsAdRules.builtIn.rules, ...sourceRules.rules].where(
      (rule) =>
          rule.appliesTo(baseUri) ||
          (originalUri != null && rule.appliesTo(originalUri)),
    ).toList();
    final excludes = {
      for (final rule in activeRules)
        for (final pattern in rule.excludes) pattern: tryAdRegExp(pattern),
    };
    final eligible = segments.where((segment) {
      return !allow.any(segment.url.toLowerCase().contains) &&
          !excludes.entries.any((entry) =>
              segment.url.contains(entry.key) ||
              (entry.value?.hasMatch(segment.url) ?? false));
    }).toSet();

    if (lines.contains(_endList)) {
      var cueStart = -1;
      for (final (index, line) in lines.indexed) {
        if (line == _cueOut || line.startsWith('$_cueOut:')) {
          cueStart = index;
        } else if (line == _cueIn && cueStart >= 0) {
          final marked = segments.where((segment) =>
              segment.durationLine > cueStart && segment.uriLine < index).toList();
          if (marked.isNotEmpty && marked.every(eligible.contains)) {
            removed.addAll(marked);
            removedCues.addAll([
              cueStart,
              index,
              for (var i = cueStart + 1; i < index; i++)
                if (lines[i].startsWith('$_cueOut-CONT')) i,
            ]);
          }
          cueStart = -1;
        }
      }
      final programTimes = <_Segment, int>{};
      var position = 0;
      int? programTime;
      for (final segment in segments) {
        for (; position < segment.durationLine; position++) {
          final line = lines[position];
          if (line == _discontinuity) programTime = null;
          const tag = '#EXT-X-PROGRAM-DATE-TIME:';
          if (line.startsWith(tag)) {
            programTime = DateTime.tryParse(line.substring(tag.length))?.millisecondsSinceEpoch;
          }
        }
        if (programTime != null) {
          programTimes[segment] = programTime;
          programTime += (segment.duration * 1000).round();
        }
      }
      for (final (index, line) in lines.indexed) {
        if (!line.startsWith('#EXT-X-DATERANGE:') ||
            !RegExp(r'(?:[:,])SCTE35-OUT=').hasMatch(line)) {
          continue;
        }
        final duration = double.tryParse(
          RegExp(r'(?:[:,])DURATION=(\d+(?:\.\d+)?)(?:,|$)')
              .firstMatch(line)?.group(1) ?? '',
        );
        final dateText = RegExp(r'(?:[:,])START-DATE="([^"]+)"').firstMatch(line)?.group(1);
        final start = dateText == null ? null : DateTime.tryParse(dateText)?.millisecondsSinceEpoch;
        if (duration == null || !duration.isFinite || duration <= 0 || start == null) continue;
        final startIndex = segments.indexWhere((segment) {
          final time = programTimes[segment];
          return time != null && (time - start).abs() <= 50;
        });
        if (startIndex < 0) continue;
        final marked = <_Segment>[];
        var total = 0.0;
        for (final segment in segments.skip(startIndex)) {
          final time = programTimes[segment];
          if (time == null || (time - start - total * 1000).abs() > 50) break;
          marked.add(segment);
          total += segment.duration;
          if (total >= duration - .05) break;
        }
        if (marked.isNotEmpty && (total - duration).abs() <= .05 &&
            marked.every(eligible.contains)) {
          removed.addAll(marked);
          removedCues.add(index);
        }
      }
    }

    for (final (index, segment) in segments.indexed) {
      if (!eligible.contains(segment)) continue;
      if (sourceRules.ads.any((pattern) => matchesSourceHost(segment.host, pattern))) {
        removed.add(segment);
        continue;
      }
      final host = segment.host;
      final baseHost = baseUri.host;
      final otherHost = _rootHost(host) != mainHost;
      final independent = otherHost && host != baseHost && !host.endsWith('.$baseHost');
      if ((independent && block.any(segment.url.toLowerCase().contains)) ||
          (independent && segment.duration > 0 && segment.duration < 5) ||
          (index < 5 && otherHost && segment.duration > 0 && segment.duration < 4)) {
        removed.add(segment);
      }
    }

    final activePatterns = activeRules.expand((rule) => rule.patterns).toSet();
    if (activePatterns.isNotEmpty && lines.contains(_endList)) {
      final durationPrefixes = <String>{};
      final playlist = lines.join('\n');
      for (final pattern in activePatterns) {
        final duration = double.tryParse(pattern);
        if (duration != null) {
          if (duration.isFinite && duration > 0) durationPrefixes.add(pattern);
        } else {
          final regex = tryAdRegExp(pattern);
          if (regex == null) continue;
          if (pattern.contains(_discontinuity) || pattern.contains('#EXTINF')) {
            final matches = regex.allMatches(playlist).toList();
            removed.addAll(eligible.where((segment) =>
                matches.any((match) =>
                    match.start < offsets[segment.uriLine] + lines[segment.uriLine].length &&
                    match.end > offsets[segment.durationLine])));
          } else {
            removed.addAll(eligible.where((segment) =>
                regex.hasMatch(segment.url) || regex.hasMatch(lines[segment.uriLine])));
          }
        }
      }
      if (durationPrefixes.isNotEmpty) {
        for (final group in groups.skip(1)) {
          final seconds = _duration(group);
          final precision = group.map((segment) => segment.precision).reduce(math.max);
          if (group.every(eligible.contains) &&
              durationPrefixes.any(seconds.toStringAsFixed(precision).startsWith)) {
            removed.addAll(group);
          }
        }
      }
    }

    // A short run marked by breaks can use a different segment URL shape
    // even when the advertisement and the feature share a CDN.
    if (lines.contains(_endList) && groups.length >= 3 && activeRules.isEmpty) {
      for (var index = 1; index < groups.length - 1; index++) {
        final group = groups[index];
        final duration = _duration(group);
        final before = groups[index - 1];
        final after = groups[index + 1];
        final limit = math.min(60, math.min(_duration(before), _duration(after)) / 3);
        if (duration <= 0 || duration > limit || !group.every(eligible.contains)) {
          continue;
        }
        final beforeShapes = before.map((segment) => segment.urlShape).toSet();
        final afterShapes = after.map((segment) => segment.urlShape).toSet();
        final commonShapes = beforeShapes.intersection(afterShapes);
        if (commonShapes.isNotEmpty &&
            group.every((segment) => !commonShapes.contains(segment.urlShape))) {
          removed.addAll(group);
        }
      }
    }
  }

  if (removed.length == segments.length) {
    removed.clear();
    removedCues.clear();
  }
  final discardedLines = <int>{
    ...removedCues,
    for (final segment in removed) ...[segment.durationLine, segment.uriLine],
  };
  final timestampJumps = <int>{};
  var keptSegment = false;
  var skippedSegment = false;
  for (final segment in segments) {
    if (removed.contains(segment)) {
      skippedSegment = keptSegment;
    } else {
      if (skippedSegment) timestampJumps.add(segment.durationLine);
      keptSegment = true;
      skippedSegment = false;
    }
  }
  final result = <String>[];
  var afterBreak = false;
  var hasSegment = false;
  for (final (index, line) in lines.indexed) {
    if (line.isEmpty || discardedLines.contains(index)) continue;
    if (timestampJumps.contains(index) && !afterBreak) {
      result.add(_discontinuity);
      afterBreak = true;
    }
    if (line == _discontinuity && removed.isNotEmpty) {
      if (afterBreak || !hasSegment) continue;
      afterBreak = true;
    } else if (!line.startsWith('#')) {
      hasSegment = true;
      afterBreak = false;
    }
    result.add(line.startsWith('#')
        ? rewriteHlsUris(line, baseUri)
        : resolveHlsUrl(baseUri, line));
  }
  return result.join('\n');
}

Set<String> _normalizedKeywords(Iterable<String> words) =>
    words.map((word) => word.trim().toLowerCase()).where((word) => word.isNotEmpty).toSet();

double _positiveSeconds(String raw) {
  final seconds = double.tryParse(raw);
  return seconds != null && seconds.isFinite && seconds > 0 ? seconds : 0;
}

double _duration(List<_Segment> segments) =>
    segments.fold(0.0, (total, segment) => total + segment.duration);

String _rootHost(String host) {
  final parts = host.split('.');
  return parts.length > 2 ? parts.sublist(parts.length - 2).join('.') : host;
}

class _Segment {
  const _Segment(this.durationLine, this.uriLine, this.uri, this.duration, this.precision);

  final int durationLine;
  final int uriLine;
  final Uri? uri;
  final double duration;
  final int precision;

  String get url => uri?.toString() ?? '';
  String get host => uri?.host ?? '';
  String get urlShape {
    final path = uri?.path ?? '';
    final slash = path.lastIndexOf('/') + 1;
    final directory = path.substring(0, slash);
    final filename = path.substring(slash).replaceAll(_numberInFilename, '#');
    return '$host$directory$filename';
  }
}
