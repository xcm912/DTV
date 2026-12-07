import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'hiker_cenc_mp4.dart';
import 'hiker_http.dart';

class HikerMediaProxy {
  static Future<HttpServer>? _server;
  static final _sessions = <String, _MediaSession>{};
  static final _random = Random.secure();
  static bool matches(Uri uri) => uri.host == '127.0.0.1' && uri.port == 0 && uri.path == '/dtv-hiker-cenc';

  static Future<Uri> open(Uri descriptor, Map<String,String> headers) async {
    final params = descriptor.queryParameters;
    final hex = params['k'] ?? '';
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) throw const FormatException('短剧媒体参数无效');
    final upstream = HikerHttp.url(utf8.decode(base64Url.decode(base64Url.normalize(params['u'] ?? ''))));
    if (upstream == null) throw const FormatException('短剧媒体地址无效');
    return openMp4(upstream, hex, {
      'user-agent': 'com.phoenix.read/73932 (Linux; U; Android 14; zh_CN; tt-ok/3.12.13.20)',
      ...headers,
    });
  }

  static Future<Uri> openMp4(Uri upstream, String hex, Map<String, String> headers, {
    bool Function(Uri)? allowUri,
  }) async {
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) throw const FormatException('短剧媒体参数无效');
    if (allowUri?.call(upstream) == false) throw const FormatException('插件未声明该媒体域名');
    final key = Uint8List.fromList([for (var i=0;i<hex.length;i+=2) int.parse(hex.substring(i,i+2),radix:16)]);
    final session = _MediaSession(upstream, key, headers, allowUri);
    await session.initialize();
    final server = await (_server ??= _start());
    _sessions.removeWhere((_,value)=>DateTime.now().difference(value.used) > const Duration(hours: 1));
    while (_sessions.length >= 8) { _sessions.remove(_sessions.keys.first); }
    final token = base64UrlEncode(List.generate(24,(_)=>_random.nextInt(256))).replaceAll('=', '');
    _sessions[token] = session;
    return Uri.http('127.0.0.1:${server.port}', '/$token/media.mp4');
  }

  static Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request)=>unawaited(_serve(request)));
    return server;
  }

  static Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final parts = request.uri.pathSegments;
      final session = parts.length == 2 && parts.last == 'media.mp4' ? _sessions[parts.first] : null;
      if (session == null) { response.statusCode = 404; return; }
      if (!{'GET','HEAD'}.contains(request.method)) { response.statusCode = 405; return; }
      session.used = DateTime.now();
      final size = session.size;
      var start = 0, end = size - 1;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) {
        final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        if (match == null || match[1]!.isEmpty && match[2]!.isEmpty) {
          response.statusCode = 416; response.headers.set('content-range','bytes */$size'); return;
        }
        if (match[1]!.isEmpty) { start = max(0,size - int.parse(match[2]!)); }
        else {
          start = int.parse(match[1]!);
          if (match[2]!.isNotEmpty) end = min(end,int.parse(match[2]!));
        }
        if (start < 0 || start >= size || end < start) {
          response.statusCode = 416; response.headers.set('content-range','bytes */$size'); return;
        }
        response.statusCode = 206;
        response.headers.set('content-range','bytes $start-$end/$size');
      }
      response.headers.contentType = ContentType('video','mp4');
      response.headers.set('accept-ranges','bytes');
      response.headers.set('cache-control','no-store');
      response.contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      for (var offset=start;offset<=end;) {
        final stop = min(end,offset+512*1024-1);
        final bytes = await session.range(offset,stop);
        response.add(bytes);
        await response.flush();
        offset = stop + 1;
      }
    } catch (_) {
      if (!response.headers.chunkedTransferEncoding && response.contentLength < 0) response.statusCode = 502;
    } finally {
      try { await response.close(); } catch (_) {}
    }
  }
}

class _MediaSession {
  _MediaSession(this.upstream,this.key,this.headers,this.allowUri);
  final Uri upstream;
  final Uint8List key;
  final Map<String,String> headers;
  final bool Function(Uri)? allowUri;
  late int size;
  late HikerCencMp4 mp4;
  late Uint8List _head;
  DateTime used = DateTime.now();

  Future<({Uint8List bytes, int total})> _fetch(int start, int end) =>
      HikerHttp.readRange(upstream, start, end, requestHeaders: headers, allowUri: allowUri);

  Future<void> initialize() async {
    final head = await _fetch(0, 1024*1024-1);
    _head = head.bytes; size = head.total;
    if (size <= 0 || size > 2 * 1024 * 1024 * 1024) throw const FormatException('短剧媒体长度无效');
    var offset = 0;
    while (offset + 8 <= size) {
      final header = offset + 16 <= _head.length
          ? Uint8List.sublistView(_head,offset,offset+16)
          : (await _fetch(offset,min(size-1,offset+15))).bytes;
      var length = HikerCencMp4.u32(header,0);
      if (length == 1) length = HikerCencMp4.u64(header,8);
      if (length == 0) length = size-offset;
      if (length < 8 || offset+length > size) throw const FormatException('短剧媒体结构无效');
      if (HikerCencMp4.tag(header,4) == 'moov') {
        if (length > 4*1024*1024) throw const FormatException('短剧媒体索引过大');
        final data = offset+length <= _head.length ? Uint8List.sublistView(_head,offset,offset+length)
          : (await _fetch(offset,offset+length-1)).bytes;
        mp4 = HikerCencMp4(data,base:offset);
        return;
      }
      offset += length;
    }
    throw const FormatException('短剧媒体没有完整的 MP4 索引');
  }

  Future<Uint8List> range(int start,int end) async {
    final bytes = end < _head.length ? Uint8List.fromList(_head.sublist(start,end+1))
      : (await _fetch(start,end)).bytes;
    if (bytes.length != end-start+1) throw const FormatException('短剧媒体分段不完整');
    return _decrypt(mp4,bytes,start,key);
  }

  static Future<Uint8List> _decrypt(HikerCencMp4 mp4,Uint8List bytes,int offset,Uint8List key) =>
    Isolate.run(() { mp4.decrypt(bytes,offset,key); return bytes; });
}
