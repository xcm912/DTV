import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

final videoQualityServiceProvider = Provider((ref) => VideoQualityService());

/// 视频质量信息
class VideoQualityInfo {
  final String quality; // 分辨率：4K, 2K, 1080p, 720p, 480p, SD, 未知
  final String loadSpeed; // 下载速度：格式化为 KB/s 或 MB/s
  final int pingTime; // 网络延迟（毫秒）
  final bool hasError; // 是否检测失败

  VideoQualityInfo({
    required this.quality,
    required this.loadSpeed,
    required this.pingTime,
    this.hasError = false,
  });

  factory VideoQualityInfo.error() {
    return VideoQualityInfo(
      quality: '错误',
      loadSpeed: '未知',
      pingTime: 9999,
      hasError: true,
    );
  }

  /// 获取速度的数值（KB/s）
  double get speedKBps {
    try {
      final match = RegExp(r'([\d.]+)\s*(KB|MB)/s').firstMatch(loadSpeed);
      if (match != null) {
        final value = double.parse(match.group(1)!);
        final unit = match.group(2);
        return unit == 'MB' ? value * 1024 : value;
      }
    } catch (e) {
      // ignore
    }
    return 0;
  }
}

class VideoQualityService {
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 3),
    receiveTimeout: const Duration(seconds: 3),
  ));

  Future<VideoQualityInfo> detectQuality(
    String videoUrl, {
    Map<String, String> headers = const {},
    bool measureSpeed = true,
    CancelToken? cancelToken,
  }) async {
    final token = CancelToken();
    if (cancelToken?.isCancelled == true) return VideoQualityInfo.error();
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) {
        if (!token.isCancelled) token.cancel('Quality probe cancelled');
      }));
    }
    final timeout = Timer(const Duration(seconds: 3), token.cancel);
    final clock = Stopwatch()..start();
    int? firstByte;
    try {
      var url = Uri.parse(videoUrl);
      var quality = '未知';
      for (var depth = 0; depth < 4; depth++) {
        final response = await _dio.getUri<ResponseBody>(
          url,
          cancelToken: token,
          options: Options(responseType: ResponseType.stream, headers: headers),
        );
        final responseType = response.headers.value(Headers.contentTypeHeader) ?? '';
        if (responseType.toLowerCase().contains('text/html') ||
            responseType.toLowerCase().contains('application/json')) {
          await response.data!.stream.listen(null).cancel();
          return VideoQualityInfo.error();
        }

        final bytes = BytesBuilder(copy: false);
        final phase = Stopwatch()..start();
        final uri = response.realUri;
        var playlist = uri.path.toLowerCase().endsWith('.m3u8') ||
            responseType.toLowerCase().contains('mpegurl');
        await for (final chunk in response.data!.stream) {
          if (chunk.isEmpty) continue;
          firstByte ??= clock.elapsedMilliseconds.clamp(1, 9998);
          final remaining = 256 * 1024 - bytes.length;
          bytes.add(chunk.length <= remaining ? chunk : chunk.sublist(0, remaining));
          if (!playlist && bytes.length >= 10) {
            final prefix = utf8.decode(bytes.toBytes().take(32).toList(), allowMalformed: true);
            playlist = prefix.replaceFirst('\uFEFF', '').trimLeft().startsWith('#EXTM3U');
          }
          if (!playlist && !measureSpeed) break;
          // Small sample: probing must stay cheap so it never
          // starves playback on the same CDN.
          if (bytes.length >= 256 * 1024 ||
              !playlist &&
                  (bytes.length >= 96 * 1024 ||
                      bytes.length >= 48 * 1024 &&
                          phase.elapsedMilliseconds >= 250)) {
            break;
          }
        }
        if (bytes.isEmpty) return VideoQualityInfo.error();
        if (playlist) {
          final manifest = utf8.decode(bytes.takeBytes(), allowMalformed: true);
          if (!manifest.trimLeft().startsWith('#EXTM3U')) return VideoQualityInfo.error();
          final detected = _parseM3u8Resolution(manifest);
          if (detected != '未知') quality = detected;
          final media = manifest.split('\n').map((line) => line.trim())
              .where((line) => line.isNotEmpty && !line.startsWith('#')).firstOrNull;
          if (media == null) return VideoQualityInfo.error();
          url = uri.resolve(media);
          continue;
        }
        final speed = bytes.length * 1000 / (1024 * phase.elapsedMilliseconds.clamp(1, 4000));
        return VideoQualityInfo(
          quality: quality,
          loadSpeed: !measureSpeed ? '可连接' : speed >= 1024
              ? '${(speed / 1024).toStringAsFixed(1)} MB/s'
              : '${speed.toStringAsFixed(1)} KB/s',
          pingTime: firstByte!,
        );
      }
      return VideoQualityInfo.error();
    } catch (_) {
      return VideoQualityInfo.error();
    } finally {
      timeout.cancel();
      if (!token.isCancelled) token.cancel('Quality probe completed');
    }
  }

  String _parseM3u8Resolution(String m3u8Content) {
    final matches = RegExp(r'RESOLUTION=(\d+)x(\d+)').allMatches(m3u8Content);
    if (matches.isNotEmpty) {
      int maxWidth = 0;
      for (var match in matches) {
        final width = int.parse(match.group(1)!);
        if (width > maxWidth) maxWidth = width;
      }
      return _getQualityFromWidth(maxWidth);
    }

    final bwMatches = RegExp(r'BANDWIDTH=(\d+)').allMatches(m3u8Content);
    if (bwMatches.isNotEmpty) {
      int maxBw = 0;
      for (var match in bwMatches) {
        final bw = int.parse(match.group(1)!);
        if (bw > maxBw) maxBw = bw;
      }
      return _getQualityFromBandwidth(maxBw);
    }

    return '未知';
  }

  String _getQualityFromWidth(int width) {
    if (width >= 3840) return '4K';
    if (width >= 2560) return '2K';
    if (width >= 1920) return '1080p';
    if (width >= 1280) return '720p';
    if (width >= 854) return '480p';
    return 'SD';
  }

  String _getQualityFromBandwidth(int bandwidth) {
    if (bandwidth >= 8000000) return '1080p';
    if (bandwidth >= 5000000) return '720p';
    if (bandwidth >= 2000000) return '480p';
    return 'SD';
  }
}
