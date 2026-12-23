import 'dart:math' as math;

import 'hls_ad_rules.dart';
import 'ok_ad_detector.dart';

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

  /// Live (sliding-window) playlist: only explicit ad markers
  /// (CUE/DATERANGE), source rules and known ad hosts are removed.
  /// The VOD heuristics (short discontinuity groups, OK detector)
  /// must not run on a window whose first group is live content.
  bool live = false,
}) {
  final lines = content.split('\n').map((line) => line.trim()).toList();
  final segments = <_Segment>[];
  final groups = <List<_Segment>>[[]];
  final offsets = <int>[];
  var offset = 0;
  var durationLine = -1;
  String? activeKey;
  var valid = true;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    offsets.add(offset);
    offset += line.length + 1;
    if (line.startsWith('#EXT-X-KEY:')) {
      activeKey = line;
    } else if (line == _discontinuity) {
      if (groups.last.isNotEmpty) groups.add([]);
    } else if (line.startsWith('#EXTINF:')) {
      if (durationLine >= 0) valid = false;
      durationLine = i;
    } else if (line.isNotEmpty && !line.startsWith('#') && durationLine >= 0) {
      final seconds = lines[durationLine].substring(8).split(',').first;
      final decimalPoint = seconds.indexOf('.');
      final precision = decimalPoint < 0
          ? 0
          : seconds.length - decimalPoint - 1;
      final segment = _Segment(
        durationLine,
        i,
        Uri.tryParse(resolveHlsUrl(baseUri, line)),
        _positiveSeconds(seconds),
        math.min(precision, 9),
        activeKey,
      );
      if (segment.duration <= 0 || segment.uri == null) valid = false;
      segments.add(segment);
      groups.last.add(segment);
      durationLine = -1;
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      valid = false;
    }
  }
  if (durationLine >= 0) valid = false;
  groups.removeWhere((group) => group.isEmpty);

  final sequenceText = lines
      .where((line) => line.startsWith('#EXT-X-MEDIA-SEQUENCE:'))
      .map((line) => line.substring('#EXT-X-MEDIA-SEQUENCE:'.length))
      .toList();
  final sequence = sequenceText.isEmpty
      ? BigInt.zero
      : BigInt.tryParse(sequenceText.first);
  // Reconstruct implicit AES IVs from original ordinals after removal. Byte
  // ranges and delta updates still require the original playlist positions.
  final canRemove =
      valid &&
      (live ? sequenceText.isNotEmpty : lines.contains(_endList)) &&
      sequence != null &&
      sequence >= BigInt.zero &&
      sequence < (BigInt.one << 64) &&
      sequenceText.length <= 1 &&
      !lines.any(
        (line) =>
            line.startsWith('#EXT-X-STREAM-INF:') ||
            line.startsWith('#EXT-X-I-FRAME-STREAM-INF:') ||
            line.startsWith('#EXT-X-BYTERANGE:') ||
            line == '#EXT-X-GAP' ||
            line.startsWith('#EXT-X-PART:') ||
            line.startsWith('#EXT-X-PRELOAD-HINT:') ||
            line.startsWith('#EXT-X-SKIP:') ||
            line.startsWith('#EXT-X-DEFINE:') ||
            (line.startsWith('#EXT-X-KEY:') && _unsupportedKey(line)) ||
            (line.startsWith('#EXT-X-MAP:') &&
                segments.any(
                  (segment) =>
                      segment.key != null && _implicitAesKey(segment.key!),
                )),
      );

  final removed = <_Segment>{};
  final removedCues = <int>{};
  if (canRemove && segments.isNotEmpty) {
    final hostCounts = <String, int>{};
    for (final segment in segments) {
      final host = _rootHost(segment.host);
      hostCounts.update(host, (count) => count + 1, ifAbsent: () => 1);
    }
    final mainHost = hostCounts.entries
        .reduce((a, b) => a.value >= b.value ? a : b)
        .key;
    final allow = _normalizedKeywords(whitelist);
    final block = _normalizedKeywords(adKeywords);
    final activeRules = [...HlsAdRules.builtIn.rules, ...sourceRules.rules]
        .where(
          (rule) =>
              rule.appliesTo(baseUri) ||
              (originalUri != null && rule.appliesTo(originalUri)),
        )
        .toList();
    final excludes = {
      for (final rule in activeRules)
        for (final pattern in rule.excludes) pattern: tryAdRegExp(pattern),
    };
    final eligible = segments.where((segment) {
      return !allow.any(segment.url.toLowerCase().contains) &&
          !excludes.entries.any(
            (entry) =>
                segment.url.contains(entry.key) ||
                (entry.value?.hasMatch(segment.url) ?? false),
          );
    }).toSet();

    if (live || lines.contains(_endList)) {
      var cueStart = -1;
      for (final (index, line) in lines.indexed) {
        if (line == _cueOut || line.startsWith('$_cueOut:')) {
          cueStart = index;
        } else if (line == _cueIn && cueStart >= 0) {
          final marked = segments
              .where(
                (segment) =>
                    segment.durationLine > cueStart && segment.uriLine < index,
              )
              .toList();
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
            programTime = DateTime.tryParse(
              line.substring(tag.length),
            )?.millisecondsSinceEpoch;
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
          RegExp(
                r'(?:[:,])DURATION=(\d+(?:\.\d+)?)(?:,|$)',
              ).firstMatch(line)?.group(1) ??
              '',
        );
        final dateText = RegExp(
          r'(?:[:,])START-DATE="([^"]+)"',
        ).firstMatch(line)?.group(1);
        final start = dateText == null
            ? null
            : DateTime.tryParse(dateText)?.millisecondsSinceEpoch;
        if (duration == null ||
            !duration.isFinite ||
            duration <= 0 ||
            start == null) {
          continue;
        }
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
        if (marked.isNotEmpty &&
            (total - duration).abs() <= .05 &&
            marked.every(eligible.contains)) {
          removed.addAll(marked);
          removedCues.add(index);
        }
      }
    }

    for (final (index, segment) in segments.indexed) {
      if (!eligible.contains(segment)) continue;
      if (sourceRules.ads.any(
        (pattern) => matchesSourceHost(segment.host, pattern),
      )) {
        removed.add(segment);
        continue;
      }
      final host = segment.host;
      final baseHost = baseUri.host;
      final otherHost = _rootHost(host) != mainHost;
      final independent =
          otherHost && host != baseHost && !host.endsWith('.$baseHost');
      if ((independent && block.any(segment.url.toLowerCase().contains)) ||
          (independent && segment.duration > 0 && segment.duration < 5) ||
          (index < 5 &&
              otherHost &&
              segment.duration > 0 &&
              segment.duration < 4)) {
        removed.add(segment);
      }
    }

    final activePatterns = activeRules.expand((rule) => rule.patterns).toSet();
    if (activePatterns.isNotEmpty && (live || lines.contains(_endList))) {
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
            removed.addAll(
              eligible.where(
                (segment) => matches.any(
                  (match) =>
                      match.start <
                          offsets[segment.uriLine] +
                              lines[segment.uriLine].length &&
                      match.end > offsets[segment.durationLine],
                ),
              ),
            );
          } else {
            removed.addAll(
              eligible.where(
                (segment) =>
                    regex.hasMatch(segment.url) ||
                    regex.hasMatch(lines[segment.uriLine]),
              ),
            );
          }
        }
      }
      if (durationPrefixes.isNotEmpty) {
        for (final group in groups.skip(1)) {
          final seconds = _duration(group);
          final precision = group
              .map((segment) => segment.precision)
              .reduce(math.max);
          if (group.every(eligible.contains) &&
              durationPrefixes.any(
                seconds.toStringAsFixed(precision).startsWith,
              )) {
            removed.addAll(group);
          }
        }
      }
    }

    final removedBeforeHeuristics = {...removed};

    // Collection sources (AppleCMS, e.g. ikun) insert ads as short
    // discontinuity groups whose segment URLs live under an ad path
    // token or a different directory than the feature. These VOD-only
    // heuristics complement the rule/OK detectors; a matching source
    // rule is extra evidence, not a reason to disable them.
    if (!live && groups.length >= 2) {
      final mainGroup = groups.reduce(
        (a, b) => _duration(a) >= _duration(b) ? a : b,
      );
      final mainShapes = mainGroup.map((s) => s.urlShape).toSet();
      final adPath = RegExp(
        r'/(?:ads?|advert\w*|guanggao|ggad|adserver)/',
        caseSensitive: false,
      );
      bool shortForeignGroup(List<_Segment> group) {
        final duration = _duration(group);
        return group.isNotEmpty &&
            !identical(group, mainGroup) &&
            duration > 0 &&
            duration <= 90 &&
            duration <= _duration(mainGroup) / 3 &&
            group.every(eligible.contains) &&
            group.every((s) => !mainShapes.contains(s.urlShape));
      }

      // Preroll / postroll: first or last group, short and foreign.
      for (final group in [groups.first, groups.last]) {
        if (shortForeignGroup(group)) removed.addAll(group);
      }
      // Ad-path token anywhere (whole group must match).
      for (final group in groups) {
        if (shortForeignGroup(group) &&
            group.every((s) => adPath.hasMatch(s.url))) {
          removed.addAll(group);
        }
      }
      // The exact same short group repeated (classic inserted ad
      // played at several breaks). The OK detector bails out on
      // duplicate URLs, so handle repeats here.
      final bySignature = <String, List<List<_Segment>>>{};
      for (final group in groups) {
        if (identical(group, mainGroup)) continue;
        final signature = group.map((s) => s.url).join('\n');
        bySignature.putIfAbsent(signature, () => []).add(group);
      }
      for (final repeats in bySignature.values) {
        if (repeats.length >= 2 && repeats.every(shortForeignGroup)) {
          removed.addAll(repeats.expand((group) => group));
        }
      }
    }

    // A short run marked by breaks can use a different segment URL shape
    // even when the advertisement and the feature share a CDN.
    if (!live && groups.length >= 3) {
      for (var index = 1; index < groups.length - 1; index++) {
        final group = groups[index];
        final duration = _duration(group);
        final before = groups[index - 1];
        final after = groups[index + 1];
        final limit = math.min(
          60,
          math.min(_duration(before), _duration(after)) / 3,
        );
        if (duration <= 0 ||
            duration > limit ||
            !group.every(eligible.contains)) {
          continue;
        }
        final beforeShapes = before.map((segment) => segment.urlShape).toSet();
        final afterShapes = after.map((segment) => segment.urlShape).toSet();
        final commonShapes = beforeShapes.intersection(afterShapes);
        if (commonShapes.isNotEmpty &&
            group.every(
              (segment) => !commonShapes.contains(segment.urlShape),
            )) {
          removed.addAll(group);
        }
      }
    }

    // Always run the complete archived OK detector, including when a source
    // has built-in or imported rules. A rule is extra evidence, not a bypass.
    final ordinals = {
      for (final (index, segment) in segments.indexed) segment: index,
    };
    final ok = live
        ? const <int>{}
        : detectOkHlsAds([
            for (final group in groups)
              [
                for (final segment in group)
                  OkAdSegment(
                    ordinals[segment]!,
                    segment.uri!,
                    segment.duration,
                  ),
              ],
          ]);
    final candidates = {
      for (final group in groups)
        if (group.every(eligible.contains) &&
            group.every((segment) => ok.contains(ordinals[segment])))
          ...group,
    };
    final union = {...removed, ...candidates};
    if (union.length <= segments.length * .5 &&
        union.length < segments.length) {
      removed.addAll(candidates);
    }

    // Safety bound for the heuristics only: if they would strip more
    // than half the playlist, that is a misdetection. Explicit
    // markers and source rules above are not second-guessed.
    if (removed.length > segments.length / 2 &&
        removedBeforeHeuristics.length <= segments.length / 2) {
      removed
        ..clear()
        ..addAll(removedBeforeHeuristics);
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
  // Per-segment timing metadata must not move onto the next kept segment.
  var metadataStart = 0;
  for (final segment in segments) {
    if (removed.contains(segment)) {
      for (var i = metadataStart; i < segment.uriLine; i++) {
        if (lines[i].startsWith('#EXT-X-PROGRAM-DATE-TIME:') ||
            lines[i].startsWith('#EXT-X-BITRATE:')) {
          discardedLines.add(i);
        }
      }
    }
    metadataStart = segment.uriLine + 1;
  }
  final keysAt = <int, String>{};
  if (removed.isNotEmpty) {
    String? previousKey;
    for (final (ordinal, segment) in segments.indexed) {
      if (removed.contains(segment)) continue;
      var key = segment.key;
      if (key != null && _implicitAesKey(key)) {
        final iv = (sequence! + BigInt.from(ordinal))
            .toRadixString(16)
            .padLeft(32, '0');
        key = '$key,IV=0x$iv';
      }
      if (key != previousKey) {
        keysAt[segment.durationLine] = key ?? '#EXT-X-KEY:METHOD=NONE';
        previousKey = key;
      }
    }
  }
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
    if (removed.isNotEmpty && line.startsWith('#EXT-X-KEY:')) continue;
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
    if (keysAt[index] case final key?) result.add(rewriteHlsUris(key, baseUri));
    if (removed.isNotEmpty &&
        line.startsWith('#EXT-X-MEDIA-SEQUENCE:') &&
        sequence != null) {
      // The sequence numbers the first kept segment; segments removed
      // before it (preroll ads, live window) shift it forward.
      final firstKept = segments.indexWhere((s) => !removed.contains(s));
      final shifted = sequence + BigInt.from(firstKept < 0 ? 0 : firstKept);
      result.add('#EXT-X-MEDIA-SEQUENCE:$shifted');
      continue;
    }
    result.add(
      line.startsWith('#')
          ? rewriteHlsUris(line, baseUri)
          : resolveHlsUrl(baseUri, line),
    );
  }
  return result.join('\n');
}

