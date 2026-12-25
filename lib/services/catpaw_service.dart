import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/site.dart';
import 'tvbox_service.dart';

final catPawServiceProvider = Provider((ref) {
  final service = CatPawService(ref);
  ref.onDispose(service.close);
  return service;
});
final catPawSourcesProvider = FutureProvider(
  (ref) => ref.watch(catPawServiceProvider).sources(),
);

class CatPawSource extends TvBoxSource {
  const CatPawSource(
    super.id,
    super.name,
    super.filename,
    super.enabled, [
    this.config = const {},
    this.onlineUrl,
  ]);
  final Map<String, dynamic> config;

  /// Set when added from an online interface URL; enables one-tap
  /// re-download ("更新") from the same address.
  final String? onlineUrl;
  factory CatPawSource.fromJson(Map<String, dynamic> data) => CatPawSource(
    data['id'] as String,
    data['name'] as String,
    data['filename'] as String,
    data['enabled'] as bool,
    Map<String, dynamic>.from(data['config'] as Map? ?? {}),
    data['onlineUrl'] as String?,
  );
  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'config': config,
    if (onlineUrl != null) 'onlineUrl': onlineUrl,
  };
  @override
  CatPawSource copyWith({
    String? name,
    bool? enabled,
    Map<String, dynamic>? config,
    String? onlineUrl,
  }) => CatPawSource(
    id,
    name ?? this.name,
    filename,
    enabled ?? this.enabled,
    config ?? this.config,
    onlineUrl ?? this.onlineUrl,
  );
}

