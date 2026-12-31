import 'dart:async';
import 'dart:math';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bili音乐 (Jason 1.1.73, tablet landscape only), phase 1.
///
/// Form and public Web-API usage follow AprDeci/bili-music
/// (MIT License, Copyright (c) 2026 AprDec; see 开源鸣谢 in
/// settings and README). No brand assets are reused.
///
/// The login credential (SESSDATA/bili_jct) is stored only in
/// on-device SharedPreferences, never logged, and only ever shown
/// masked. Playback uses only streams the signed-in account is
/// entitled to; nothing here bypasses membership/VIP limits.

const biliUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const biliReferer = 'https://www.bilibili.com/';

Map<String, String> biliPlaybackHeaders() => const {
  'User-Agent': biliUserAgent,
  'Referer': biliReferer,
  'Origin': 'https://www.bilibili.com',
};

class BiliException implements Exception {
  const BiliException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

/// Human-readable message for a Bilibili API / HTTP failure.
String biliErrorMessage({int? code, int? httpStatus, String? raw}) {
  if (code == -412 || httpStatus == 412) {
    return 'B站风控拦截了这次请求（-412），请稍等一会儿再试，不要连续刷新。';
  }
  if (code == -352) {
    return 'B站风控校验未通过（-352），请稍等一会儿再试，或先登录 B站。';
  }
  if (code == -101 || code == -111) {
    return 'B站登录已失效，请重新扫码登录。';
  }
  if (code == -400 || code == -404) {
    return '这个内容不存在或已被删除。';
  }
  if (code == -403 || httpStatus == 403) {
    return 'B站拒绝了这次请求（403），可能是登录失效或内容需要权限，请重新扫码登录后再试。';
  }
  if (httpStatus != null && httpStatus >= 500) {
    return 'B站服务器暂时出错（HTTP $httpStatus），稍后再试。';
  }
  if (raw != null && raw.trim().isNotEmpty) return raw.trim();
  return '请求 B站失败，请检查网络后重试。';
}

class BiliSession {
  const BiliSession({
    this.sessData = '',
    this.biliJct = '',
    this.dedeUserId = '',
    this.refreshToken = '',
    this.cookie = '',
    this.mid,
    this.uname,
    this.face,
    this.imgKey,
    this.subKey,
  });

  final String sessData;
  final String biliJct;
  final String dedeUserId;
  final String refreshToken;
  final String cookie;
  final int? mid;
  final String? uname;
  final String? face;
  final String? imgKey;
  final String? subKey;

  bool get isLoggedIn =>
      sessData.isNotEmpty && biliJct.isNotEmpty && dedeUserId.isNotEmpty;
  bool get hasWbiKeys =>
      (imgKey?.isNotEmpty ?? false) && (subKey?.isNotEmpty ?? false);

  /// Masked credential for display; never the raw value.
  String get maskedSessData =>
      sessData.isEmpty ? '' : '••••••••${sessData.length}位';

  BiliSession copyWith({
    String? sessData,
    String? biliJct,
    String? dedeUserId,
    String? refreshToken,
    String? cookie,
    int? mid,
    String? uname,
    String? face,
    String? imgKey,
    String? subKey,
  }) => BiliSession(
    sessData: sessData ?? this.sessData,
    biliJct: biliJct ?? this.biliJct,
    dedeUserId: dedeUserId ?? this.dedeUserId,
    refreshToken: refreshToken ?? this.refreshToken,
    cookie: cookie ?? this.cookie,
    mid: mid ?? this.mid,
    uname: uname ?? this.uname,
    face: face ?? this.face,
    imgKey: imgKey ?? this.imgKey,
    subKey: subKey ?? this.subKey,
  );

  BiliSession clearAuth() => BiliSession(imgKey: imgKey, subKey: subKey);

  Map<String, Object?> toJson() => {
    'sessData': sessData,
    'biliJct': biliJct,
    'dedeUserId': dedeUserId,
    'refreshToken': refreshToken,
    'cookie': cookie,
    'mid': mid,
    'uname': uname,
    'face': face,
    'imgKey': imgKey,
    'subKey': subKey,
  };

  factory BiliSession.fromJson(Map<String, dynamic> json) => BiliSession(
    sessData: json['sessData'] as String? ?? '',
    biliJct: json['biliJct'] as String? ?? '',
    dedeUserId: json['dedeUserId'] as String? ?? '',
    refreshToken: json['refreshToken'] as String? ?? '',
    cookie: json['cookie'] as String? ?? '',
    mid: (json['mid'] as num?)?.toInt(),
    uname: json['uname'] as String?,
    face: json['face'] as String?,
    imgKey: json['imgKey'] as String?,
    subKey: json['subKey'] as String?,
  );
}

/// WBI request signing (public algorithm, as used by bili-music).
class BiliWbiSigner {
  const BiliWbiSigner();