Set<String> _normalizedKeywords(Iterable<String> words) => words
    .map((word) => word.trim().toLowerCase())
    .where((word) => word.isNotEmpty)
    .toSet();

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

bool _implicitAesKey(String line) =>
    RegExp(r'(?:[:,])METHOD=AES-128(?:,|$)').hasMatch(line) &&
    !RegExp(r'(?:[:,])IV=').hasMatch(line);

bool _unsupportedKey(String line) {
  final method = RegExp(r'(?:[:,])METHOD=([^,]+)').firstMatch(line)?.group(1);
  final format = RegExp(
    r'(?:[:,])KEYFORMAT="([^"]+)"',
  ).firstMatch(line)?.group(1);
  return !const {'NONE', 'AES-128'}.contains(method) ||
      format != null && format != 'identity';
}

class _Segment {
  const _Segment(
    this.durationLine,
    this.uriLine,
    this.uri,
    this.duration,
    this.precision,
    this.key,
  );

  final int durationLine;
  final int uriLine;
  final Uri? uri;
  final double duration;
  final int precision;
  final String? key;

  Uri? get detectionUri => uri == null ? null : hlsDetectionUri(uri!);
  String get url => detectionUri?.toString() ?? '';
  String get host => detectionUri?.host ?? '';
  String get urlShape {
    final path = detectionUri?.path ?? '';
    final slash = path.lastIndexOf('/') + 1;
    final directory = path.substring(0, slash);
    final filename = path.substring(slash).replaceAll(_numberInFilename, '#');
    return '$host$directory$filename';
  }
}
