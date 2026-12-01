import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../providers/settings_provider.dart';
import 'config_service.dart';
import 'hls_ad_filter.dart';

final adBlockServiceProvider = Provider((ref) {
  final service = AdBlockService(ref);
  return service;
});

class AdBlockService {
  final Ref _ref;
  HttpServer? _server;
  int? _port;
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    validateStatus: (status) => true,
    headers: {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
    },
  ));

  AdBlockService(this._ref);

  Future<void> init() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _port = _server!.port;
      debugPrint('🛡️ AdBlock Proxy Server running on port $_port');
      
      _server!.listen((HttpRequest request) async {
        try {
          if (request.uri.path == '/proxy/index.m3u8' ||
              request.uri.path == '/proxy') {
            await _handleProxyRequest(request);
          } else {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
          }
        } catch (e) {
          debugPrint('❌ Proxy Request Error: $e');
          try {
            request.response.statusCode = HttpStatus.internalServerError;
            await request.response.close();
          } catch (_) {}
        }
      }, onError: (e) => debugPrint('⚠️ Server Listen Error: $e'));
    } catch (e) {
      debugPrint('❌ Failed to start AdBlock Server: $e');
    }
  }

  String getProxyUrl(String originalUrl, {String? referer}) {
    if (_port == null) return originalUrl;
    final encodedUrl = base64Url.encode(utf8.encode(originalUrl));
    String proxyUrl = 'http://127.0.0.1:$_port/proxy/index.m3u8?url=$encodedUrl';
    if (referer != null && referer.isNotEmpty) {
      final encodedReferer = base64Url.encode(utf8.encode(referer));
      proxyUrl += '&referer=$encodedReferer';
    }
    return proxyUrl;
  }

  Future<void> _handleProxyRequest(HttpRequest request) async {
    final encodedUrl = request.uri.queryParameters['url'];
    final encodedReferer = request.uri.queryParameters['referer'];
    
    if (encodedUrl == null) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }

    final String originalUrl = utf8.decode(base64Url.decode(encodedUrl));
    final String? referer = encodedReferer != null ? utf8.decode(base64Url.decode(encodedReferer)) : null;
    final uri = Uri.parse(originalUrl);
    
    try {
      final response = await _dio.get<dynamic>(
        originalUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            if (referer != null) 'Referer': referer,
          },
        ),
      );
      
      final List<int> bytes = response.data ?? [];
      final playlistUri = response.redirects.fold(
        uri,
        (currentUri, redirect) => currentUri.resolveUri(redirect.location),
      );
      request.response.statusCode = response.statusCode ?? HttpStatus.ok;

      // 透传所有源站返回的 headers (排除敏感的)
      response.headers.forEach((name, values) {
        if (name != 'content-length' && name != 'transfer-encoding' && name != 'content-encoding') {
          for (var value in values) {
            request.response.headers.add(name, value);
          }
        }
      });
      
      if (bytes.isEmpty) {
        await request.response.close();
        return;
      }

      final content = utf8.decode(bytes, allowMalformed: true);
      request.response.headers.add('Access-Control-Allow-Origin', '*');

      if (content.contains('#EXTM3U')) {
        request.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8');
        if (content.contains('#EXT-X-STREAM-INF') ||
            content.contains('#EXT-X-I-FRAME-STREAM-INF')) {
          request.response.write(
            _proxyMasterPlaylist(content, playlistUri, referer: referer),
          );
        } else if (content.contains('#EXTINF')) {
          final rules = await _ref.read(hlsAdRulesProvider.future);
          request.response.write(
            filterHlsAds(
              content,
              playlistUri,
              originalUri: uri,
              adKeywords: _ref.read(adBlockKeywordsProvider),
              whitelist: _ref.read(adBlockWhitelistProvider),
              sourceRules: rules,
            ),
          );
        } else {
          request.response.write(content);
        }
      } else {
        request.response.add(bytes);
      }
    } catch (e) {
      debugPrint('❌ AdBlock Proxy Fetch Error: $e URL: $originalUrl');
      try {
        request.response.statusCode = HttpStatus.badGateway;
      } catch (_) {}
    } finally {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  String _proxyMasterPlaylist(String content, Uri baseUri, {String? referer}) {
    String wrap(String url) =>
        url.contains(r'{$') ? url : getProxyUrl(url, referer: referer);
    final result = <String>[];
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('#EXT-X-MEDIA:') ||
          trimmed.startsWith('#EXT-X-I-FRAME-STREAM-INF:')) {
        result.add(rewriteHlsUris(trimmed, baseUri, wrap: wrap));
      } else if (trimmed.startsWith('#')) {
        result.add(rewriteHlsUris(trimmed, baseUri));
      } else {
        result.add(wrap(resolveHlsUrl(baseUri, trimmed)));
      }
    }
    return result.join('\n');
  }

  Future<void> dispose() async {
    await _server?.close(force: true);
    _server = null;
    _port = null;
  }
}
