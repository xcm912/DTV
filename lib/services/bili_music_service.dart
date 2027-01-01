import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bili音乐 (Jason 1.1.73, tablet landscape only), phase 1.
///
/// Form and public Web-API usage follow AprDeci/bili-music
/// (MIT License, Copyright (c) 2026 AprDec; see the
/// repository license notes and README). No brand assets are reused.
///
/// The login credential (SESSDATA/bili_jct) is stored only in
/// on-device SharedPreferences, never logged, and only ever shown
/// masked. Playback uses only streams the signed-in account is
/// entitled to; nothing here bypasses membership/VIP limits.

const biliUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const biliReferer = 'https://www.bilibili.com/';

/// Playback headers. Signed in, the session Cookie rides
/// along exactly like upstream bili-music: some CDN lines
/// (backups especially) 403 without it, which is why 登录后
/// should play smoother — DTV previously never sent it.
Map<String, String> biliPlaybackHeaders({String cookie = ''}) => {
  'User-Agent': biliUserAgent,
  'Referer': biliReferer,
  'Origin': 'https://www.bilibili.com',
  if (cookie.isNotEmpty) 'Cookie': cookie,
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
    if (s >= 3600) {
      return '${s ~/ 3600}小时${(s % 3600) ~/ 60}分';
    }
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  BiliTrack copyWith({
    int? aid,
    String? bvid,
    String? title,
    String? author,
    String? cover,
    int? durationSeconds,
    String? searchKeyword,
  }) => BiliTrack(
    aid: aid ?? this.aid,
    bvid: bvid ?? this.bvid,
    title: title ?? this.title,
    author: author ?? this.author,
    cover: cover ?? this.cover,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    searchKeyword: searchKeyword ?? this.searchKeyword,
  );

  Map<String, Object?> toJson() => {
    'aid': aid,
    'bvid': bvid,
    'title': title,
    'author': author,
    'cover': cover,
    'durationSeconds': durationSeconds,
    'searchKeyword': searchKeyword,
  };

  factory BiliTrack.fromJson(Map<String, dynamic> json) => BiliTrack(
    aid: (json['aid'] as num? ?? 0).toInt(),
    bvid: json['bvid'] as String? ?? '',
    title: json['title'] as String? ?? '未命名',
    author: json['author'] as String? ?? '',
    cover: json['cover'] as String?,
    durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
    searchKeyword: json['searchKeyword'] as String? ?? '',
  );
}

/// One part (分P) of a multi-part video. Search results show the
/// whole video's total duration (e.g. 120分钟合集) while playback
/// is per part (Jason 1.1.77: 进去只有40分钟、没有选集), so the
/// player needs every part with its own title/duration/cid.
class BiliPage {
  const BiliPage({
    required this.page,
    required this.cid,
    required this.part,
    this.durationSeconds,
  });
  final int page;
  final int cid;
  final String part;
  final int? durationSeconds;
  String get durationText {
    final s = durationSeconds;
    if (s == null || s <= 0) return '';
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}

/// Full video detail: resolved track + all parts.
class BiliVideoDetail {
  const BiliVideoDetail({required this.track, required this.pages});
  final BiliTrack track;
  final List<BiliPage> pages;
  int get totalDurationSeconds =>
      pages.fold(0, (sum, p) => sum + (p.durationSeconds ?? 0));
}

/// Playable audio for one part: candidate CDN lines in upstream
/// order (chosen quality baseUrl, backups, lower qualities,
/// FLAC last).
class BiliResolvedAudio {
  const BiliResolvedAudio({
    required this.detail,
    required this.pageIndex,
    required this.urls,
    required this.headers,
  });
  final BiliVideoDetail detail;
  final int pageIndex;
  final List<Uri> urls;
  final Map<String, String> headers;
  Uri get url => urls.first;
  BiliPage get page => detail.pages[pageIndex];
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

/// Login launch candidates in order (Jason 1.1.77: App 登录点击
/// 不跳转). The bilibili:// browser route is bili-music's; the
/// passport https URL itself is an app link on many installs and
/// is the fallback when the custom scheme does not resolve.
List<Uri> biliAppLoginCandidates(String qrUrl) => [
  biliAppLoginUri(qrUrl),
  Uri.parse(qrUrl),
];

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
  BiliMusicService({
    BiliTransport? transport,
    Duration? minInterval,
    Future<double> Function(Uri)? lineProber,
  }) : _transport = transport ?? _dioTransport,
       _minInterval = minInterval ?? const Duration(milliseconds: 350),
       _lineProber = lineProber;

