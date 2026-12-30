import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

/// Natural filename order: digit runs compare numerically, so
/// 第2集 sorts before 第10集 (plain lexicographic put 10 first,
/// which also broke same-folder auto-next order). Pure.
int naturalCompare(String a, String b) {
  final left = a.toLowerCase();
  final right = b.toLowerCase();
  var i = 0, j = 0;
  bool digit(String s, int at) =>
      at < s.length && s.codeUnitAt(at) >= 0x30 && s.codeUnitAt(at) <= 0x39;
  while (i < left.length && j < right.length) {
    if (digit(left, i) && digit(right, j)) {
      var iEnd = i, jEnd = j;
      while (digit(left, iEnd)) {
        iEnd++;
      }
      while (digit(right, jEnd)) {
        jEnd++;
      }
      final ln = left.substring(i, iEnd).replaceFirst(RegExp(r'^0+'), '');
      final rn = right.substring(j, jEnd).replaceFirst(RegExp(r'^0+'), '');
      if (ln.length != rn.length) return ln.length.compareTo(rn.length);
      final byDigits = ln.compareTo(rn);
      if (byDigits != 0) return byDigits;
      i = iEnd;
      j = jEnd;
    } else {
      final byChar = left[i].compareTo(right[j]);
      if (byChar != 0) return byChar;
      i++;
      j++;
    }
  }
  return (left.length - i).compareTo(right.length - j);
}

/// WebDAV / Emby media servers (Jason 1.1.38 增强功能).
///
/// Credentials live only in local SharedPreferences (same store as
/// every other DTV config), are masked in the UI, and are never
/// logged or sent anywhere except the user's own server.

class MediaServer {
  const MediaServer({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.username,
    required this.password,
    this.enabled = true,
    this.host = '',
    this.useHttps = false,
    this.port,
    this.path = '/',
    this.userAgent = '',
  });

  final String id;
  final String name;

  /// Assembled from the split form fields (host/https/port/path);
  /// kept as the single address every client code path consumes.
  final String baseUrl;
  final String username;
  final String password;
  final bool enabled;

  /// Split form fields (Jason 截图式添加表单). Empty on servers
  /// saved by 1.1.38; [formFields] derives them from [baseUrl].
  final String host;
  final bool useHttps;
  final int? port;
  final String path;
  final String userAgent;

  /// Fields for the edit form, deriving from [baseUrl] when this
  /// server was saved before split fields existed.
  ({String host, bool useHttps, int? port, String path}) get formFields =>
      host.isNotEmpty
      ? (host: host, useHttps: useHttps, port: port, path: path)
      : splitUrl(baseUrl);

  /// Assemble the base URL from split fields. Port omitted when
  /// null or the scheme default; path normalized to a leading /
  /// with no trailing / (root becomes empty).
  static String buildBaseUrl({
    required String host,
    required bool useHttps,
    int? port,
    String path = '/',
  }) {
    var cleanHost = host.trim();
    // Tolerate a pasted full URL in the host field.
    if (cleanHost.contains('://')) {
      final parts = splitUrl(cleanHost);
      return buildBaseUrl(
        host: parts.host,
        useHttps: useHttps || parts.useHttps,
        port: port ?? parts.port,
        path: path == '/' || path.isEmpty ? parts.path : path,
      );
    }
    cleanHost = cleanHost.split('/').first;
    final scheme = useHttps ? 'https' : 'http';
    final defaultPort = useHttps ? 443 : 80;
    final portPart = port == null || port == defaultPort ? '' : ':$port';
    var cleanPath = path.trim();
    if (cleanPath.isNotEmpty && !cleanPath.startsWith('/')) {
      cleanPath = '/$cleanPath';
    }
    while (cleanPath.endsWith('/')) {
      cleanPath = cleanPath.substring(0, cleanPath.length - 1);
    }
    return '$scheme://$cleanHost$portPart$cleanPath';
  }

