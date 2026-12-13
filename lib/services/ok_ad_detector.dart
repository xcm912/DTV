// SPDX-License-Identifier: AGPL-3.0-only
// Behavior port of the user-supplied OK TV 5.1.6 detector (S3.l.a / S3.l.e).
// APK SHA-256: 6beb94d291c4e786f34e00678ea5122558290fb0b1efc64bc25d1bedeba103c6
// Matches the archived browser adaptation's enhanced mode and safety bounds.
import 'dart:convert';
import 'dart:math' as math;

class OkAdSegment {
  const OkAdSegment(this.ordinal, this.uri, this.duration);

  final int ordinal;
  final Uri uri;
  final double duration;
}

/// Decode known collection relays only for analysis; keep playback URLs intact.
Uri hlsDetectionUri(Uri uri) {
  for (var depth = 0; depth < 4; depth++) {
    var raw = uri.queryParameters['url'];
    if (raw == null &&
        uri.queryParameters['action'] == 'media' &&
        uri.queryParameters.containsKey('u')) {
      try {
        final data = jsonDecode(
          utf8.decode(
            base64Url.decode(base64Url.normalize(uri.queryParameters['u']!)),
          ),
        );
        if (data is Map && data['url'] is String) raw = data['url'] as String;
      } on FormatException {
        break;
      }
    }
    if (raw == null) break;
    var inner = Uri.tryParse(raw);
    if (inner == null || !const {'http', 'https'}.contains(inner.scheme)) {
      try {
        inner = Uri.tryParse(
          utf8.decode(base64Url.decode(base64Url.normalize(raw))),
        );
      } on FormatException {
        break;
      }
    }
    if (inner == null ||
        !const {'http', 'https'}.contains(inner.scheme) ||
        inner.host.isEmpty ||
        inner == uri) {
      break;
    }
    uri = inner;
  }
  return uri;
}

/// Banded Levenshtein distance, bounded in memory and work as in the archive.
int okUrlDistance(String a, String b, [int cap = 64]) {
  if (a == b) return 0;
  if ((a.length - b.length).abs() > cap) return cap + 1;
  var start = 0;
  while (start < a.length &&
      start < b.length &&
      a.codeUnitAt(start) == b.codeUnitAt(start)) {
    start++;
  }
  var aEnd = a.length;
  var bEnd = b.length;
  while (aEnd > start &&
      bEnd > start &&
      a.codeUnitAt(aEnd - 1) == b.codeUnitAt(bEnd - 1)) {
    aEnd--;
    bEnd--;
  }
  a = a.substring(start, aEnd);
  b = b.substring(start, bEnd);
  if (a.isEmpty) return math.min(cap + 1, b.length);
  if (b.isEmpty) return math.min(cap + 1, a.length);
  if (a.length > b.length) (a, b) = (b, a);
  var previous = List.generate(a.length + 1, (i) => i);
  for (var y = 1; y <= b.length; y++) {
    final row = List.filled(a.length + 1, cap + 1)..[0] = y;
    var best = cap + 1;
    for (var x = math.max(1, y - cap); x <= math.min(a.length, y + cap); x++) {
      row[x] = math.min(
        math.min(row[x - 1] + 1, previous[x] + 1),
        previous[x - 1] + (a.codeUnitAt(x - 1) == b.codeUnitAt(y - 1) ? 0 : 1),
      );
      best = math.min(best, row[x]);
    }
    if (best > cap) return cap + 1;
    previous = row;
  }
  return math.min(cap + 1, previous[a.length]);
}

Set<int> detectOkHlsAds(List<List<OkAdSegment>> groups) {
  if (groups.length < 2 || groups.length > 512) return {};
  final segments = groups.expand((group) => group).toList();
  if (segments.length > 12000 || groups.any((group) => group.isEmpty)) {
    return {};
  }
  final urls = <String>[];
  final groupUrls = <List<String>>[];
  for (final group in groups) {
    final addresses = <String>[];
    for (final segment in group) {
      if (!segment.duration.isFinite || segment.duration <= 0) return {};
      final uri = hlsDetectionUri(segment.uri);
      if (!const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
        return {};
      }
      // Query signatures are retained in output, but are not family evidence.
      final address = '${uri.origin}${uri.path}';
      if (address.length > 1024) return {};
      addresses.add(address);
      urls.add(address);
    }
    groupUrls.add(addresses);
  }
  if (urls.toSet().length != urls.length) return {};
  String directory(String url) => url.substring(0, url.lastIndexOf('/') + 1);
  final durations = groups
      .map((group) => group.fold(0.0, (sum, segment) => sum + segment.duration))
      .toList();
  final sameLengths = urls.every((url) => url.length == urls.first.length);
  final sameDirs = urls.every((url) => directory(url) == directory(urls.first));
  var durationStrategy = false;
  if (sameLengths && sameDirs) {
    for (var i = 1; i < urls.length; i++) {
      if (okUrlDistance(urls[i - 1], urls[i], 3) > 3) {
        durationStrategy = true;
        break;
      }
    }
  }
  final candidates = <int>{};
  if (durationStrategy) {
    final average =
        (durations.reduce((a, b) => a + b) / groups.length * 100).round() / 100;
    var shortDuration = 0;
    for (var i = 0; i < groups.length; i++) {
      final duration = durations[i];
      if ((duration - average).truncate() < 0 &&
          average.truncate() > duration.truncate() * 2 &&
          duration.truncate() < 60) {
        shortDuration += duration.truncate();
        if (groups[i].length <= 60) candidates.add(i);
      }
    }
    if (shortDuration > 180) return {};
  } else {
    var last = '';
    var maximum = 0;
    final rejected = <int>{};
    for (var i = 0; i < groups.length; i++) {
      final first = groupUrls[i].first;
      final next = i + 1 < groups.length ? groupUrls[i + 1].first : urls.first;
      final sameDir = directory(first) == directory(last);
      final delta = okUrlDistance(first, last);
      final lengthJump =
          last.length == next.length &&
          last.length != first.length &&
          next.isNotEmpty;
      if (maximum != 0 &&
          (lengthJump ||
              !sameDir && delta > maximum ||
              sameDir && delta > maximum + 1)) {
        rejected.add(i);
        continue;
      }
      last = first;
      for (final url in groupUrls[i]) {
        maximum = math.max(maximum, okUrlDistance(url, last));
        last = url;
      }
    }
    final count = rejected.fold(0, (sum, i) => sum + groups[i].length);
    final invert = count > urls.length - count;
    for (var i = 0; i < groups.length; i++) {
      if (invert ? !rejected.contains(i) : rejected.contains(i)) {
        candidates.add(i);
      }
    }
  }
  if (candidates.isEmpty) return {};
  var main = 0;
  for (var i = 1; i < groups.length; i++) {
    if (durations[i] > durations[main]) main = i;
  }
  if (candidates.contains(main) || groups[main].length < 3) return {};
  final count = candidates.fold(0, (sum, i) => sum + groups[i].length);
  final duration = candidates.fold(0.0, (sum, i) => sum + durations[i]);
  final total = durations.reduce((a, b) => a + b);
  if (count > 100 ||
      count > urls.length * .3 ||
      duration > 180 ||
      duration > total * .25) {
    return {};
  }
  for (final i in candidates) {
    if (durations[i] >= 60 ||
        groups[i].length > 12 ||
        durations[i] >= durations[main] * .2) {
      return {};
    }
  }
  return {
    for (final i in candidates)
      for (final segment in groups[i]) segment.ordinal,
  };
}