  static const _mixinKeyEncTab = <int>[
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, //
    27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
    37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
    22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
  ];

  String mixinKey(String imgKey, String subKey) {
    final raw = imgKey + subKey;
    final buffer = StringBuffer();
    for (final index in _mixinKeyEncTab) {
      if (index >= raw.length) continue;
      buffer.write(raw[index]);
      if (buffer.length >= 32) break;
    }
    return buffer.toString();
  }

  Map<String, dynamic> sign({
    required Map<String, dynamic> params,
    required String imgKey,
    required String subKey,
    int? timestampSeconds,
  }) {
    if (imgKey.isEmpty || subKey.isEmpty) {
      throw const BiliException('缺少 WBI 签名密钥，请稍后重试。');
    }
    final wts =
        timestampSeconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final normalized = <String, String>{
      for (final e in params.entries)
        e.key: (e.value?.toString() ?? '').replaceAll(RegExp(r"[!'()*]"), ''),
      'wts': '$wts',
    };
    final keys = normalized.keys.toList()..sort();
    final query = keys
        .map(
          (k) =>
              '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(normalized[k]!)}',
        )
        .join('&');
    final wRid = md5
        .convert(utf8.encode(query + mixinKey(imgKey, subKey)))
        .toString();
    return {...params, 'wts': wts, 'w_rid': wRid};
  }
}

class BiliFolder {
  const BiliFolder({
    required this.id,
    required this.title,
    this.cover,
    this.mediaCount = 0,
  });
  final String id;
  final String title;
  final String? cover;
  final int mediaCount;
}

class BiliTrack {
  const BiliTrack({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.author,
    this.cover,
    this.durationSeconds,
    this.searchKeyword = '',
  });
  final int aid;
  final String bvid;
  final String title;
  final String author;
  final String? cover;
  final int? durationSeconds;

  /// Chart tracks from QQ/Netease have no Bilibili id yet; the
  /// playable video is found by searching this keyword at play
  /// time (same matching idea as bili-music).
  final String searchKeyword;

  String get identity => bvid.isNotEmpty
      ? 'bvid:$bvid'
      : aid > 0
      ? 'aid:$aid'
      : 'kw:$searchKeyword';
  String get durationText {
    final s = durationSeconds;
    if (s == null || s <= 0) return '';
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}

class BiliFolderPage {
  const BiliFolderPage({
    required this.folder,
    required this.tracks,
    required this.hasMore,
    required this.page,
  });
  final BiliFolder folder;
  final List<BiliTrack> tracks;
  final bool hasMore;
  final int page;
}

enum BiliChartSource { qq, netease, bili }

class BiliLyricLine {
  const BiliLyricLine(this.atSeconds, this.text);
  final double atSeconds;
  final String text;
}

/// Deep link that opens the Bilibili app on the QR-login confirm
/// page (bili-music's app-login route), so phone users do not
/// need a second device to scan.
Uri biliAppLoginUri(String qrUrl) =>
    Uri.parse('bilibili://browser?url=${Uri.encodeComponent(qrUrl)}');

enum BiliQrState { waitingScan, scanned, expired, success, unknown }

class BiliQrPoll {
  const BiliQrPoll(this.state, {this.session, this.message = ''});
  final BiliQrState state;
  final BiliSession? session;
  final String message;
}

class BiliHttpRequest {
  const BiliHttpRequest({
    required this.method,
    required this.url,
    this.query = const {},
    this.headers = const {},
    this.body,
  });
  final String method;
  final String url;
  final Map<String, dynamic> query;
  final Map<String, String> headers;
  final String? body;
}

class BiliHttpResponse {
  const BiliHttpResponse({
    required this.statusCode,
    required this.data,
    this.headers = const {},
  });
  final int statusCode;
  final Object? data;

  /// Lower-cased header name -> values.
  final Map<String, List<String>> headers;
}

typedef BiliTransport = Future<BiliHttpResponse> Function(BiliHttpRequest);

Future<BiliHttpResponse> _dioTransport(BiliHttpRequest request) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: const {
        'Accept': 'application/json, text/plain, */*',
        'User-Agent': biliUserAgent,
        'Referer': biliReferer,
        'Origin': 'https://www.bilibili.com',
      },
      validateStatus: (_) => true,
    ),
  );
  final response = await dio.request<dynamic>(
    request.url,
    queryParameters: request.query.isEmpty ? null : request.query,
    data: request.body,
    options: Options(method: request.method, headers: request.headers),
  );
  return BiliHttpResponse(
    statusCode: response.statusCode ?? 0,
    data: response.data,
    headers: {
      for (final e in response.headers.map.entries)
        e.key.toLowerCase(): e.value,
    },
  );
}