  /// Split a full URL (or bare host[:port][/path]) into form fields.
  static ({String host, bool useHttps, int? port, String path}) splitUrl(
    String raw,
  ) {
    var text = raw.trim();
    if (text.isEmpty) return (host: '', useHttps: false, port: null, path: '/');
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) {
      return (host: raw.trim(), useHttps: false, port: null, path: '/');
    }
    final useHttps = uri.scheme == 'https';
    final defaultPort = useHttps ? 443 : 80;
    return (
      host: uri.host,
      useHttps: useHttps,
      port: uri.hasPort && uri.port != defaultPort ? uri.port : null,
      path: uri.path.isEmpty ? '/' : uri.path,
    );
  }

  MediaServer copyWith({
    String? name,
    String? baseUrl,
    String? username,
    String? password,
    bool? enabled,
    String? host,
    bool? useHttps,
    int? port,
    bool clearPort = false,
    String? path,
    String? userAgent,
  }) => MediaServer(
    id: id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    username: username ?? this.username,
    password: password ?? this.password,
    enabled: enabled ?? this.enabled,
    host: host ?? this.host,
    useHttps: useHttps ?? this.useHttps,
    port: clearPort ? null : port ?? this.port,
    path: path ?? this.path,
    userAgent: userAgent ?? this.userAgent,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'username': username,
    'password': password,
    'enabled': enabled,
    'host': host,
    'useHttps': useHttps,
    'port': port,
    'path': path,
    'userAgent': userAgent,
  };

  factory MediaServer.fromJson(Map<String, dynamic> json) => MediaServer(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    baseUrl: json['baseUrl'] as String? ?? '',
    username: json['username'] as String? ?? '',
    password: json['password'] as String? ?? '',
    enabled: json['enabled'] as bool? ?? true,
    host: json['host'] as String? ?? '',
    useHttps: json['useHttps'] as bool? ?? false,
    port: json['port'] as int?,
    path: json['path'] as String? ?? '/',
    userAgent: json['userAgent'] as String? ?? '',
  );

  /// Normalized base URI (scheme added when missing, no trailing /).
  Uri get baseUri {
    var raw = baseUrl.trim();
    if (!raw.contains('://')) raw = 'http://$raw';
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    return Uri.parse(raw);
  }

  String get basicAuth =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';
}

abstract class MediaServerStore {
  MediaServerStore(this._ref, this._key);
  final Ref _ref;
  final String _key;

  Future<List<MediaServer>> servers() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? const [])
        .map((raw) => MediaServer.fromJson(jsonDecode(raw)))
        .toList();
  }

  Future<void> _save(List<MediaServer> list) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(
      _key,
      list.map((s) => jsonEncode(s.toJson())).toList(),
    )) {
      throw StateError('无法保存服务器配置');
    }
    _ref.invalidate(serversProvider);
  }

  FutureProvider<List<MediaServer>> get serversProvider;

  Future<MediaServer> add(MediaServer draft) async {
    final server = MediaServer(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: draft.name.trim().isEmpty
          ? draft.formFields.host
          : draft.name.trim(),
      baseUrl: draft.baseUrl.trim(),
      username: draft.username.trim(),
      password: draft.password,
      enabled: draft.enabled,
      host: draft.host,
      useHttps: draft.useHttps,
      port: draft.port,
      path: draft.path,
      userAgent: draft.userAgent,
    );
    await _save([...await servers(), server]);
    return server;
  }

  Future<void> update(MediaServer server) async {
    final list = await servers();
    await _save([
      for (final item in list) item.id == server.id ? server : item,
    ]);
  }

  Future<void> remove(String id) async {
    await _save((await servers()).where((s) => s.id != id).toList());
  }
}

class WebDavStore extends MediaServerStore {
  WebDavStore(Ref ref) : super(ref, 'webdav_servers_v1');
  @override
  FutureProvider<List<MediaServer>> get serversProvider =>
      webDavServersProvider;
}