// Reuse the application's established episode/line/header and HTML playback
// decoding. Only source execution and storage differ from TVBox Python.
class CatPawService extends TvBoxService {
  CatPawService(this._catRef) : super(_catRef);
  final Ref _catRef;
  static const maxScriptSize = 4 * 1024 * 1024;
  static bool get supported =>
      !kIsWeb &&
      (Platform.isWindows ||
          Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isLinux ||
          Platform.isMacOS);
  static const _key = 'catpaw_js_sources_v1';
  static const _channel = MethodChannel('dtv/catpaw_node');
  final _http = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 120),
    ),
  );
  Future<void>? _startup;
  Uri? _origin;
  String? _token;
  Process? _process;
  bool _disposed = false;

  Future<Directory> _directory() async => Directory(
    '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}catpaw-sources',
  ).create(recursive: true);
  @override
  Future<List<CatPawSource>> sources() async {
    if (!supported) return [];
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? [])
        .map((raw) => CatPawSource.fromJson(jsonDecode(raw)))
        .toList();
  }

  Future<void> _saveSources(List<CatPawSource> list) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(
      _key,
      list.map((s) => jsonEncode(s.toJson())).toList(),
    )) {
      throw StateError('无法保存猫爪源');
    }
    _catRef.invalidate(catPawSourcesProvider);
  }

  @override
  Future<void> add(
    String filename,
    Uint8List bytes, {
    String? onlineUrl,
  }) async {
    if (!filename.toLowerCase().endsWith('.js') ||
        bytes.isEmpty ||
        bytes.length > maxScriptSize) {
      throw const FormatException('请选择非空且不超过 4 MB 的 .js 文件');
    }
    utf8.decode(bytes); // Reject binary or non-UTF-8 files before execution.
    final list = await sources();
    final id = sha256.convert(bytes).toString();
    if (list.any((s) => s.id == id)) throw const FormatException('这个猫爪源已导入');
    if (list.length >= 100) throw StateError('最多可保存 100 个猫爪源');
    final file = File(
      '${(await _directory()).path}${Platform.pathSeparator}$id.js',
    );
    await file.writeAsBytes(bytes, flush: true);
    try {
      final result = await _request('/validate', {'id': id});
      final meta = result['meta'];
      final name =
          (meta is Map ? meta['name']?.toString() : null) ??
          filename.substring(0, filename.length - 3);
      await _saveSources([
        ...list,
        CatPawSource(id, name, filename, true, const {}, onlineUrl),
      ]);
    } catch (_) {
      await _forget(id);
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  /// Downloads a .js source from an online interface [url] and imports
  /// it exactly like a local file. The URL is remembered so the source
  /// can later be refreshed with [updateOnline].
  @override
  Future<void> addOnline(String url, {String? name}) async {
    final existing = (await sources()).map((s) => s.filename).toSet();
    final downloaded = await downloadOnlineSource(
      url,
      name: name,
      existingFilenames: existing,
    );
    await add(downloaded.filename, downloaded.bytes, onlineUrl: url.trim());
  }

  /// Re-downloads an online source from its remembered URL. Content
  /// identity is the hash, so a changed script becomes a new entry
  /// that inherits name/config/enabled state; the old file is removed.
  Future<void> updateOnline(CatPawSource source) async {
    final url = source.onlineUrl;
    if (url == null || url.isEmpty) {
      throw const FormatException('这个源不是在线添加的，没有可更新的链接');
    }
    final downloaded = await downloadOnlineSource(url);
    final newId = sha256.convert(downloaded.bytes).toString();
    if (newId == source.id) {
      throw const FormatException('已经是最新版本');
    }
    await add(downloaded.filename, downloaded.bytes, onlineUrl: url);
    final list = await sources();
    final fresh = list.where((s) => s.id == newId).firstOrNull;
    if (fresh != null) {
      await _saveSources([
        for (final item in list)
          if (item.id == newId)
            CatPawSource(
              item.id,
              source.name,
              item.filename,
              source.enabled,
              source.config,
              url,
            )
          else
            item,
      ]);
    }
    await remove(source);
  }

  /// Download + validate an online .js source without importing it.
  /// Mirrors the TVBox online import: http(s) only, no credentials in
  /// the URL, redirects capped, size capped while streaming, content
  /// must be UTF-8 text, filename de-duplicated against [existing].
  static Future<({Uint8List bytes, String filename})> downloadOnlineSource(
    String url, {
    String? name,
    Set<String> existingFilenames = const {},
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入有效的 HTTP 或 HTTPS 在线接口链接');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'DTV/1.1 (CatPaw source import)';
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw FormatException('下载失败，服务器返回 HTTP ${response.statusCode}');
      }
      if (response.contentLength > maxScriptSize) {
        await response.drain<void>();
        throw const FormatException('在线源文件超过 4 MB');
      }
      final chunks = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        chunks.addAll(chunk);
        if (chunks.length > maxScriptSize) {
          throw const FormatException('在线源文件超过 4 MB');
        }
      }
      final bytes = Uint8List.fromList(chunks);
      if (bytes.isEmpty) {
        throw const FormatException('下载到的在线源文件是空的');
      }
      try {
        utf8.decode(bytes);
      } on FormatException {
        throw const FormatException('下载到的内容不是 JS 源文件');
      }
      return (
        bytes: bytes,
        filename: onlineFilename(
          uri,
          response.headers,
          name,
          existingFilenames,
        ),
      );
    } on FormatException {
      rethrow;
    } on TimeoutException {
      throw const FormatException('下载在线源超时，请检查链接或网络');
    } on SocketException {
      throw const FormatException('无法连接在线源服务器，请检查链接或网络');
    } finally {
      client.close(force: true);
    }
  }

  @visibleForTesting
  static String onlineFilename(
    Uri uri,
    HttpHeaders? headers,
    String? name,
    Set<String> existing,
  ) {
    String? candidate = name?.trim();
    if (candidate == null || candidate.isEmpty) {
      final disposition = headers?.value('content-disposition');
      final match = disposition == null
          ? null
          : RegExp(
              r"""filename\*?=(?:UTF-8'')?"?([^";]+)"?""",
              caseSensitive: false,
            ).firstMatch(disposition);
      candidate = match?.group(1);
    }
    if (candidate == null || candidate.isEmpty) {
      final segments = uri.pathSegments.where((s) => s.isNotEmpty);
      candidate = segments.isEmpty ? uri.host : segments.last;
    }
    String decoded;
    try {
      decoded = Uri.decodeComponent(candidate);
    } on ArgumentError {
      decoded = candidate;
    }
    var filename = decoded.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_').trim();
    if (!filename.toLowerCase().endsWith('.js')) filename = '$filename.js';
    if (filename == '.js') filename = 'online-source.js';
    if (!existing.contains(filename)) return filename;
    final stem = filename.substring(0, filename.length - 3);
    for (var index = 1; ; index++) {
      final renamed = '$stem ($index).js';
      if (!existing.contains(renamed)) return renamed;
    }
  }

  @override
  Future<void> update(TvBoxSource source) async {
    if (source is! CatPawSource) throw ArgumentError('需要猫爪源');
    if (source.name.trim().isEmpty || source.name.length > 80) {
      throw const FormatException('名称需为 1–80 个字符');
    }
    if (jsonEncode(source.config).length > 65536) {
      throw const FormatException('源配置不能超过 64 KB');
    }
    final list = await sources();
    final old = list.where((s) => s.id == source.id).firstOrNull;
    if (old == null) return;
    await _saveSources([
      for (final item in list)
        if (item.id == source.id)
          source.copyWith(name: source.name.trim())
        else
          item,
    ]);
    if (!source.enabled ||
        jsonEncode(old.config) != jsonEncode(source.config)) {
      await _forget(source.id);
    }
  }

  Future<void> _forget(String id) async {
    if (_origin == null) return;
    try {
      await _request('/forget', {'id': id});
    } catch (_) {}
  }

  @override
  Future<void> remove(TvBoxSource source) async {
    await _saveSources(
      (await sources()).where((s) => s.id != source.id).toList(),
    );
    await _forget(source.id);
    final dir = await _directory();
    for (final suffix in ['.js', '.db.json', '.db.json.tmp']) {
      final file = File(
        '${dir.path}${Platform.pathSeparator}${source.id}$suffix',
      );
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    if (source is! CatPawSource) throw ArgumentError('需要猫爪源');
    if (!source.enabled) throw StateError('此猫爪源已停用');
    final body = switch (operation) {
      'search' => {'wd': args[0], 'page': args.length > 2 ? args[2] : 1},
      'category' => {
        'id': args[0],
        'page': args[1],
        'filters': args.length > 3 ? args[3] : {},
      },
      'detail' => {'id': args[0] is List ? (args[0] as List).first : args[0]},
      'player' => {'flag': args[0], 'id': args[1]},
      _ => <String, dynamic>{},
    };
    return _request('/call', {
      'id': source.id,
      'config': source.config,
      'operation': operation == 'player'
          ? 'play'
          : operation == 'recommend'
          ? 'homeVod'
          : operation,
      'body': body,
    });
  }

  @override
  List<VideoDetail> videos(TvBoxSource source, Map<String, dynamic> response) =>
      [
        for (final video in super.videos(source, response))
          VideoDetail(
            id: video.id,
            title: video.title,
            poster: video.poster,
            playGroups: video.playGroups,
            source: video.source,
            sourceName: video.sourceName,
            year: video.year,
            desc: video.desc,
            typeName: video.typeName,
            isCatPaw: true,
          ),
      ];
  @override
  Future<void> warmUp() async {
    try {
      if ((await sources()).any((s) => s.enabled)) await _ensureStarted();
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _request(
    String route,
    Map<String, dynamic> body,
  ) async {
    await _ensureStarted();
    try {
      final response = await _http.postUri(
        _origin!.resolve(route),
        data: body,
        options: Options(headers: {'x-dtv-token': _token}),
      );
      if (response.data is! Map) throw const FormatException('猫爪源没有返回有效数据');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (error) {
      final data = error.response?.data;
      final message = data is Map ? data['message']?.toString() : null;
      throw FormatException(message ?? '猫爪运行环境连接失败，请重试：${error.message}');
    }
  }

  Future<void> _ensureStarted() async {
    if (_disposed) throw StateError('运行环境已关闭');
    if (!supported) throw UnsupportedError('此设备不支持 Node.js 猫爪源');
    try {
      await (_startup ??= _start());
    } catch (_) {
      _startup = null;
      rethrow;
    }
  }

  Future<void> _start() async {
    final dir = await _directory();
    final bytes = (await rootBundle.load(
      'assets/catpaw/runtime.zip',
    )).buffer.asUint8List();
    final runtime = Directory(
      '${dir.path}${Platform.pathSeparator}runtime-${sha256.convert(bytes).toString().substring(0, 16)}',
    );
    final marker = File('${runtime.path}${Platform.pathSeparator}.complete');
    if (!await marker.exists()) {
      await runtime.create(recursive: true);
      for (final entry in ZipDecoder().decodeBytes(bytes)) {
        if (_disposed) throw StateError('运行环境已关闭');
        final relative = entry.name.replaceAll('\\', '/');
        if (!entry.isFile) continue;
        if (relative.startsWith('/') ||
            relative.contains(':') ||
            relative.split('/').contains('..')) {
          throw const FormatException('运行环境包路径无效');
        }
        final file = File(
          '${runtime.path}${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}',
        );
        await file.parent.create(recursive: true);
        // Flushing thousands of dependency files individually can exceed the
        // Windows startup test budget. Only the completion marker needs a flush.
        await file.writeAsBytes(entry.content as List<int>);
      }
      await marker.writeAsString('complete', flush: true);
    }
    final script = Platform.isIOS ? 'ios_bootstrap.cjs' : 'server.cjs';
    final entrypoint = '${runtime.path}${Platform.pathSeparator}$script';
    final ready = File('${dir.path}${Platform.pathSeparator}node-ready.json');
    // Native Node can start once per process. Reconnect on provider recreation.
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        if (await ready.exists() && await _connectReady(ready)) return;
      } catch (_) {}
    }
    // The iOS plugin clears an old marker when it starts Node in a new process.
    if (!Platform.isIOS && await ready.exists()) await ready.delete();
    final random = Random.secure();
    final token = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final args = [entrypoint, dir.path, ready.path, token];
    if (_disposed) throw StateError('运行环境已关闭');
    int? processExitCode;
    var processErrors = '';
    if (Platform.isAndroid || Platform.isIOS) {
      await _channel.invokeMethod('start', {'args': args});
    } else {
      final bundled = File(
        '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}catpaw${Platform.pathSeparator}${Platform.isWindows ? 'node.exe' : 'node'}',
      );
      final node =
          Platform.environment['DTV_CATPAW_NODE'] ??
          (await bundled.exists() ? bundled.path : 'node');
      final process = await Process.start(
        node,
        args,
        workingDirectory: runtime.path,
      );
      _process = process;
      unawaited(process.stdout.drain<void>());
      process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((
        chunk,
      ) {
        processErrors += chunk;
        if (processErrors.length > 4096) {
          processErrors = processErrors.substring(processErrors.length - 4096);
        }
      });
      unawaited(
        process.exitCode.then((code) {
          processExitCode = code;
          if (identical(_process, process) && _origin != null) {
            _startup = null;
            _origin = null;
          }
        }),
      );
    }
    for (var attempt = 0; attempt < 200; attempt++) {
      if (_disposed) {
        _process?.kill();
        throw StateError('运行环境已关闭');
      }
      if (processExitCode != null) {
        throw StateError(
          'Node.js 启动失败（退出码 $processExitCode）：${processErrors.trim()}',
        );
      }
      if (await ready.exists() && await _connectReady(ready)) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _process?.kill();
    throw StateError('Node.js 启动超时，请检查运行环境是否已打包');
  }

  Future<bool> _connectReady(File file) async {
    final data = jsonDecode(await file.readAsString()) as Map;
    final error = data['error'];
    if (error is String) throw StateError('Node.js 启动失败：$error');
    final origin = Uri.parse(data['origin'] as String);
    if (origin.scheme != 'http' || origin.host != '127.0.0.1') return false;
    final token = data['token'] as String;
    try {
      await _http.getUri(
        origin.resolve('/health'),
        options: Options(
          headers: {'x-dtv-token': token},
          receiveTimeout: const Duration(seconds: 1),
        ),
      );
      _origin = origin;
      _token = token;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void close() {
    if (_disposed) return;
    _disposed = true;
    _process?.kill();
    _http.close(force: true);
    super.close();
  }

  // Tests and other owners of temporary storage must wait for startup writes
  // and the Windows process handle to finish before deleting that storage.
  Future<void> shutdown() async {
    final startup = _startup;
    close();
    try {
      await startup;
    } catch (_) {}
    final process = _process;
    if (process != null) {
      process.kill();
      await process.exitCode;
    }
  }
}
