import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final livePlaybackServiceProvider = Provider((ref) => LivePlaybackService());

enum LiveMediaFormat { hls, flv, progressive, unknown }

Map<String, String> mediaHeadersFor(
  Uri origin,
  Uri target,
  Map<String, String> headers,
) {
  if (origin.scheme == target.scheme &&
      origin.host == target.host &&
      origin.port == target.port) {
    return headers;
  }
  return {
    for (final entry in headers.entries)
      if (const {
        'referer',
        'user-agent',
        'accept',
      }.contains(entry.key.toLowerCase()))
        entry.key: entry.value,
  };
}

class LivePlaybackService {
  final _http = Dio();

  static LiveMediaFormat format(Uri uri, [String mime = '']) {
    final path = uri.path.toLowerCase();
    final type = mime.toLowerCase();
    if (path.endsWith('.m3u8') ||
        type.contains('mpegurl') ||
        type == 'hls' ||
        type == 'm3u8') {
      return LiveMediaFormat.hls;
    }
    if (path.endsWith('.flv') || type.contains('flv')) {
      return LiveMediaFormat.flv;
    }
    if (const ['.mp4', '.m4v', '.mov'].any(path.endsWith) ||
        type.contains('video/mp4') ||
        type == 'mp4') {
      return LiveMediaFormat.progressive;
    }
    return LiveMediaFormat.unknown;
  }

  Future<({Uri uri, LiveMediaFormat format})> resolve(
    Uri initial,
    Map<String, String> headers, {
    bool refresh = false,
  }) async {
    var uri = initial;
    if (!const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return (uri: uri, format: format(uri));
    }
    final token = CancelToken();
    final timer = Timer(const Duration(seconds: 4), token.cancel);
    try {
      for (var hop = 0; hop < 5; hop++) {
        final known = format(uri);
        if (known != LiveMediaFormat.unknown) return (uri: uri, format: known);
        final response = await _http.getUri<ResponseBody>(
          uri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            headers: {
              ...mediaHeadersFor(initial, uri, headers),
              if (refresh) 'cache-control': 'no-cache',
            },
            validateStatus: (status) => status != null && status < 400,
          ),
        );
        final stream = response.data?.stream;
        final location = response.headers.value('location');
        if (location == null ||
            !const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final declared = format(
            uri,
            response.headers.value('content-type') ?? '',
          );
          if (declared != LiveMediaFormat.unknown || stream == null) {
            await stream?.listen(null).cancel();
            return (uri: uri, format: declared);
          }
          return (uri: uri, format: await _probePrefix(stream));
        }
        await stream?.listen(null).cancel();
        final redirected = uri.resolve(location);
        if (!const {'http', 'https'}.contains(redirected.scheme) ||
            redirected.host.isEmpty ||
            redirected.userInfo.isNotEmpty) {
          break;
        }
        uri = redirected;
      }
    } on DioException {
      // The native player can still open a URL using its own transport.
    } finally {
      timer.cancel();
    }
    return (uri: uri, format: format(uri));
  }

  static Future<LiveMediaFormat> _probePrefix(Stream<List<int>> stream) async {
    final iterator = StreamIterator(stream);
    final bytes = <int>[];
    try {
      while (bytes.length < 4096 &&
          await iterator.moveNext().timeout(
            const Duration(milliseconds: 750),
          )) {
        bytes.addAll(iterator.current.take(4096 - bytes.length));
        if (bytes.length >= 3 &&
            bytes[0] == 70 &&
            bytes[1] == 76 &&
            bytes[2] == 86) {
          return LiveMediaFormat.flv;
        }
        if (bytes.length >= 8 && String.fromCharCodes(bytes, 4, 8) == 'ftyp') {
          return LiveMediaFormat.progressive;
        }
        if (utf8
            .decode(bytes, allowMalformed: true)
            .trimLeft()
            .startsWith('#EXTM3U')) {
          return LiveMediaFormat.hls;
        }
      }
    } on TimeoutException {
      // Opening the player can continue even if the format probe times out.
    } finally {
      await iterator.cancel();
    }
    return LiveMediaFormat.unknown;
  }
}