  static final BiliMusicService instance = BiliMusicService();

  static const _sessionKey = 'bili_music_session_v1';
  static const _api = 'https://api.bilibili.com';
  static const _passport = 'https://passport.bilibili.com';

  final BiliTransport _transport;
  final Future<double> Function(Uri)? _lineProber;
  final Duration _minInterval;
  final _signer = const BiliWbiSigner();

  BiliSession _session = const BiliSession();
  bool _loaded = false;
  Future<BiliSession>? _loadFuture;
  Future<void> _queue = Future.value();
  DateTime? _lastRequestAt;

  BiliSession get session => _session;
  bool get isLoggedIn => _session.isLoggedIn;

  /// Concurrent callers share one load. The old version set
  /// _loaded before reading prefs, so a parallel caller (home
  /// page firing charts+search+detail at once) saw an empty
  /// session — no buvid, no auth cookie — and its requests went
  /// out anonymous (Jason 1.1.79: 不登入不能播放).
  Future<BiliSession> loadSession() {
    if (_loaded) return Future.value(_session);
    return _loadFuture ??= () async {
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
      _loaded = true;
      return _session;
    }();
  }

  Future<void> _saveSession(BiliSession session) async {
    _session = session;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionKey, jsonEncode(session.toJson()));
  }

  /// Serialized, rate-limited request: Bilibili's web API answers
  /// bursts with -412, so requests never fire back-to-back.
  /// Playback-path requests ([fast]) skip the queue wait: Jason
  /// 1.1.77 起播很慢 — view+playurl each waited out the 350ms
  /// spacing behind whatever the home page was loading. They
  /// still stamp [_lastRequestAt] so background traffic keeps
  /// its distance afterwards.
  Future<BiliHttpResponse> _request(
    BiliHttpRequest request, {
    bool fast = false,
  }) {
    if (fast) {
      _lastRequestAt = DateTime.now();
      return _transport(request);
    }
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
    bool fast = false,
  }) async {
    final response = await _request(
      BiliHttpRequest(
        method: 'GET',
        url: url,
        query: query,
        headers: _authHeaders(withCookie: withCookie),
      ),
      fast: fast,
    );
    return _ensureOk(response);
  }

  Future<Map<String, dynamic>> _postForm(
    String url,
    Map<String, String> form,
  ) async {
    final response = await _request(
      BiliHttpRequest(
        method: 'POST',
        url: url,
        headers: {
          ..._authHeaders(),
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: form.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            )
            .join('&'),
      ),
      fast: true,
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

  Future<void>? _wbiFuture;

  Future<void> _ensureWbiKeys() {
    if (_session.hasWbiKeys) return Future.value();
    // Share one in-flight refresh; a failed refresh clears the
    // future so the next tap retries instead of reusing the error.
    return _wbiFuture ??= () async {
      try {
        await refreshProfile();
        if (!_session.hasWbiKeys) {
          throw const BiliException('获取 WBI 签名密钥失败，请稍后重试。');
        }
      } finally {
        _wbiFuture = null;
      }
    }();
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

  // ---- Favorites write path (Jason 1.1.77) ----
  // Signed in: Bilibili folder APIs (create folder, add/remove a
  // video). Signed out: on-device local folders so the heart
  // button still works; the UI labels them 本地收藏夹.

  static const _localFavKey = 'bili_music_local_folders_v1';

  void _requireLogin(String action) {
    if (!isLoggedIn) {
      throw BiliException('$action需要先登录 B站。', code: -101);
    }
  }

  /// Create a Bilibili favorite folder. Verified signed-out
  /// against the real API (2026-12-31): answers -101 账号未登录;
  /// the signed-in form (title/intro/privacy/csrf) is the public
  /// web form, mock-tested, device check pending Jason's login.
  Future<BiliFolder> createFolder(String title, {bool private = false}) async {
    _requireLogin('新建收藏夹');
    final json = await _postForm('$_api/x/v3/fav/folder/add', {
      'title': title.trim(),
      'intro': '',
      'privacy': private ? '1' : '0',
      'csrf': _session.biliJct,
    });
    final data = json['data'];
    if (data is Map) return _mapFolder(data.cast<String, dynamic>());
    // Some answers carry no folder body; refetch the list.
    final folders = await fetchMyFolders();
    return folders.firstWhere(
      (f) => f.title == title.trim(),
      orElse: () => BiliFolder(id: '', title: title.trim()),
    );
  }

  /// Add (or remove) a video in Bilibili folders via
  /// /x/v3/fav/resource/deal. Signed-out real-API answer is
  /// -101; signed-in form mock-tested.
  Future<void> dealFavorite({
    required BiliTrack track,
    List<String> addFolderIds = const [],
    List<String> removeFolderIds = const [],
  }) async {
    _requireLogin('收藏');
    var aid = track.aid;
    if (aid <= 0) {
      final detail = await fetchDetail(track);
      aid = detail.track.aid;
    }
    if (aid <= 0) throw const BiliException('这首歌还没有对应的 B站视频，无法收藏。');
    await _postForm('$_api/x/v3/fav/resource/deal', {
      'rid': '$aid',
      'type': '2',
      if (addFolderIds.isNotEmpty) 'add_media_ids': addFolderIds.join(','),
      if (removeFolderIds.isNotEmpty)
        'del_media_ids': removeFolderIds.join(','),
      'csrf': _session.biliJct,
    });
  }

  // Local folders: [{id,title,tracks:[trackJson]}] in prefs.
  Future<List<Map<String, dynamic>>> _readLocalFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_localFavKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final e in decoded)
            if (e is Map) e.cast<String, dynamic>(),
        ];
      }
    } catch (_) {}
    return [];
  }

  Future<void> _writeLocalFolders(List<Map<String, dynamic>> folders) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localFavKey, jsonEncode(folders));
  }

  Future<List<BiliFolder>> localFolders() async {
    final folders = await _readLocalFolders();
    return [
      for (final f in folders)
        BiliFolder(
          id: f['id'] as String? ?? '',
          title: f['title'] as String? ?? '本地收藏夹',
          mediaCount: (f['tracks'] as List? ?? const []).length,
        ),
    ];
  }

  Future<BiliFolder> createLocalFolder(String title) async {
    final folders = await _readLocalFolders();
    final folder = <String, dynamic>{
      'id': 'local:${DateTime.now().millisecondsSinceEpoch}',
      'title': title.trim(),
      'tracks': <Object?>[],
    };
    folders.add(folder);
    await _writeLocalFolders(folders);
    return BiliFolder(id: folder['id'] as String, title: title.trim());
  }

  Future<List<BiliTrack>> localFolderTracks(String folderId) async {
    final folders = await _readLocalFolders();
    for (final f in folders) {
      if (f['id'] != folderId) continue;
      return [
        for (final t in (f['tracks'] as List? ?? const []))
          if (t is Map) BiliTrack.fromJson(t.cast<String, dynamic>()),
      ];
    }
    return const [];
  }

  Future<void> addLocalFavorite(String folderId, BiliTrack track) async {
    final folders = await _readLocalFolders();
    for (final f in folders) {
      if (f['id'] != folderId) continue;
      final tracks = <Object?>[...(f['tracks'] as List? ?? const [])];
      final exists = tracks.any(
        (t) =>
            t is Map &&
            BiliTrack.fromJson(t.cast<String, dynamic>()).identity ==
                track.identity,
      );
      if (!exists) tracks.add(track.toJson());
      f['tracks'] = tracks;
    }
    await _writeLocalFolders(folders);
  }

  Future<void> removeLocalFavorite(String folderId, BiliTrack track) async {
    final folders = await _readLocalFolders();
    for (final f in folders) {
      if (f['id'] != folderId) continue;
      f['tracks'] = [
        for (final t in (f['tracks'] as List? ?? const []))
          if (t is Map &&
              BiliTrack.fromJson(t.cast<String, dynamic>()).identity !=
                  track.identity)
            t,
      ];
    }
    await _writeLocalFolders(folders);
  }

  /// Identities favorited anywhere local (heart fill state).
  Future<Set<String>> localFavoriteIdentities() async {
    final folders = await _readLocalFolders();
    return {
      for (final f in folders)
        for (final t in (f['tracks'] as List? ?? const []))
          if (t is Map) BiliTrack.fromJson(t.cast<String, dynamic>()).identity,
    };
  }

  // ---- Home content: charts, daily, search (phase 2) ----

  Future<void>? _buvidFuture;

  /// Anonymous buvid cookies: view/search answer -412/-352
  /// without them from many networks, so signed-out playback
  /// depends on this succeeding. Concurrent callers share one
  /// fetch and WAIT for it; the old version marked itself ready
  /// before fetching, so parallel callers (and every later call
  /// after one spi failure) proceeded with no buvid at all —
  /// signed-out taps then failed while signed-in worked
  /// (Jason 1.1.79: 不登入不能播放). A failed fetch is retried
  /// on the next call, never latched.
  Future<void> _ensureBuvid({bool force = false}) {
    if (!force && _session.cookie.contains('buvid3=')) {
      return Future.value();
    }
    return _buvidFuture ??= () async {
      try {
        final json = await _getJson('$_api/x/frontend/finger/spi', fast: true);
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
        await _saveSession(
          _session.copyWith(cookie: buildCookieHeader(merged)),
        );
      } catch (_) {
        // Best-effort per call; the next call retries.
      } finally {
        _buvidFuture = null;
      }
    }();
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

  // ---- Detail / parts / lyrics / playback (Jason 1.1.77) ----

  final _detailCache = <String, BiliVideoDetail>{};

  /// Resolve a chart/search track to its video + all parts.
  /// Cached per video: switching parts, loading lyrics and
  /// favoriting reuse it instead of re-asking view each time
  /// (part of the 起播慢 fix).
  Future<BiliVideoDetail> fetchDetail(BiliTrack track) async {
    await loadSession();
    await _ensureBuvid();
    if (track.aid <= 0 && track.bvid.isEmpty) {
      if (track.searchKeyword.isEmpty) {
        throw const BiliException('这首歌没有可播放的 B站视频。');
      }
      final found = await searchVideos(track.searchKeyword);
      if (found.tracks.isEmpty) {
        throw BiliException('在 B站没找到「${track.title}」的可播放视频。');
      }
      // Keep the chart title/author/cover the user tapped; the
      // matched video supplies aid/bvid/pages.
      track = found.tracks.first.copyWith(
        title: track.title,
        author: track.author.isEmpty ? null : track.author,
        cover: track.cover,
      );
    }
    final cached = _detailCache[track.identity];
    if (cached != null) return cached;
    try {
      return await _fetchDetailOnce(track);
    } on BiliException catch (e) {
      if (e.code != -412 && e.code != -352) rethrow;
      await _ensureBuvid(force: true);
      await refreshProfile();
      return _fetchDetailOnce(track);
    }
  }

  Future<BiliVideoDetail> _fetchDetailOnce(BiliTrack track) async {
    final view = await _getJson(
      '$_api/x/web-interface/view',
      query: {
        if (track.bvid.isNotEmpty) 'bvid': track.bvid,
        if (track.bvid.isEmpty && track.aid > 0) 'aid': track.aid,
      },
      fast: true,
    );
    final data = _asMap(view['data']);
    final pages = <BiliPage>[];
    final rawPages = data['pages'];
    if (rawPages is List) {
      for (final item in rawPages) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final cid = (map['cid'] as num? ?? 0).toInt();
        if (cid <= 0) continue;
        pages.add(
          BiliPage(
            page: (map['page'] as num? ?? pages.length + 1).toInt(),
            cid: cid,
            part: (map['part'] as String? ?? '').trim(),
            durationSeconds: (map['duration'] as num?)?.toInt(),
          ),
        );
      }
    }
    if (pages.isEmpty) {
      final cid = (data['cid'] as num? ?? 0).toInt();
      if (cid <= 0) throw const BiliException('这个视频没有可播放的分P。');
      pages.add(
        BiliPage(
          page: 1,
          cid: cid,
          part: '',
          durationSeconds: (data['duration'] as num?)?.toInt(),
        ),
      );
    }
    final owner = data['owner'] is Map
        ? (data['owner'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final resolved = track.copyWith(
      aid: (data['aid'] as num? ?? track.aid).toInt(),
      bvid: data['bvid'] as String? ?? track.bvid,
      author: track.author.isEmpty
          ? (owner['name'] as String? ?? '')
          : track.author,
      cover: track.cover ?? (data['pic'] as String?),
      durationSeconds: (data['duration'] as num?)?.toInt(),
    );
    final detail = BiliVideoDetail(track: resolved, pages: pages);
    _detailCache[resolved.identity] = detail;
    _detailCache[track.identity] = detail;
    return detail;
  }

  /// Lyrics for one part: Bilibili subtitles first; when the
  /// video has none (common for music uploads, verified
  /// 2026-12-31: 合集 page 1 subtitles=0), fall back to LRCLIB
  /// synced lyrics by song title. Empty only when both miss;
  /// never throws for display use.
  Future<List<BiliLyricLine>> fetchLyrics(
    BiliTrack track, {
    int pageIndex = 0,
    String? partTitle,
  }) async {
    try {
      final detail = await fetchDetail(track);
      final page = detail.pages[pageIndex.clamp(0, detail.pages.length - 1)];
      await _ensureWbiKeys();
      final signed = _signer.sign(
        params: {
          if (detail.track.bvid.isNotEmpty) 'bvid': detail.track.bvid,
          if (detail.track.aid > 0) 'aid': detail.track.aid,
          'cid': page.cid,
        },
        imgKey: _session.imgKey!,
        subKey: _session.subKey!,
      );
      final json = await _getJson('$_api/x/player/wbi/v2', query: signed);
      final subtitle = _asMap(json['data'])['subtitle'];
      final subs = subtitle is Map ? subtitle['subtitles'] : null;
      if (subs is List && subs.isNotEmpty) {
        // Prefer Chinese subtitles when several languages exist.
        final maps = subs.whereType<Map>().toList();
        final chosen = maps.firstWhere(
          (m) => '${m['lan']}'.startsWith('zh'),
          orElse: () => maps.first,
        );
        var url = chosen['subtitle_url'] as String? ?? '';
        if (url.startsWith('//')) url = 'https:$url';
        if (url.isNotEmpty) {
          final response = await _request(
            BiliHttpRequest(method: 'GET', url: url),
          );
          final body = _asMap(response.data)['body'];
          if (body is List) {
            final lines = [
              for (final line in body)
                if (line is Map &&
                    (line['content'] as String? ?? '').trim().isNotEmpty)
                  BiliLyricLine(
                    (line['from'] as num? ?? 0).toDouble(),
                    (line['content'] as String).trim(),
                  ),
            ];
            if (lines.isNotEmpty) return lines;
          }
        }
      }
    } catch (_) {
      // fall through to LRCLIB
    }
    return _fetchLrclibLyrics(partTitle ?? track.title, track.author);
  }

  /// LRCLIB (lrclib.net) synced-lyrics fallback. Real-API
  /// verified 2026-12-31: 夜曲/周杰伦 returns synced LRC.
  Future<List<BiliLyricLine>> _fetchLrclibLyrics(
    String title,
    String author,
  ) async {
    try {
      final song = cleanSongTitle(title);
      if (song.isEmpty) return const [];
      final response = await _request(
        BiliHttpRequest(
          method: 'GET',
          url: 'https://lrclib.net/api/search',
          query: {
            'track_name': song,
            if (author.trim().isNotEmpty) 'artist_name': author.trim(),
          },
          headers: const {'User-Agent': 'DTV BiliMusic'},
        ),
      );
      final data = response.data;
      if (data is! List || data.isEmpty) return const [];
      for (final item in data) {
        if (item is! Map) continue;
        final synced = item['syncedLyrics'] as String? ?? '';
        final lines = parseLrc(synced);
        if (lines.isNotEmpty) return lines;
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Strip part numbering / brackets so 合集 part titles like
  /// 「001. 夜曲-周杰伦」 search as a song name.
  static String cleanSongTitle(String title) {
    var t = title.trim();
    t = t.replaceFirst(RegExp(r'^\d+\s*[.、\-_]\s*'), '');
    t = t.replaceAll(RegExp(r'【[^】]*】|\[[^\]]*\]|（[^）]*）|\([^)]*\)'), ' ');
    final dash = t.split(RegExp(r'\s*[-—]\s*'));
    if (dash.length > 1 && dash.first.trim().isNotEmpty) {
      t = dash.first;
    }
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<BiliLyricLine> parseLrc(String lrc) {
    final lines = <BiliLyricLine>[];
    final stamp = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
    for (final raw in lrc.split('\n')) {
      final matches = stamp.allMatches(raw).toList();
      if (matches.isEmpty) continue;
      final text = raw.replaceAll(stamp, '').trim();
      if (text.isEmpty) continue;
      for (final m in matches) {
        final at = int.parse(m.group(1)!) * 60 + double.parse(m.group(2)!);
        lines.add(BiliLyricLine(at, text));
      }
    }
    lines.sort((a, b) => a.atSeconds.compareTo(b.atSeconds));
    return lines;
  }

  /// Resolve one part to playable audio lines, fastest first.
  ///
  /// Verified against the real API (2026-12-31, signed out):
  /// without buvid view answers -412; the audio CDN answers 403
  /// without Referer; and CDN lines differ wildly — the same
  /// song's primary pulled 220KB/s while its backup managed
  /// 20KB/s (below the 27KB/s a 216kbps stream needs = 卡顿),
  /// another song's primary timed out entirely. So candidates
  /// are speed-probed concurrently and ordered by measured
  /// throughput, FLAC is deprioritised (huge, stalls), and the
  /// player falls through lines instead of failing the song.
  Future<BiliResolvedAudio> resolveAudio(
    BiliTrack track, {
    int pageIndex = 0,
  }) async {
    final detail = await fetchDetail(track);
    final index = pageIndex.clamp(0, detail.pages.length - 1);
    try {
      return await _resolveAudioOnce(detail, index);
    } on BiliException catch (e) {
      if (e.code != -412 && e.code != -352) rethrow;
      await _ensureBuvid(force: true);
      await refreshProfile();
      return _resolveAudioOnce(detail, index);
    }
  }

  Future<BiliResolvedAudio> _resolveAudioOnce(
    BiliVideoDetail detail,
    int pageIndex,
  ) async {
    await _ensureWbiKeys();
    final track = detail.track;
    final signed = _signer.sign(
      params: {
        if (track.bvid.isNotEmpty) 'bvid': track.bvid,
        if (track.aid > 0) 'avid': track.aid,
        'cid': detail.pages[pageIndex].cid,
        'fnval': 4048,
        'fnver': 0,
        'qn': 80,
        'fourk': 1,
      },
      imgKey: _session.imgKey!,
      subKey: _session.subKey!,
    );
    final json = await _getJson(
      '$_api/x/player/wbi/playurl',
      query: signed,
      fast: true,
    );
    final data = _asMap(json['data']);
    final dash = data['dash'] is Map
        ? (data['dash'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final candidates = <({List<Uri> urls, int bandwidth, bool flac})>[];
    void collect(Object? list, {bool flac = false}) {
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final urls = <Uri>[];
        for (final raw in <String>[
          if ((map['baseUrl'] as String? ?? '').isNotEmpty)
            map['baseUrl'] as String,
          if ((map['base_url'] as String? ?? '').isNotEmpty)
            map['base_url'] as String,
          for (final key in ['backupUrl', 'backup_url'])
            if (map[key] is List)
              for (final u in map[key] as List)
                if (u is String && u.isNotEmpty) u,
        ]) {
          final uri = Uri.tryParse(raw);
          if (uri != null && !urls.contains(uri)) urls.add(uri);
        }
        if (urls.isEmpty) continue;
        candidates.add((
          urls: urls,
          bandwidth: (map['bandwidth'] as num? ?? 0).toInt(),
          flac: flac,
        ));
      }
    }

    collect(dash['audio']);
    final flac = dash['flac'];
    if (flac is Map && flac['audio'] is Map) {
      collect([flac['audio']], flac: true);
    }
    if (candidates.isEmpty) {
      throw const BiliException('这个视频没有可用的音频流（可能需要大会员或已下架）。');
    }
    // Prefer the best non-FLAC quality; keep lower qualities and
    // FLAC as fallbacks. Within the chosen quality, order lines
    // by measured speed.
    candidates.sort((a, b) {
      if (a.flac != b.flac) return a.flac ? 1 : -1;
      return b.bandwidth.compareTo(a.bandwidth);
    });
    // Upstream bili-music order (1.1.79 alignment): the chosen
    // quality's baseUrl first, its backups next, then lower
    // qualities, FLAC last. The 1.1.77 speed probe reordered
    // lines by a 64KB burst — a backup line can burst fast and
    // then throttle/stop seconds in (Jason: 播几秒就停), and
    // probing also delayed every start. Upstream never probes
    // and plays smoothly on the same network, so neither do we.
    final ordered = <Uri>[];
    for (final candidate in candidates) {
      for (final uri in candidate.urls) {
        if (!ordered.contains(uri)) ordered.add(uri);
      }
    }
    return BiliResolvedAudio(
      detail: detail,
      pageIndex: pageIndex,
      urls: ordered,
      headers: biliPlaybackHeaders(cookie: _session.cookie),
    );
  }

  /// Probe candidate lines concurrently (first 128KB, 4s cap)
  /// and order by measured throughput; dead/slow lines sink.
  /// Probing is best-effort: any failure keeps the original
  /// order for that line. Uses a throwaway client so it never
  /// queues behind the rate-limited API transport.
  Future<List<Uri>> rankAudioLines(
    List<Uri> urls, {
    bool dropDead = false,
  }) async {
    if (urls.length < 2) return urls;
    final scores = await Future.wait([
      for (final url in urls) (_lineProber ?? _probeLine)(url),
    ]);
    var indexed = [for (var i = 0; i < urls.length; i++) i];
    if (dropDead) {
      // 40KB/s floor: a 216kbps stream needs 27KB/s; a line
      // under that stalls no matter what. Keep at least one.
      final alive = indexed.where((i) => scores[i] >= 40960).toList();
      if (alive.isNotEmpty) indexed = alive;
    }
    indexed.sort((a, b) {
      final byScore = scores[b].compareTo(scores[a]);
      return byScore != 0 ? byScore : a.compareTo(b);
    });
    return [for (final i in indexed) urls[i]];
  }

  Future<double> _probeLine(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..autoUncompress = false;
    try {
      final watch = Stopwatch()..start();
      final request = await client.getUrl(url);
      biliPlaybackHeaders(cookie: _session.cookie).forEach(request.headers.set);
      request.headers.set('Range', 'bytes=0-65535');
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      if (response.statusCode >= 400) return -1;
      var bytes = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 4))) {
        bytes += chunk.length;
        if (bytes >= 65536) break;
      }
      final seconds = watch.elapsedMilliseconds / 1000;
      if (bytes == 0 || seconds <= 0) return -1;
      return bytes / seconds;
    } catch (_) {
      return -1;
    } finally {
      client.close(force: true);
    }
  }
}
