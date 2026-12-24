import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:serious_python/bridge.dart';
import 'package:serious_python/serious_python.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/site.dart';
import 'live_playback_service.dart';
import '../providers/settings_provider.dart';

final tvBoxServiceProvider = Provider((ref) {
  final service = TvBoxService(ref);
  ref.onDispose(service.close);
  return service;
});

final tvBoxSourcesProvider = FutureProvider(
  (ref) => ref.watch(tvBoxServiceProvider).sources(),
);

class TvBoxSource {
  const TvBoxSource(this.id, this.name, this.filename, this.enabled);

  final String id;
  final String name;
  final String filename;
  final bool enabled;

  factory TvBoxSource.fromJson(Map<String, dynamic> data) => TvBoxSource(
    data['id'] as String,
    data['name'] as String,
    data['filename'] as String,
    data['enabled'] as bool,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'filename': filename,
    'enabled': enabled,
  };

  TvBoxSource copyWith({String? name, bool? enabled}) =>
      TvBoxSource(id, name ?? this.name, filename, enabled ?? this.enabled);
}

typedef TvBoxPlayback = ({Uri url, Map<String, String> headers});

class TvBoxWebPlayback extends FormatException {
  const TvBoxWebPlayback(this.url) : super('站源只返回了网页播放地址');

  final Uri url;
}

class TvBoxService {
  TvBoxService(this._ref);

  final Ref _ref;
  static const _prefsKey = 'tvbox_python_sources_v1';
  static const maxScriptSize = 2 * 1024 * 1024;

  /// Test hook so add/stress tests can run on the Linux CI host.
  @visibleForTesting
  static bool debugForceSupported = false;