class EmbyStore extends MediaServerStore {
  EmbyStore(Ref ref) : super(ref, 'emby_servers_v1');
  @override
  FutureProvider<List<MediaServer>> get serversProvider => embyServersProvider;
}

final webDavStoreProvider = Provider((ref) => WebDavStore(ref));
final embyStoreProvider = Provider((ref) => EmbyStore(ref));
final webDavServersProvider = FutureProvider(
  (ref) => ref.watch(webDavStoreProvider).servers(),
);
final embyServersProvider = FutureProvider(
  (ref) => ref.watch(embyStoreProvider).servers(),
);

// ---------------------------------------------------------------- WebDAV

enum DavKind { directory, video, audio, image, other }

/// Audio file extensions recognised in WebDAV listings (Jason
/// 1.1.50: flac/mp3/m4a and friends must all show as music).
/// Playback support per kernel is decided in the audio player:
/// MPV plays all of these; ExoPlayer / AVFoundation cover the
/// common ones and exotic formats route to MPV there.
const davAudioExtensions = {
  'mp3',
  'flac',
  'm4a',
  'm4b',
  'm4p',
  'aac',
  'wav',
  'wave',
  'ogg',
  'oga',
  'opus',
  'ape',
  'wma',
  'aiff',
  'aif',
  'aifc',
  'caf',
  'amr',
  'awb',
  'ac3',
  'eac3',
  'dts',
  'mka',
  'mid',
  'midi',
  'ra',
  'ram',
  'shn',
  'tta',
  'wv',
  'dsf',
  'dff',
  'alac',
  'mp2',
  'mp1',
  'gsm',
};

/// Lowercase extension of a file name, '' when there is none.
/// Trailing spaces/dots (some drives store `song.flac `) and a
/// query/fragment tail on an href must not hide the extension.
String davFileExtension(String name) {
  var cleaned = name.trim();
  final cut = cleaned.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) cleaned = cleaned.substring(0, cut);
  cleaned = cleaned.replaceAll(RegExp(r'[\s.]+$'), '');
  final dot = cleaned.lastIndexOf('.');
  if (dot <= 0 || dot == cleaned.length - 1) return '';
  return cleaned.substring(dot + 1).trim().toLowerCase();
}

/// Filter one folder's entries by file name (Jason 1.1.60:
/// search inside the current WebDAV folder). Case-insensitive,
/// whitespace-trimmed; an empty query returns everything. The
/// folder list is a single Depth:1 PROPFIND, so this filters
/// the complete folder, never a partial page.
List<DavEntry> filterDavEntries(List<DavEntry> entries, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return entries;
  return entries
      .where((entry) => entry.name.toLowerCase().contains(needle))
      .toList();
}

class DavEntry {
  const DavEntry({
    required this.name,
    required this.href,
    required this.isDirectory,
    this.size,
    this.contentType,
  });
  final String name;

  /// Absolute URL of the entry.
  final String href;
  final bool isDirectory;
  final int? size;
  final String? contentType;

  DavKind get kind {
    if (isDirectory) return DavKind.directory;
    final type = (contentType ?? '').toLowerCase();
    // Extension from the display name, falling back to the href
    // tail when the server's displayname drops it.
    var ext = davFileExtension(name);
    if (ext.isEmpty) {
      final segment = Uri.tryParse(href)?.pathSegments.lastOrNull ?? '';
      ext = davFileExtension(segment);
    }
    const video = {
      'mp4',
      'mkv',
      'avi',
      'mov',
      'wmv',
      'flv',
      'webm',
      'ts',
      'm4v',
      'mpg',
      'mpeg',
      'rmvb',
    };
    const image = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'};
    // Audio wins over a conflicting video signal (1.1.51): Jason's
    // a139 failure page showed an audio/flac stream opened in the
    // video player — the listing's video type/extension was
    // checked first, so a track the server labels audio (or a
    // .flac name with a video content type) never reached the
    // bottom audio bar. Music must always go to the audio bar.
    if (type.startsWith('audio/') || davAudioExtensions.contains(ext)) {
      return DavKind.audio;
    }
    if (type.startsWith('video/') || video.contains(ext)) return DavKind.video;
    if (type.startsWith('image/') || image.contains(ext)) return DavKind.image;
    return DavKind.other;
  }
}