/// Parse `name=value` pairs out of Set-Cookie header values.
Map<String, String> parseSetCookies(List<String> headers) {
  final cookies = <String, String>{};
  for (final header in headers) {
    final first = header.split(';').first.trim();
    final eq = first.indexOf('=');
    if (eq <= 0) continue;
    cookies[first.substring(0, eq).trim()] = first.substring(eq + 1).trim();
  }
  return cookies;
}

String buildCookieHeader(Map<String, String> cookies) =>
    cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

class BiliMusicService {
  BiliMusicService({BiliTransport? transport, Duration? minInterval})
    : _transport = transport ?? _dioTransport,
      _minInterval = minInterval ?? const Duration(milliseconds: 350);

  static final BiliMusicService instance = BiliMusicService();

  static const _sessionKey = 'bili_music_session_v1';
  static const _api = 'https://api.bilibili.com';
  static const _passport = 'https://passport.bilibili.com';

  final BiliTransport _transport;
  final Duration _minInterval;
  final _signer = const BiliWbiSigner();

  BiliSession _session = const BiliSession();
  bool _loaded = false;
  Future<void> _queue = Future.value();
  DateTime? _lastRequestAt;

  BiliSession get session => _session;
  bool get isLoggedIn => _session.isLoggedIn;

  Future<BiliSession> loadSession() async {
    if (_loaded) return _session;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_sessionKey);
      if (raw != null && raw.isNotEmpty) {
        _session = BiliSession.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      _session = const BiliSession();
    }
    return _session;
  }

  Future<void> _saveSession(BiliSession session) async {
    _session = session;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionKey, jsonEncode(session.toJson()));
  }

  /// Serialized, rate-limited request: Bilibili's web API answers
  /// bursts with -412, so requests never fire back-to-back.
  Future<BiliHttpResponse> _request(BiliHttpRequest request) {
    final completer = Completer<BiliHttpResponse>();
    _queue = _queue.then((_) async {
      try {
        final last = _lastRequestAt;
        if (last != null) {
          final wait = _minInterval - DateTime.now().difference(last);
          if (wait > Duration.zero) await Future<void>.delayed(wait);
        }
        _lastRequestAt = DateTime.now();
        completer.complete(await _transport(request));
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Map<String, String> _authHeaders({bool withCookie = true}) => {
    if (withCookie && _session.cookie.isNotEmpty) 'Cookie': _session.cookie,
  };

  Map<String, dynamic> _asMap(Object? data) {
    if (data is Map) return data.cast<String, dynamic>();
    if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } on FormatException {
        // fall through
      }
    }
    throw const BiliException('B站返回了无法识别的数据，请稍后重试。');
  }

  Map<String, dynamic> _ensureOk(BiliHttpResponse response) {
    if (response.statusCode == 412 || response.statusCode == 403) {
      // Body may still carry a precise code; prefer it when present.
      try {
        final json = _asMap(response.data);
        final code = (json['code'] as num?)?.toInt();
        if (code != null && code != 0) {
          throw BiliException(
            biliErrorMessage(
              code: code,
              httpStatus: response.statusCode,
              raw: json['message'] as String?,
            ),
            code: code,
          );
        }
      } on BiliException {
        rethrow;
      } catch (_) {
        // fall through to HTTP-status message
      }
      throw BiliException(
        biliErrorMessage(httpStatus: response.statusCode),
        code: response.statusCode == 412 ? -412 : -403,
      );
    }
    final json = _asMap(response.data);
    final code = (json['code'] as num? ?? -1).toInt();
    if (code != 0) {
      throw BiliException(
        biliErrorMessage(code: code, raw: json['message'] as String?),
        code: code,
      );
    }
    return json;
  }

  Future<Map<String, dynamic>> _getJson(
    String url, {
    Map<String, dynamic> query = const {},
    bool withCookie = true,
  }) async {
    final response = await _request(
      BiliHttpRequest(
        method: 'GET',
        url: url,
        query: query,
        headers: _authHeaders(withCookie: withCookie),
      ),
    );
    return _ensureOk(response);
  }

  // ---- QR login ----

  Future<({String url, String key})> generateQrCode() async {
    final json = await _getJson(
      '$_passport/x/passport-login/web/qrcode/generate',
      withCookie: false,
    );
    final data = _asMap(json['data']);
    final url = data['url'] as String? ?? '';
    final key = data['qrcode_key'] as String? ?? '';
    if (url.isEmpty || key.isEmpty) {
      throw const BiliException('生成登录二维码失败，请重试。');
    }
    return (url: url, key: key);
  }

  Future<BiliQrPoll> pollQrCode(String key) async {
    final response = await _request(
      BiliHttpRequest(
        method: 'GET',
        url: '$_passport/x/passport-login/web/qrcode/poll',
        query: {'qrcode_key': key},
      ),
    );
    final json = _ensureOk(response);
    final data = _asMap(json['data']);
    final code = (data['code'] as num? ?? -1).toInt();
    final message = data['message'] as String? ?? '';
    switch (code) {
      case 86101:
        return BiliQrPoll(BiliQrState.waitingScan, message: message);
      case 86090:
        return BiliQrPoll(BiliQrState.scanned, message: message);
      case 86038:
        return BiliQrPoll(BiliQrState.expired, message: message);
      case 0:
        final cookies = parseSetCookies(
          response.headers['set-cookie'] ?? const [],
        );
        final sessData = cookies['SESSDATA'] ?? '';
        final biliJct = cookies['bili_jct'] ?? '';
        final dedeUserId = cookies['DedeUserID'] ?? '';
        if (sessData.isEmpty || biliJct.isEmpty || dedeUserId.isEmpty) {
          throw const BiliException('扫码成功但登录信息不完整，请重新扫码。');
        }
        // Keep any pre-existing buvid-style cookies alongside auth.
        final merged = <String, String>{
          ...parseSetCookies(
            _session.cookie.isEmpty ? const [] : _session.cookie.split('; '),
          ),
          ...cookies,
        };
        final session = _session.copyWith(
          sessData: sessData,
          biliJct: biliJct,
          dedeUserId: dedeUserId,
          refreshToken: data['refresh_token'] as String? ?? '',
          cookie: buildCookieHeader(merged),
        );
        await _saveSession(session);
        return BiliQrPoll(BiliQrState.success, session: session);
      default:
        return BiliQrPoll(BiliQrState.unknown, message: message);
    }
  }

  Future<void> logout() async {
    final session = _session;
    if (session.isLoggedIn) {
      try {
        await _request(
          BiliHttpRequest(
            method: 'POST',
            url: '$_passport/login/exit/v2',
            headers: {
              ..._authHeaders(),
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body:
                'biliCSRF=${Uri.encodeQueryComponent(session.biliJct)}'
                '&gourl=${Uri.encodeQueryComponent(biliReferer)}',
          ),
        );
      } catch (_) {
        // Local logout proceeds regardless of the remote result.
      }
    }
    await _saveSession(session.clearAuth());
  }

  // ---- Profile / WBI keys ----

  /// Refresh nickname/avatar and WBI keys from /x/web-interface/nav.
  /// Throws a readable error when the login has expired.
  Future<BiliSession> refreshProfile() async {
    final json = await _getJson('$_api/x/web-interface/nav');
    final data = _asMap(json['data']);
    final wbiImg = data['wbi_img'] is Map
        ? (data['wbi_img'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    String? keyFromUrl(Object? url) {
      if (url is! String || url.isEmpty) return null;
      final last = Uri.parse(url).pathSegments.lastOrNull ?? '';
      final dot = last.lastIndexOf('.');
      return dot > 0 ? last.substring(0, dot) : last;
    }

    final isLogin = data['isLogin'] as bool? ?? false;
    var session = _session.copyWith(
      imgKey: keyFromUrl(wbiImg['img_url']) ?? _session.imgKey,
      subKey: keyFromUrl(wbiImg['sub_url']) ?? _session.subKey,
    );
    if (_session.isLoggedIn) {
      if (!isLogin) {
        await _saveSession(session.clearAuth());
        throw const BiliException('B站登录已失效，请重新扫码登录。', code: -101);
      }
      session = session.copyWith(
        mid: (data['mid'] as num?)?.toInt(),
        uname: data['uname'] as String?,
        face: data['face'] as String?,
      );
    }
    await _saveSession(session);
    return session;
  }

  Future<void> _ensureWbiKeys() async {
    if (_session.hasWbiKeys) return;
    await refreshProfile();
    if (!_session.hasWbiKeys) {
      throw const BiliException('获取 WBI 签名密钥失败，请稍后重试。');
    }
  }

  // ---- Favorite folders ----

  Future<List<BiliFolder>> fetchMyFolders() async {
    if (!isLoggedIn) {
      throw const BiliException('我的收藏夹需要先扫码登录 B站。', code: -101);
    }
    final mid = _session.mid ?? int.tryParse(_session.dedeUserId) ?? 0;
    if (mid <= 0) await refreshProfile();
    final effectiveMid = _session.mid ?? int.tryParse(_session.dedeUserId) ?? 0;
    if (effectiveMid <= 0) {
      throw const BiliException('没有拿到你的 B站用户 ID，请重新扫码登录。');
    }
    final json = await _getJson(
      '$_api/x/v3/fav/folder/created/list-all',
      query: {'up_mid': effectiveMid, 'web_location': '333.1387'},
    );
    final data = json['data'];
    if (data is! Map) {
      throw const BiliException('B站没有返回收藏夹数据，请稍后重试。');
    }
    final list = data['list'];
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map) _mapFolder(item.cast<String, dynamic>()),
    ];
  }

  /// One page of a folder. Works signed-out for public folders.
  Future<BiliFolderPage> fetchFolderPage(
    String folderId, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final json = await _getJson(
      '$_api/x/v3/fav/resource/list',
      query: {
        'media_id': folderId,
        'platform': 'web',
        'pn': page,
        'ps': pageSize.clamp(1, 20),
      },
    );
    final data = _asMap(json['data']);
    final info = data['info'] is Map
        ? (data['info'] as Map).cast<String, dynamic>()
        : <String, dynamic>{'id': folderId, 'title': '收藏夹'};
    final medias = data['medias'];
    final tracks = <BiliTrack>[];
    if (medias is List) {
      for (final item in medias) {
        if (item is! Map) continue;
        final track = _mapTrack(item.cast<String, dynamic>());
        if (track != null) tracks.add(track);
      }
    }
    return BiliFolderPage(
      folder: _mapFolder(info),
      tracks: tracks,
      hasMore: data['has_more'] as bool? ?? false,
      page: page,
    );
  }

  BiliFolder _mapFolder(Map<String, dynamic> json) => BiliFolder(
    id: '${json['id'] ?? ''}',
    title: json['title'] as String? ?? '收藏夹',
    cover: json['cover'] as String?,
    mediaCount: (json['media_count'] as num? ?? 0).toInt(),
  );

  BiliTrack? _mapTrack(Map<String, dynamic> json) {
    if ((json['type'] as num? ?? 2).toInt() != 2) return null;
    final aid = (json['aid'] as num? ?? json['id'] as num? ?? 0).toInt();
    final bvid = json['bvid'] as String? ?? json['bv_id'] as String? ?? '';
    if (aid <= 0 && bvid.isEmpty) return null;
    final upper = json['upper'] is Map
        ? (json['upper'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final cover = json['cover'] as String?;
    return BiliTrack(
      aid: aid,
      bvid: bvid,
      title: json['title'] as String? ?? '未命名',
      author: upper['name'] as String? ?? '',
      cover: cover == null || cover.isEmpty
          ? null
          : cover.startsWith('//')
          ? 'https:$cover'
          : cover,
      durationSeconds: (json['duration'] as num?)?.toInt(),
    );
  }

  // ---- Home content: charts, daily, search (phase 2) ----

  bool _buvidReady = false;

  /// Anonymous buvid cookies: ranking/search answer -352 without
  /// them from many networks. Best-effort, never blocks content.
  Future<void> _ensureBuvid({bool force = false}) async {
    if (!force && (_buvidReady || _session.cookie.contains('buvid3='))) {
      _buvidReady = true;
      return;
    }
    _buvidReady = true;
    try {
      final json = await _getJson('$_api/x/frontend/finger/spi');
      final data = _asMap(json['data']);
      final b3 = data['b_3'] as String? ?? '';
      final b4 = data['b_4'] as String? ?? '';
      if (b3.isEmpty) return;
      final merged = <String, String>{
        ...parseSetCookies(
          _session.cookie.isEmpty ? const [] : _session.cookie.split('; '),
        ),
        'buvid3': b3,
        if (b4.isNotEmpty) 'buvid4': b4,
      };
      await _saveSession(_session.copyWith(cookie: buildCookieHeader(merged)));
    } catch (_) {
      // Content still loads without buvid on most networks.
    }
  }

  BiliTrack? _mapVideoItem(Map<String, dynamic> json) {
    final aid = (json['aid'] as num? ?? json['id'] as num? ?? 0).toInt();
    final bvid = json['bvid'] as String? ?? '';
    if (aid <= 0 && bvid.isEmpty) return null;
    final owner = json['owner'] is Map
        ? (json['owner'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    var title = json['title'] as String? ?? '';
    title = title.replaceAll(RegExp(r'<[^>]+>'), '').trim();
    if (title.isEmpty) return null;
    final pic = json['pic'] as String? ?? json['cover'] as String?;
    int? duration;
    final rawDuration = json['duration'];
    if (rawDuration is num) {
      duration = rawDuration.toInt();
    } else if (rawDuration is String && rawDuration.contains(':')) {
      final parts = rawDuration.split(':').map(int.tryParse).toList();
      if (parts.every((e) => e != null)) {
        duration = parts.fold<int>(0, (acc, e) => acc * 60 + e!);
      }
    }
    return BiliTrack(
      aid: aid,
      bvid: bvid,
      title: title,
      author: (owner['name'] as String? ?? json['author'] as String? ?? '')
          .trim(),
      cover: pic == null || pic.isEmpty
          ? null
          : pic.startsWith('//')
          ? 'https:$pic'
          : pic.replaceFirst('http://', 'https://'),
      durationSeconds: duration,
    );
  }

  List<BiliTrack> _mapVideoList(Object? list) {
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map) _mapVideoItem(item.cast<String, dynamic>()),
    ].whereType<BiliTrack>().toList();
  }

  /// Bilibili music ranking (rid 1003, as bili-music). Falls back
  /// to the popular feed filtered to music when ranking answers
  /// -352 (seen from datacenter IPs), so the tab is never empty
  /// just because of the network.
  Future<List<BiliTrack>> fetchBiliChart() async {
    await loadSession();
    await _ensureBuvid();
    try {
      final json = await _getJson(
        '$_api/x/web-interface/ranking/v2',
        query: {
          'rid': 1003,
          'type': 'all',
          'dm_img_list':
              '[{"x":748,"y":-1686,"z":0,"timestamp":716,"k":123,"type":0}]',
          'dm_img_str': 'V2ViR0wgMS',
          'dm_cover_img_str':
              'QU5HTEUgKE5WSURJQSwgTlZJRElBIEdlRm9yY2UgR1RYIDk4MCBEaXJlY3QzRDExIHZzXzVfMCBwc181XzApLCBvciBzaW1pbGFyR29vZ2xlIEluYy4gKE5WSURJQS',
          'dm_img_inter':
              '{"ds":[{"t":0,"c":"","p":[9,3,3],"s":[80,6232,2116]}],"wh":[4904,4883,48],"of":[212,424,212]}',
        },
      );
      final tracks = _mapVideoList(_asMap(json['data'])['list']);
      if (tracks.isNotEmpty) return tracks;
      throw const BiliException('Bilibili 热门暂时没有数据。');
    } on BiliException catch (e) {
      if (e.code != -352) rethrow;
      final json = await _getJson(
        '$_api/x/web-interface/popular',
        query: {'ps': 50, 'pn': 1},
      );
      final list = _asMap(json['data'])['list'];
      final music = <BiliTrack>[];
      final rest = <BiliTrack>[];
      if (list is List) {
        for (final item in list) {
          if (item is! Map) continue;
          final map = item.cast<String, dynamic>();
          final track = _mapVideoItem(map);
          if (track == null) continue;
          final tname = map['tname'] as String? ?? '';
          (tname.contains('音乐') || tname.contains('翻唱') ? music : rest).add(
            track,
          );
        }
      }
      final tracks = [...music, ...rest];
      if (tracks.isEmpty) rethrow;
      return tracks;
    }
  }

  /// QQ Music hot chart (public toplist endpoint, as bili-music).
  /// Tracks carry a search keyword; the Bilibili video is matched
  /// at play time.
  Future<List<BiliTrack>> fetchQqChart() async {
    final response = await _request(
      BiliHttpRequest(
        method: 'GET',
        url: 'https://u.y.qq.com/cgi-bin/musicu.fcg',
        query: {
          'data': jsonEncode({
            'comm': {'ct': 24, 'cv': 0, 'format': 'json'},
            'toplist': {
              'module': 'musicToplist.ToplistInfoServer',
              'method': 'GetDetail',
              'param': {'topId': 26, 'offset': 0, 'num': 100},
            },
          }),
        },
      ),
    );
    final json = _asMap(response.data);
    final toplist = json['toplist'] is Map
        ? (json['toplist'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final data = toplist['data'] is Map
        ? (toplist['data'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final songs = data['songInfoList'];
    final tracks = <BiliTrack>[];
    if (songs is List) {
      for (final song in songs) {
        if (song is! Map) continue;
        final map = song.cast<String, dynamic>();
        final title = (map['title'] as String? ?? '').trim();
        final singers = map['singer'];
        final artist = singers is List
            ? singers
                  .whereType<Map>()
                  .map((e) => (e['name'] as String? ?? '').trim())
                  .where((e) => e.isNotEmpty)
                  .toSet()
                  .join(' / ')
            : '';
        if (title.isEmpty || artist.isEmpty) continue;
        final album = map['album'] is Map
            ? (map['album'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
        final mid = album['mid'] as String? ?? '';
        tracks.add(
          BiliTrack(
            aid: 0,
            bvid: '',
            title: title,
            author: artist,
            cover: RegExp(r'^[a-zA-Z0-9]+$').hasMatch(mid)
                ? 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$mid.jpg'
                : null,
            durationSeconds: int.tryParse('${map['interval']}'),
            searchKeyword: '$title $artist',
          ),
        );
      }
    }
    if (tracks.isEmpty) {
      throw const BiliException('QQ音乐热歌榜暂时不可用，请稍后再试。');
    }
    return tracks;
  }

  /// Netease hot chart (public playlist endpoint, as bili-music).
  Future<List<BiliTrack>> fetchNeteaseChart() async {
    final response = await _request(
      const BiliHttpRequest(
        method: 'GET',
        url: 'https://music.163.com/api/playlist/detail',
        query: {'id': 3778678},
      ),
    );
    final json = _asMap(response.data);
    final result = json['result'] is Map
        ? (json['result'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final songs = result['tracks'];
    final tracks = <BiliTrack>[];
    if (songs is List) {
      for (final song in songs) {
        if (song is! Map) continue;
        final map = song.cast<String, dynamic>();
        final title = (map['name'] as String? ?? '').trim();
        final artists = map['artists'];
        final artist = artists is List
            ? artists
                  .whereType<Map>()
                  .map((e) => (e['name'] as String? ?? '').trim())
                  .where((e) => e.isNotEmpty)
                  .toSet()
                  .join(' / ')
            : '';
        if (title.isEmpty || artist.isEmpty) continue;
        final album = map['album'] is Map
            ? (map['album'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
        final pic = album['picUrl'] as String? ?? '';
        tracks.add(
          BiliTrack(
            aid: 0,
            bvid: '',
            title: title,
            author: artist,
            cover: pic.isEmpty
                ? null
                : '${pic.replaceFirst('http://', 'https://')}?param=300y300',
            durationSeconds: ((map['duration'] as num? ?? 0) / 1000).round(),
            searchKeyword: '$title $artist',
          ),
        );
      }
    }
    if (tracks.isEmpty) {
      throw const BiliException('网易云热歌榜暂时不可用，请稍后再试。');
    }
    return tracks;
  }

  Future<List<BiliTrack>> fetchChart(BiliChartSource source) =>
      switch (source) {
        BiliChartSource.qq => fetchQqChart(),
        BiliChartSource.netease => fetchNeteaseChart(),
        BiliChartSource.bili => fetchBiliChart(),
      };

  /// Daily picks: same 30 tracks all day (date-seeded shuffle of
  /// the chart), like bili-music's 每日推荐 card.
  static List<BiliTrack> dailyTracks(
    List<BiliTrack> chart, {
    DateTime? date,
    int count = 30,
  }) {
    if (chart.isEmpty) return const [];
    final day = date ?? DateTime.now();
    final seed = day.year * 10000 + day.month * 100 + day.day;
    final shuffled = List<BiliTrack>.of(chart)..shuffle(Random(seed));
    return shuffled.take(count).toList();
  }

  /// Search Bilibili videos by keyword (WBI-signed, works
  /// signed-out). Returns tracks plus whether more pages exist.
  Future<({List<BiliTrack> tracks, bool hasMore})> searchVideos(
    String keyword, {
    int page = 1,
  }) async {
    await loadSession();
    await _ensureBuvid();
    await _ensureWbiKeys();
    final signed = _signer.sign(
      params: {
        'search_type': 'video',
        'keyword': keyword.trim(),
        'order': 'totalrank',
        'page': page,
      },
      imgKey: _session.imgKey!,
      subKey: _session.subKey!,
    );
    final json = await _getJson(
      '$_api/x/web-interface/wbi/search/type',
      query: signed,
    );
    final data = _asMap(json['data']);
    final tracks = _mapVideoList(data['result']);
    final numPages = (data['numPages'] as num? ?? page).toInt();
    return (tracks: tracks, hasMore: page < numPages && tracks.isNotEmpty);
  }

  /// Subtitle lines as lyrics for the expanded player. Empty when
  /// the video has no subtitles; never throws for display use.
  Future<List<BiliLyricLine>> fetchLyrics(BiliTrack track) async {
    try {
      await loadSession();
      await _ensureWbiKeys();
      final view = await _getJson(
        '$_api/x/web-interface/view',
        query: {
          if (track.bvid.isNotEmpty) 'bvid': track.bvid,
          if (track.bvid.isEmpty && track.aid > 0) 'aid': track.aid,
        },
      );
      final viewData = _asMap(view['data']);
      final pages = viewData['pages'];
      final cid = pages is List && pages.isNotEmpty && pages.first is Map
          ? ((pages.first as Map)['cid'] as num? ?? 0).toInt()
          : (viewData['cid'] as num? ?? 0).toInt();
      if (cid <= 0) return const [];
      final signed = _signer.sign(
        params: {
          if (track.bvid.isNotEmpty) 'bvid': track.bvid,
          if (track.aid > 0) 'aid': track.aid,
          'cid': cid,
        },
        imgKey: _session.imgKey!,
        subKey: _session.subKey!,
      );
      final json = await _getJson('$_api/x/player/wbi/v2', query: signed);
      final subtitle = _asMap(json['data'])['subtitle'];
      final subs = subtitle is Map ? subtitle['subtitles'] : null;
      if (subs is! List || subs.isEmpty) return const [];
      final first = subs.whereType<Map>().firstOrNull;
      var url = first?['subtitle_url'] as String? ?? '';
      if (url.isEmpty) return const [];
      if (url.startsWith('//')) url = 'https:$url';
      final response = await _request(BiliHttpRequest(method: 'GET', url: url));
      final body = _asMap(response.data)['body'];
      if (body is! List) return const [];
      return [
        for (final line in body)
          if (line is Map &&
              (line['content'] as String? ?? '').trim().isNotEmpty)
            BiliLyricLine(
              (line['from'] as num? ?? 0).toDouble(),
              (line['content'] as String).trim(),
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ---- Playback ----

  /// Resolve a track to its best entitled DASH audio stream.
  /// Resolved at play time only: stream URLs expire.
  ///
  /// Verified against the real API (2026-12-31, signed out):
  /// without buvid cookies /x/web-interface/view answers -412
  /// from many networks, and the audio CDN answers 403 without
  /// a Referer header. So buvid is ensured here (not only on
  /// the home/search paths), a -412/-352 answer refreshes
  /// buvid + WBI keys and retries once, and every candidate
  /// (primary, backups, lower bandwidths) is returned so the
  /// player can fall through lines instead of failing the song.
  Future<
    ({Uri url, List<Uri> urls, Map<String, String> headers})
  > resolveAudio(BiliTrack track) async {
    await loadSession();
    await _ensureBuvid();
    if (track.aid <= 0 && track.bvid.isEmpty) {
      // QQ/Netease chart track: match the Bilibili video first.
      if (track.searchKeyword.isEmpty) {
        throw const BiliException('这首歌没有可播放的 B站视频。');
      }
      final found = await searchVideos(track.searchKeyword);
      if (found.tracks.isEmpty) {
        throw BiliException('在 B站没找到「${track.title}」的可播放视频。');
      }
      track = found.tracks.first;
    }
    try {
      return await _resolveAudioOnce(track);
    } on BiliException catch (e) {
      if (e.code != -412 && e.code != -352) rethrow;
      // Risk-control answer: fresh buvid + fresh WBI keys, once.
      await _ensureBuvid(force: true);
      await refreshProfile();
      return _resolveAudioOnce(track);
    }
  }

  Future<({Uri url, List<Uri> urls, Map<String, String> headers})>
  _resolveAudioOnce(BiliTrack track) async {
    await _ensureWbiKeys();
    final view = await _getJson(
      '$_api/x/web-interface/view',
      query: {
        if (track.bvid.isNotEmpty) 'bvid': track.bvid,
        if (track.bvid.isEmpty && track.aid > 0) 'aid': track.aid,
      },
    );
    final viewData = _asMap(view['data']);
    final pages = viewData['pages'];
    final cid = pages is List && pages.isNotEmpty && pages.first is Map
        ? ((pages.first as Map)['cid'] as num? ?? 0).toInt()
        : (viewData['cid'] as num? ?? 0).toInt();
    if (cid <= 0) {
      throw const BiliException('这个视频没有可播放的分P。');
    }
    final signed = _signer.sign(
      params: {
        if (track.bvid.isNotEmpty) 'bvid': track.bvid,
        if (track.aid > 0) 'avid': track.aid,
        'cid': cid,
        'fnval': 4048,
        'fnver': 0,
        'qn': 80,
        'fourk': 1,
      },
      imgKey: _session.imgKey!,
      subKey: _session.subKey!,
    );
    final json = await _getJson('$_api/x/player/wbi/playurl', query: signed);
    final data = _asMap(json['data']);
    final dash = data['dash'] is Map
        ? (data['dash'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final candidates = <({List<String> urls, int bandwidth})>[];
    void collect(Object? list) {
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final urls = <String>[
          if ((map['baseUrl'] as String? ?? '').isNotEmpty)
            map['baseUrl'] as String,
          if ((map['base_url'] as String? ?? '').isNotEmpty)
            map['base_url'] as String,
          for (final key in ['backupUrl', 'backup_url'])
            if (map[key] is List)
              for (final u in map[key] as List)
                if (u is String && u.isNotEmpty) u,
        ];
        if (urls.isEmpty) continue;
        candidates.add((
          urls: urls,
          bandwidth: (map['bandwidth'] as num? ?? 0).toInt(),
        ));
      }
    }

    collect(dash['audio']);
    // FLAC lossless track, present only when the account is
    // entitled to it; using it is not a bypass.
    final flac = dash['flac'];
    if (flac is Map && flac['audio'] is Map) {
      collect([flac['audio']]);
    }
    if (candidates.isEmpty) {
      throw const BiliException('这个视频没有可用的音频流（可能需要大会员或已下架）。');
    }
    candidates.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    final urls = <Uri>[];
    for (final candidate in candidates) {
      for (final raw in candidate.urls) {
        final uri = Uri.tryParse(raw);
        if (uri != null && !urls.contains(uri)) urls.add(uri);
      }
    }
    return (url: urls.first, urls: urls, headers: biliPlaybackHeaders());
  }
}