  static bool get supported =>
      debugForceSupported ||
      (!kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isWindows));

  final _pending = <int, Completer<Map<String, dynamic>>>{};
  PythonBridge? _bridge;
  Future<void>? _startup;
  Completer<Object?>? _ready;
  int _nextId = 0;
  bool _closed = false;

  /// Serializes source-list mutations. Overlapping adds (manual + QR
  /// submit, double taps) used to read the same stale list and race
  /// their saves; now they queue up instead.
  Future<void> _mutationTail = Future.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final run = _mutationTail.then((_) => action());
    _mutationTail = run.then<void>((_) {}, onError: (_, _) {});
    return run;
  }

  Future<Directory> _directory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(
      '${support.path}${Platform.pathSeparator}tvbox-sources',
    ).create(recursive: true);
  }

  Future<List<TvBoxSource>> sources() async {
    if (!supported) return [];
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_prefsKey) ?? [])
        .map((value) => TvBoxSource.fromJson(jsonDecode(value)))
        .toList();
  }

  Future<void> _save(List<TvBoxSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(
      _prefsKey,
      sources.map((source) => jsonEncode(source.toJson())).toList(),
    )) {
      throw StateError('无法保存站源配置');
    }
    _ref.invalidate(tvBoxSourcesProvider);
  }

  /// Dart-side script validation for imports.
  ///
  /// Adding a source used to round-trip through the embedded CPython
  /// host just to AST-check the file. That meant the first import spun
  /// up the in-process interpreter and every import queued behind
  /// whatever spiders were doing; on Windows a wedged Python host then
  /// made repeated imports hang. The check below mirrors the online
  /// import validation; full syntax/interface errors still surface when
  /// the source is first browsed (Python load), as before for spiders
  /// that pass AST but fail at runtime.
  static void validateScriptBytes(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxScriptSize) {
      throw const FormatException('请选择非空且不超过 2 MB 的 .py 文件');
    }
    if (bytes.contains(0)) {
      throw const FormatException('文件内容不是 Python 源文件');
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('文件内容不是 Python 源文件');
    }
    if (!RegExp(r'class\s+Spider\b').hasMatch(text)) {
      throw const FormatException('文件中没有 TVBox Spider 类');
    }
  }

  Future<void> add(String filename, Uint8List bytes) => _serialized(() async {
    final result = await _addLocked([(filename: filename, bytes: bytes)]);
    if (result.added == 0) {
      throw FormatException(result.errors.first);
    }
  });

  /// Batch import: validates and writes every file, then saves the
  /// source list once. Per-file failures are collected instead of
  /// aborting the whole batch, and no half-written files are kept.
  Future<({int added, List<String> errors})> addMany(
    List<({String filename, Uint8List bytes})> files, {
    void Function(int done, int total)? onProgress,
  }) => _serialized(() => _addLocked(files, onProgress: onProgress));

  Future<({int added, List<String> errors})> _addLocked(
    List<({String filename, Uint8List bytes})> files, {
    void Function(int done, int total)? onProgress,
  }) async {
    final list = await sources();
    final known = list.map((source) => source.id).toSet();
    final directory = await _directory();
    final added = <TvBoxSource>[];
    final errors = <String>[];
    var done = 0;
    for (final entry in files) {
      done++;
      onProgress?.call(done, files.length);
      try {
        if (!entry.filename.toLowerCase().endsWith('.py')) {
          throw const FormatException('请选择 .py 文件');
        }
        validateScriptBytes(entry.bytes);
        final id = sha256.convert(entry.bytes).toString();
        if (known.contains(id)) {
          throw const FormatException('这个站源已导入');
        }
        if (list.length + added.length >= 100) {
          throw StateError('最多可保存 100 个站源');
        }
        final file = File('${directory.path}${Platform.pathSeparator}$id.py');
        await file.writeAsBytes(entry.bytes, flush: true);
        known.add(id);
        final name = entry.filename
            .substring(0, entry.filename.length - 3)
            .trim();
        added.add(
          TvBoxSource(
            id,
            name.isEmpty ? entry.filename : name,
            entry.filename,
            true,
          ),
        );
      } catch (error) {
        errors.add(
          '${entry.filename}：${error is FormatException ? error.message : error}',
        );
      }
    }
    if (added.isNotEmpty) {
      try {
        await _save([...list, ...added]);
      } catch (_) {
        for (final source in added) {
          final file = File(
            '${directory.path}${Platform.pathSeparator}${source.id}.py',
          );
          if (await file.exists()) await file.delete();
        }
        rethrow;
      }
    }
    return (added: added.length, errors: errors);
  }

  /// Downloads a .py source from [url] and imports it exactly like a local
  /// file. [name] optionally overrides the display/file name.
  Future<void> addOnline(String url, {String? name}) async {
    final existing = (await sources()).map((s) => s.filename).toSet();
    final downloaded = await downloadOnlineSource(
      url,
      name: name,
      existingFilenames: existing,
    );
    await add(downloaded.filename, downloaded.bytes);
  }

  /// Download + validate an online .py source without importing it.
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
      throw const FormatException('请输入有效的 HTTP 或 HTTPS 在线源链接');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'DTV/1.1 (TVBox source import)';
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
        throw const FormatException('在线源文件超过 2 MB');
      }
      final chunks = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        chunks.addAll(chunk);
        if (chunks.length > maxScriptSize) {
          throw const FormatException('在线源文件超过 2 MB');
        }
      }
      final bytes = Uint8List.fromList(chunks);
      if (bytes.isEmpty) {
        throw const FormatException('下载到的在线源文件是空的');
      }
      final String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        throw const FormatException('下载到的内容不是 Python 源文件');
      }
      if (!RegExp(r'class\s+Spider\b').hasMatch(text)) {
        throw const FormatException('下载到的内容里没有 TVBox Spider 类');
      }
      final filename = _onlineFilename(
        uri,
        response.headers,
        name,
        existingFilenames,
      );
      return (bytes: bytes, filename: filename);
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

  static String _onlineFilename(
    Uri uri,
    HttpHeaders headers,
    String? name,
    Set<String> existing,
  ) {
    String? candidate = name?.trim();
    if (candidate == null || candidate.isEmpty) {
      final disposition = headers.value('content-disposition');
      final match = disposition == null
          ? null
          : RegExp(
              r'''filename\*?=(?:UTF-8'')?"?([^";]+)"?''',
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
    if (!filename.toLowerCase().endsWith('.py')) filename = '$filename.py';
    if (filename == '.py') filename = 'online-source.py';
    if (!existing.contains(filename)) return filename;
    final stem = filename.substring(0, filename.length - 3);
    for (var index = 1; ; index++) {
      final renamed = '$stem ($index).py';
      if (!existing.contains(renamed)) return renamed;
    }
  }

  Future<void> update(TvBoxSource source) =>
      _serialized(() => _updateLocked(source));

  Future<void> _updateLocked(TvBoxSource source) async {
    final name = source.name.trim();
    if (name.isEmpty || name.length > 80) {
      throw const FormatException('站源名称需为 1–80 个字符');
    }
    final list = await sources();
    if (!list.any((item) => item.id == source.id)) return;
    await _save([
      for (final item in list)
        if (item.id == source.id) source.copyWith(name: name) else item,
    ]);
  }

  Future<void> remove(TvBoxSource source) =>
      _serialized(() => _removeLocked(source));

  Future<void> _removeLocked(TvBoxSource source) async {
    final list = await sources();
    await _save(list.where((item) => item.id != source.id).toList());
    final directory = await _directory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}${source.id}.py',
    );
    if (await file.exists()) await file.delete();
    if (_bridge != null) {
      unawaited(
        _call('forget', source.id).then<void>((_) {}, onError: (_, _) {}),
      );
    }
  }

  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) {
    if (!source.enabled) throw StateError('此站源已停用');
    return _call(operation, source.id, args);
  }

  Future<List<VideoDetail>> search(TvBoxSource source, String query) async {
    final response = await browse(source, 'search', [query, false]);
    return videos(source, response);
  }

  Future<void> warmUp() async {
    try {
      if ((await sources()).any((source) => source.enabled)) {
        await _ensureStarted();
      }
    } catch (_) {
      // A direct search or browse can still retry after a warm-up failure.
    }
  }

  Future<VideoDetail> detail(TvBoxSource source, VideoDetail video) async {
    final response = await browse(source, 'detail', [
      [video.id],
    ]);
    final details = videos(source, response);
    final detail =
        details.where((item) => item.id == video.id).firstOrNull ??
        (details.length == 1 ? details.single : null);
    if (detail == null ||
        detail.playGroups.isEmpty && video.playGroups.isNotEmpty) {
      return video;
    }
    return detail;
  }

  List<VideoDetail> videos(TvBoxSource source, Map<String, dynamic> response) {
    final rows = response['list'];
    if (rows is! List) return [];
    final restricted = _ref.read(teenageModeProvider);
    final keywords = restricted
        ? _ref.read(filteredKeywordsProvider)
        : const <String>[];
    final videos = <VideoDetail>[];
    for (final row in rows.whereType<Map>()) {
      final id = row['vod_id']?.toString().trim() ?? '';
      final title = row['vod_name']?.toString().trim() ?? '';
      final type = row['type_name']?.toString() ?? '';
      if (id.isEmpty ||
          title.isEmpty ||
          keywords.any(
            (key) => '$title$type${source.name}'.toLowerCase().contains(
              key.toLowerCase(),
            ),
          )) {
        continue;
      }
      final names = (row['vod_play_from'] ?? '').toString().split(r'$$$');
      final streams = (row['vod_play_url'] ?? '').toString().split(r'$$$');
      final groups = <PlayGroup>[];
      for (var index = 0; index < streams.length; index++) {
        final urls = <String>[];
        final titles = <String>[];
        for (final item in streams[index].split('#')) {
          final divider = item.indexOf(r'$');
          final url = item.substring(divider + 1).trim();
          if (url.isEmpty) continue;
          urls.add(url);
          titles.add(divider == -1 ? '正片' : item.substring(0, divider).trim());
        }
        if (urls.isNotEmpty) {
          groups.add(
            PlayGroup(
              name: index < names.length ? names[index] : '',
              urls: urls,
              titles: titles,
            ),
          );
        }
      }
      videos.add(
        VideoDetail(
          id: id,
          title: title,
          poster: row['vod_pic']?.toString() ?? '',
          playGroups: groups,
          source: source.id,
          sourceName: source.name,
          year: row['vod_year']?.toString(),
          typeName: type,
          desc: row['vod_content']
              ?.toString()
              .replaceAll(RegExp(r'<[^>]*>'), '')
              .trim(),
          isTvBox: true,
        ),
      );
    }
    return videos;
  }

  Future<TvBoxPlayback> resolve(
    TvBoxSource source,
    String flag,
    String id,
  ) async {
    try {
      return await _decodePlayback(await _playerResult(source, flag, id), id);
    } on FormatException catch (error) {
      if (error is TvBoxWebPlayback) rethrow;
      final direct = _mediaAddress(id);
      if (direct == null || !_isMedia(direct, '')) rethrow;
      return (url: direct, headers: const <String, String>{});
    }
  }

  Future<TvBoxPlayback?> resolveAlternative(
    TvBoxSource source,
    String flag,
    String id,
    Uri failedUrl,
  ) async {
    try {
      final same = await browse(source, 'player', [flag, id, <String>[]]);
      return await _decodePlayback(same, id, exclude: failedUrl);
    } on FormatException {
      // The original response may contain only the failed URL.
    }
    // A station may issue a new signed address even for the same quality.
    for (final alternative in _alternativeIds(id)) {
      try {
        final result = await browse(source, 'player', [
          flag,
          alternative,
          <String>[],
        ]);
        if (_playbackValues(result).isEmpty) continue;
        final playback = await _decodePlayback(
          result,
          alternative,
          exclude: failedUrl,
        );
        if (playback.url != failedUrl) return playback;
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  Future<TvBoxPlayback> _decodePlayback(
    Map<String, dynamic> data,
    String id, {
    Uri? exclude,
  }) async {
    final format = (data['format'] ?? data['type'])?.toString() ?? '';
    final raw = data['header'] ?? data['headers'];
    Object? decoded = raw;
    if (raw is String && raw.isNotEmpty) {
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        decoded = null;
      }
    }
    final headers = <String, String>{};
    if (decoded is Map) {
      for (final entry in decoded.entries.take(50)) {
        final name = entry.key.toString().toLowerCase();
        final value = entry.value.toString();
        if (RegExp(r'^[a-z0-9_-]+$').hasMatch(name) &&
            ![
              'host',
              'content-length',
              'transfer-encoding',
              'connection',
            ].contains(name) &&
            value.length <= 8192 &&
            !value.contains(RegExp(r'[\r\n]'))) {
          headers[name] = value;
        }
      }
    }
    final candidates = _playbackValues(data).toSet();
    final directId = _mediaAddress(id);
    if (candidates.isEmpty && directId != null && _isMedia(directId, '')) {
      candidates.add(directId);
    }
    Uri? page;
    for (final url in candidates) {
      if (url == exclude) continue;
      if (_isMedia(url, format) ||
          (!_needsParsing(data['parse']) &&
              !_needsParsing(data['jx']) &&
              !_webPage.hasMatch(url.path))) {
        return (url: url, headers: headers);
      }
      page ??= url;
      final playback = await _ref
          .read(livePlaybackServiceProvider)
          .resolve(url, headers);
      if (playback.format != LiveMediaFormat.unknown ||
          _isMedia(playback.uri, '')) {
        return (url: playback.uri, headers: headers);
      }
    }
    if (page != null) throw TvBoxWebPlayback(page);
    final message = (data['msg'] ?? data['message'])?.toString().trim();
    throw FormatException(
      message == null || message.isEmpty
          ? '站源未返回媒体地址，请重试或切换线路'
          : message.substring(0, message.length.clamp(0, 200)),
    );
  }

  Future<Map<String, dynamic>> _playerResult(
    TvBoxSource source,
    String flag,
    String id,
  ) async {
    Future<Map<String, dynamic>> request(String episode) =>
        browse(source, 'player', [flag, episode, <String>[]]);

    final original = await request(id);
    if (_playbackValues(original).isNotEmpty) {
      return original;
    }
    // Some spiders choose only the highest of the resolutions attached to an
    // episode ID. Retry the other advertised values with the same episode data.
    for (final alternative in _alternativeIds(id)) {
      try {
        final result = await request(alternative);
        if (_playbackValues(result).isNotEmpty) return result;
      } on FormatException {
        continue;
      }
    }
    return original;
  }

  static final _resolutionId = RegExp(
    r'^([^|\s]+=\S*?)\|\|(\d{1,5}(?:@\d{1,5})+)$',
  );

  static Iterable<String> _alternativeIds(String id) {
    final match = _resolutionId.firstMatch(id);
    if (match == null) return const [];
    final resolutions = match.group(2)!.split('@').toSet().toList()
      ..sort((a, b) => int.parse(b).compareTo(int.parse(a)));
    return resolutions
        .skip(1)
        .take(2)
        .map((resolution) => '${match.group(1)}||$resolution');
  }

  static Iterable<Uri> _mediaCandidates(Object? value) sync* {
    if (value is List) {
      for (final entry in value.take(24).where((entry) => entry is! List)) {
        yield* _mediaCandidates(entry);
      }
    } else if (_mediaAddress(value is Map ? value['url'] : value)
        case final uri?) {
      yield uri;
    }
  }

  static Iterable<Uri> _playbackValues(Map<String, dynamic> data) sync* {
    yield* _mediaCandidates(data['url']);
    yield* _mediaCandidates(data['urls']);
    yield* _mediaCandidates(data['playUrl']).where((uri) => _isMedia(uri, ''));
  }

  static bool _needsParsing(Object? value) =>
      value == 1 || value == '1' || value == true || value == 'true';

  static final _webPage = RegExp(r'\.s?html?$', caseSensitive: false);

  static bool _isMedia(Uri uri, String format) =>
      LivePlaybackService.format(uri, format) != LiveMediaFormat.unknown ||
      RegExp(
        r'\.(m3u|mkv|webm|mpd|ts|avi)$',
        caseSensitive: false,
      ).hasMatch(uri.path);

  static Uri? _mediaAddress(Object? raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    return uri != null &&
            const {'http', 'https'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Future<void> _start() async {
    final root = await _directory();
    if (_closed) throw StateError('TVBox 站源已关闭');
    final bridge = PythonBridge();
    _bridge = bridge;
    final ready = Completer<Object?>();
    _ready = ready;
    bridge.messages.listen((bytes) {
      if (identical(bridge, _bridge)) _receive(bytes);
    });
    try {
      final app = await SeriousPython.prepareApp();
      final entry = '$app${Platform.pathSeparator}main.py';
      if (!await File(entry).exists()) {
        throw const FormatException('安装包缺少 TVBox 运行组件');
      }
      if (_closed) throw StateError('TVBox 站源已关闭');
      final error = await SeriousPython.runProgram(
        entry,
        environmentVariables: {
          'DTV_TVBOX_PORT': '${bridge.port}',
          'DTV_TVBOX_SOURCES': root.path,
        },
      );
      if (error != null) throw FormatException('TVBox 运行环境启动失败：$error');
      final failure = await ready.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () =>
            throw const FormatException('TVBox 运行环境启动超时，请重启 DTV 后重试'),
      );
      if (failure != null) throw failure;
    } catch (error) {
      if (identical(_bridge, bridge)) _stop(error);
      rethrow;
    } finally {
      if (identical(_ready, ready)) _ready = null;
    }
  }

  Future<Map<String, dynamic>> _call(
    String operation,
    String source, [
    List<dynamic> args = const [],
  ]) async {
    await _ensureStarted();
    return _send(operation, source, args);
  }

  Future<void> _ensureStarted() async {
    if (_closed || !supported) throw StateError('当前平台无法运行 TVBox 站源');
    final startup = _startup ??= _start();
    try {
      await startup;
    } catch (_) {
      if (identical(_startup, startup)) _startup = null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _send(
    String operation,
    String source,
    List<dynamic> args,
  ) async {
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    // Install timeout/error handling before waiting for the native dispatcher.
    final reply = completer.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () => throw const FormatException('站源响应超时，请稍后重试'),
    );
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'id': id,
          'operation': operation,
          'source': source,
          'args': args,
        }),
      ),
    );
    try {
      if (!(_bridge?.send(bytes) ?? false)) {
        _stop(const FormatException('TVBox 运行环境已断开，请重试'));
      }
      return await reply;
    } finally {
      _pending.remove(id);
    }
  }

  void _receive(Uint8List bytes) {
    final response = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final ready = _ready;
    if (response['ready'] == true) {
      if (ready != null && !ready.isCompleted) ready.complete();
      return;
    }
    if (response['runtimeError'] case final String error) {
      _stop(FormatException('TVBox 运行环境出错：$error'));
      return;
    }
    final pending = _pending.remove(response['id']);
    if (pending == null) return;
    if (response['error'] case final String error) {
      pending.completeError(FormatException(error));
    } else {
      pending.complete(response['result'] as Map<String, dynamic>);
    }
  }

  void _stop(Object error) {
    _startup = null;
    final ready = _ready;
    if (ready != null && !ready.isCompleted) ready.complete(error);
    _bridge?.close();
    _bridge = null;
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
  }

  void close() {
    _closed = true;
    if (_bridge == null) return;
    _stop(StateError('TVBox 站源已关闭'));
  }
}
