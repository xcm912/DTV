import 'dart:async';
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
  });
  final int aid;
  final String bvid;
  final String title;
  final String author;
  final String? cover;
  final int? durationSeconds;

  String get identity => bvid.isNotEmpty ? 'bvid:$bvid' : 'aid:$aid';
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

  // ---- Playback ----

  /// Resolve a track to its best entitled DASH audio stream.
  /// Resolved at play time only: stream URLs expire.
  Future<({Uri url, Map<String, String> headers})> resolveAudio(
    BiliTrack track,
  ) async {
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
    final candidates = <({String url, int bandwidth})>[];
    void collect(Object? list) {
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final url =
            map['baseUrl'] as String? ?? map['base_url'] as String? ?? '';
        if (url.isEmpty) continue;
        candidates.add((
          url: url,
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
    return (
      url: Uri.parse(candidates.first.url),
      headers: biliPlaybackHeaders(),
    );
  }
}