class WebDavClient {
  WebDavClient(this.server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final MediaServer server;
  final Dio _dio;

  Map<String, String> get authHeaders => {
    'Authorization': server.basicAuth,
    if (server.userAgent.trim().isNotEmpty)
      'User-Agent': server.userAgent.trim(),
  };

  /// PROPFIND Depth:1 listing of [url] (defaults to the server root).
  Future<List<DavEntry>> list([String? url]) async {
    final target = url ?? server.baseUri.toString();
    final response = await _dio.request<String>(
      target,
      options: Options(
        method: 'PROPFIND',
        responseType: ResponseType.plain,
        headers: {...authHeaders, 'Depth': '1', 'Content-Type': 'text/xml'},
        validateStatus: (status) => status != null && status < 400,
      ),
      data:
          '<?xml version="1.0"?><propfind xmlns="DAV:"><prop>'
          '<displayname/><resourcetype/><getcontentlength/>'
          '<getcontenttype/></prop></propfind>',
    );
    return parsePropfind(response.data ?? '', Uri.parse(target));
  }

  /// Verify credentials by listing the root.
  Future<void> testConnection() => list();

  static List<DavEntry> parsePropfind(String xml, Uri requestUri) {
    final document = XmlDocument.parse(xml);
    final entries = <DavEntry>[];
    for (final response in document.findAllElements(
      'response',
      namespace: '*',
    )) {
      String? text(String local) => response
          .findAllElements(local, namespace: '*')
          .firstOrNull
          ?.innerText
          .trim();
      final href = text('href');
      if (href == null || href.isEmpty) continue;
      final absolute = requestUri.resolve(href);
      // Skip the collection itself.
      if (_samePath(absolute, requestUri)) continue;
      final isDirectory = response
          .findAllElements('collection', namespace: '*')
          .isNotEmpty;
      var name = text('displayname') ?? '';
      if (name.isEmpty || _looksPercentEncoded(name)) {
        // Some servers (e.g. AList/OpenList) percent-encode displayname
        // itself, so it renders as %E5%89%A7... instead of Chinese. The
        // href's last path segment is the real file name and Uri already
        // percent-decodes pathSegments; prefer it for display while the
        // href itself stays encoded for navigation/playback requests.
        final segment =
            absolute.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
        name = segment.isNotEmpty
            ? _decodeIfEncoded(segment)
            : _decodeIfEncoded(name);
      }
      entries.add(
        DavEntry(
          name: name,
          href: absolute.toString(),
          isDirectory: isDirectory,
          size: int.tryParse(text('getcontentlength') ?? ''),
          contentType: text('getcontenttype'),
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return naturalCompare(a.name, b.name);
    });
    return entries;
  }

  static final _percentEncoded = RegExp(r'%[0-9A-Fa-f]{2}');

  static bool _looksPercentEncoded(String value) =>
      _percentEncoded.hasMatch(value);

  /// Percent-decode [value] when it still carries encoded UTF-8 bytes
  /// (e.g. a double-encoded href segment); leave plain names untouched.
  /// ASCII-only sequences such as a literal %20 in a real file name are
  /// not decoded. Invalid encoding keeps the original text.
  static String _decodeIfEncoded(String value) {
    if (!RegExp(r'%[c-fC-F][0-9A-Fa-f]').hasMatch(value)) return value;
    try {
      return Uri.decodeComponent(value);
    } on ArgumentError {
      return value;
    }
  }

  static bool _samePath(Uri a, Uri b) {
    String norm(Uri u) => u.path.endsWith('/') ? u.path : '${u.path}/';
    return a.host == b.host && norm(a) == norm(b);
  }
}

// ------------------------------------------------------------------ Emby

class EmbyItem {
  const EmbyItem({
    required this.id,
    required this.name,
    required this.type,
    this.overview,
    this.productionYear,
    this.imageUrl,
    this.indexNumber,
    this.parentIndexNumber,
    this.runTimeTicks,
    this.seriesId,
    this.seasonId,
  });
  final String id;
  final String name;

  /// Movie / Series / Season / Episode / CollectionFolder / ...
  final String type;
  final String? overview;
  final int? productionYear;
  final String? imageUrl;
  final int? indexNumber;
  final int? parentIndexNumber;
  final int? runTimeTicks;

  /// Parent series/season ids (episodes/seasons), so a favorited
  /// episode can reopen with its whole season as the queue.
  final String? seriesId;
  final String? seasonId;

  bool get isFolder => const {
    'CollectionFolder',
    'Folder',
    'Series',
    'Season',
    'BoxSet',
  }.contains(type);
  bool get isPlayable =>
      const {'Movie', 'Episode', 'Video', 'Audio'}.contains(type);
}

class EmbyClient {
  EmbyClient(this.server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final MediaServer server;
  final Dio _dio;
  String? _token;
  String? _userId;

  String get _base => server.baseUri.toString();

  Map<String, String> get _authHeaders => {
    if (server.userAgent.trim().isNotEmpty)
      'User-Agent': server.userAgent.trim(),
    'X-Emby-Authorization':
        'MediaBrowser Client="DTV", Device="DTV", DeviceId="dtv-app", Version="1.1.39"',
    if (_token != null) 'X-Emby-Token': _token!,
  };

  Map<String, String> get playbackHeaders => {
    if (_token != null) 'X-Emby-Token': _token!,
    if (server.userAgent.trim().isNotEmpty)
      'User-Agent': server.userAgent.trim(),
  };

  Future<void> login() async {
    final response = await _dio.post<Map<String, dynamic>>(
      '$_base/Users/AuthenticateByName',
      data: {'Username': server.username, 'Pw': server.password},
      options: Options(headers: _authHeaders),
    );
    final data = response.data!;
    _token = data['AccessToken'] as String?;
    _userId = (data['User'] as Map?)?['Id'] as String?;
    if (_token == null || _userId == null) {
      throw const FormatException('Emby 登录失败：服务器未返回令牌');
    }
  }

  Future<void> _ensureLogin() async {
    if (_token == null) await login();
  }

  Future<List<EmbyItem>> views() async {
    await _ensureLogin();
    final response = await _dio.get<Map<String, dynamic>>(
      '$_base/Users/$_userId/Views',
      options: Options(headers: _authHeaders),
    );
    return _items(response.data);
  }

  Future<List<EmbyItem>> children(String parentId) async {
    await _ensureLogin();
    final response = await _dio.get<Map<String, dynamic>>(
      '$_base/Users/$_userId/Items',
      queryParameters: {
        'ParentId': parentId,
        'SortBy': 'SortName',
        'SortOrder': 'Ascending',
        'Fields': 'Overview',
      },
      options: Options(headers: _authHeaders),
    );
    return _items(response.data);
  }

  Future<List<EmbyItem>> seasons(String seriesId) async {
    await _ensureLogin();
    final response = await _dio.get<Map<String, dynamic>>(
      '$_base/Shows/$seriesId/Seasons',
      queryParameters: {'UserId': _userId},
      options: Options(headers: _authHeaders),
    );
    return _items(response.data);
  }

  Future<List<EmbyItem>> episodes(String seriesId, String seasonId) async {
    await _ensureLogin();
    final response = await _dio.get<Map<String, dynamic>>(
      '$_base/Shows/$seriesId/Episodes',
      queryParameters: {
        'SeasonId': seasonId,
        'UserId': _userId,
        'Fields': 'Overview',
      },
      options: Options(headers: _authHeaders),
    );
    return _items(response.data);
  }

  Future<List<EmbyItem>> search(String term) async {
    await _ensureLogin();
    final response = await _dio.get<Map<String, dynamic>>(
      '$_base/Users/$_userId/Items',
      queryParameters: {
        'SearchTerm': term,
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Series,Episode',
        'Fields': 'Overview',
        'Limit': 100,
      },
      options: Options(headers: _authHeaders),
    );
    return _items(response.data);
  }

  /// Direct-play URL when the server offers it, else its transcode
  /// (HLS) URL; falls back to the static stream endpoint.
  Future<String> playbackUrl(EmbyItem item) async {
    await _ensureLogin();
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$_base/Items/${item.id}/PlaybackInfo',
        queryParameters: {'UserId': _userId},
        data: {
          'DeviceProfile': {
            'MaxStreamingBitrate': 120000000,
            'DirectPlayProfiles': [
              {'Type': 'Video'},
              {'Type': 'Audio'},
            ],
            'TranscodingProfiles': [
              {
                'Type': 'Video',
                'Protocol': 'hls',
                'Container': 'ts',
                'VideoCodec': 'h264',
                'AudioCodec': 'aac',
              },
            ],
          },
        },
        options: Options(headers: _authHeaders),
      );
      final sources = (response.data?['MediaSources'] as List?) ?? const [];
      for (final raw in sources) {
        final source = Map<String, dynamic>.from(raw as Map);
        if (source['SupportsDirectPlay'] == true) {
          return directStreamUrl(item.id, source['Id'] as String?);
        }
        final transcode = source['TranscodingUrl'] as String?;
        if (transcode != null && transcode.isNotEmpty) {
          if (transcode.startsWith('http')) return transcode;
          // Reverse-proxy sub-path: Emby returns a server-root
          // absolute path; re-attach the configured base path.
          final basePath = server.baseUri.path;
          if (basePath.isNotEmpty &&
              transcode.startsWith('/') &&
              !transcode.startsWith('$basePath/')) {
            return '${server.baseUri.origin}$basePath$transcode';
          }
          return '$_base$transcode';
        }
      }
    } catch (_) {
      // Fall through to the static stream endpoint.
    }
    return directStreamUrl(item.id, null);
  }

  String directStreamUrl(String itemId, String? mediaSourceId) {
    final query = {
      'static': 'true',
      if (mediaSourceId != null) 'MediaSourceId': mediaSourceId,
      if (_token != null) 'api_key': _token!,
    };
    return Uri.parse(
      '$_base/Videos/$itemId/stream',
    ).replace(queryParameters: query).toString();
  }

  List<EmbyItem> _items(Map<String, dynamic>? data) {
    final items = (data?['Items'] as List?) ?? const [];
    return items.map((raw) {
      final item = Map<String, dynamic>.from(raw as Map);
      final id = item['Id'] as String;
      final imageTags = item['ImageTags'] as Map?;
      final hasPrimary = imageTags?['Primary'] != null;
      return EmbyItem(
        id: id,
        name: item['Name'] as String? ?? '',
        type: item['Type'] as String? ?? '',
        overview: item['Overview'] as String?,
        productionYear: item['ProductionYear'] as int?,
        imageUrl: hasPrimary
            ? '$_base/Items/$id/Images/Primary?maxHeight=450'
                  '${_token == null ? '' : '&api_key=$_token'}'
            : null,
        indexNumber: item['IndexNumber'] as int?,
        parentIndexNumber: item['ParentIndexNumber'] as int?,
        runTimeTicks: item['RunTimeTicks'] as int?,
        seriesId: item['SeriesId'] as String?,
        seasonId: item['SeasonId'] as String?,
      );
    }).toList();
  }
}
