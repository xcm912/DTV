import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final livePlaybackServiceProvider = Provider((ref) => LivePlaybackService());

enum LiveMediaFormat { hls, flv, progressive, unknown }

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
            headers: {...headers, if (refresh) 'cache-control': 'no-cache'},
            validateStatus: (status) => status != null && status < 400,
          ),
        );
        await response.data?.stream.listen(null).cancel();
        final location = response.headers.value('location');
        if (location == null ||
            !const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          return (
            uri: uri,
            format: format(uri, response.headers.value('content-type') ?? ''),
          );
        }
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
}
