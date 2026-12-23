import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One field on the phone form served by [QrInputSession].
class QrFormField {
  const QrFormField({
    required this.key,
    required this.label,
    this.hint = '',
    this.required = false,
    this.isSwitch = false,
    this.initialValue = '',
    this.initialSwitch = false,
    this.maxLength = 2048,
  });

  final String key;
  final String label;
  final String hint;
  final bool required;
  final bool isSwitch;
  final String initialValue;
  final bool initialSwitch;
  final int maxLength;
}

/// Returns null on success, or an error message shown on the phone so the
/// user can correct the form and submit again.
typedef QrSubmitHandler = Future<String?> Function(Map<String, String> values);

/// A one-shot LAN form server for entering text on a phone instead of with
/// a TV remote. The dialog shows [url] as a QR code; the phone opens it,
/// fills the form and submits. The token in the path is random and the
/// server stops on success, [close], or [timeout].
class QrInputSession {
  QrInputSession._(
    this._server,
    this.token,
    this.url,
    this._title,
    this._fields,
    this._onSubmit,
  );

  final HttpServer _server;
  final String token;
  final String url;
  final String _title;
  final List<QrFormField> _fields;
  final QrSubmitHandler _onSubmit;

  Timer? _timer;
  bool _closed = false;
  bool _submitting = false;
  final _done = Completer<bool>();

  /// Completes true after a successful submit, false on close/timeout.
  Future<bool> get done => _done.future;
  bool get isClosed => _closed;

  static Future<QrInputSession> start({
    required String title,
    required List<QrFormField> fields,
    required QrSubmitHandler onSubmit,
    Duration timeout = const Duration(minutes: 5),
    String? lanAddressOverride,
  }) async {
    final lanAddress = lanAddressOverride ?? await findLanAddress();
    if (lanAddress == null) {
      throw StateError('未找到局域网地址，请确认电视与手机连接同一 Wi-Fi');
    }
    final token = _randomToken();
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    final session = QrInputSession._(
      server,
      token,
      'http://$lanAddress:${server.port}/$token',
      title,
      fields,
      onSubmit,
    );
    server.listen(session._handle, onError: (_) {});
    session._timer = Timer(timeout, session.close);
    return session;
  }

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(
      24,
      (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[random.nextInt(36)],
    ).join();
  }

  /// First private IPv4 address (192.168/16, 10/8, 172.16/12), preferring
  /// Wi-Fi/ethernet interfaces over VPN/tunnel ones.
  static Future<String?> findLanAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final candidates = <(int, String)>[];
      for (final interface in interfaces) {
        final name = interface.name.toLowerCase();
        final penalty =
            (name.contains('tun') ||
                name.contains('vpn') ||
                name.contains('ppp') ||
                name.contains('docker') ||
                name.contains('veth'))
            ? 10
            : 0;
        for (final address in interface.addresses) {
          final score = _privateScore(address.address);
          if (score != null) candidates.add((score + penalty, address.address));
        }
      }
      if (candidates.isEmpty) return null;
      candidates.sort((a, b) => a.$1.compareTo(b.$1));
      return candidates.first.$2;
    } catch (_) {
      return null;
    }
  }

  static int? _privateScore(String address) {
    final parts = address.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return null;
    if (parts[0] == 192 && parts[1] == 168) return 0;
    if (parts[0] == 10) return 1;
    if (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31) return 2;
    return null;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.uri.path != '/$token') {
        await _respond(request, HttpStatus.notFound, '页面不存在或二维码已失效');
        return;
      }
      if (request.method == 'GET') {
        await _respond(request, HttpStatus.ok, _formHtml(), html: true);
        return;
      }
      if (request.method != 'POST') {
        await _respond(request, HttpStatus.methodNotAllowed, '不支持的请求');
        return;
      }
      if (_submitting) {
        await _respond(request, HttpStatus.conflict, '正在处理，请稍候');
        return;
      }
      final contentType = request.headers.contentType;
      if (contentType == null ||
          contentType.mimeType != 'application/x-www-form-urlencoded') {
        await _respond(request, HttpStatus.unsupportedMediaType, '提交格式不正确');
        return;
      }
      final body = await _readBody(request);
      if (body == null) {
        await _respond(request, HttpStatus.requestEntityTooLarge, '提交内容过长');
        return;
      }
      final params = Uri.splitQueryString(body);
      final values = <String, String>{};
      for (final field in _fields) {
        if (field.isSwitch) {
          values[field.key] = params[field.key] == 'on' ? 'true' : 'false';
          continue;
        }
        final value = (params[field.key] ?? '').trim();
        if (value.length > field.maxLength) {
          await _respond(
            request,
            HttpStatus.ok,
            _formHtml(error: '「${field.label}」内容过长', values: params),
            html: true,
          );
          return;
        }
        if (field.required && value.isEmpty) {
          await _respond(
            request,
            HttpStatus.ok,
            _formHtml(error: '请填写「${field.label}」', values: params),
            html: true,
          );
          return;
        }
        values[field.key] = value;
      }
      _submitting = true;
      String? error;
      try {
        error = await _onSubmit(values);
      } catch (failure) {
        error = failure is FormatException
            ? failure.message.toString()
            : '添加失败，请检查后重试';
      } finally {
        _submitting = false;
      }
      if (error != null) {
        await _respond(
          request,
          HttpStatus.ok,
          _formHtml(error: error, values: params),
          html: true,
        );
        return;
      }
      await _respond(request, HttpStatus.ok, _successHtml(), html: true);
      if (!_done.isCompleted) _done.complete(true);
      // Give the phone a moment to receive the success page before the
      // one-shot server goes away.
      Timer(const Duration(milliseconds: 300), close);
    } catch (_) {
      try {
        await _respond(request, HttpStatus.internalServerError, '处理失败，请重试');
      } catch (_) {}
    }
  }

  Future<String?> _readBody(HttpRequest request) async {
    const maxBytes = 32 * 1024;
    final chunks = <int>[];
    await for (final chunk in request) {
      chunks.addAll(chunk);
      if (chunks.length > maxBytes) return null;
    }
    return utf8.decode(chunks);
  }

  Future<void> _respond(
    HttpRequest request,
    int status,
    String body, {
    bool html = false,
  }) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType(
      'text',
      html ? 'html' : 'plain',
      charset: 'utf-8',
    );
    request.response.headers.set('Cache-Control', 'no-store');
    request.response.write(body);
    await request.response.close();
  }

  String _escape(String value) => const HtmlEscape().convert(value);

  String _formHtml({String? error, Map<String, String> values = const {}}) {
    final fields = StringBuffer();
    for (final field in _fields) {
      if (field.isSwitch) {
        final checked =
            (values[field.key] == 'on' ||
                (values.isEmpty && field.initialSwitch))
            ? ' checked'
            : '';
        fields.write(
          '<label class="switch-row"><span>${_escape(field.label)}</span>'
          '<input type="checkbox" name="${field.key}"$checked></label>',
        );
      } else {
        final value = _escape(values[field.key] ?? field.initialValue);
        fields.write(
          '<label>${_escape(field.label)}'
          '<input name="${field.key}" value="$value" '
          'placeholder="${_escape(field.hint)}" '
          'maxlength="${field.maxLength}" '
          '${field.required ? 'required ' : ''}'
          'autocomplete="off" autocapitalize="off" spellcheck="false">'
          '</label>',
        );
      }
    }
    return '''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${_escape(_title)} · DTV</title>
<style>
body{font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;background:#f2f2f7;margin:0;padding:24px 16px;color:#111}
.card{max-width:480px;margin:0 auto;background:#fff;border-radius:24px;padding:28px 24px;box-shadow:0 8px 32px rgba(0,0,0,.08)}
h1{font-size:22px;margin:0 0 20px}
label{display:block;font-size:14px;font-weight:600;margin-bottom:16px}
input[type=text],input:not([type]){display:block;width:100%;box-sizing:border-box;margin-top:8px;padding:14px;border:none;border-radius:12px;background:#f2f2f7;font-size:16px}
.switch-row{display:flex;justify-content:space-between;align-items:center;background:#f2f2f7;border-radius:12px;padding:14px}
.switch-row input{width:24px;height:24px}
button{width:100%;padding:16px;border:none;border-radius:14px;background:#111;color:#fff;font-size:16px;font-weight:700}
.error{background:#ffe9e9;color:#c00;border-radius:12px;padding:12px 14px;margin-bottom:16px;font-size:14px}
.tip{color:#888;font-size:13px;text-align:center;margin-top:16px}
</style></head><body><div class="card">
<h1>${_escape(_title)}</h1>
${error == null ? '' : '<div class="error">${_escape(error)}</div>'}
<form method="post" action="/$token">$fields
<button type="submit">添加</button></form>
<p class="tip">提交后电视端会自动完成添加</p>
</div></body></html>''';
  }

  String _successHtml() => '''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>添加成功 · DTV</title>
<style>body{font-family:-apple-system,"PingFang SC",sans-serif;background:#f2f2f7;margin:0;padding:64px 16px;text-align:center;color:#111}
.ok{font-size:56px}h1{font-size:24px}p{color:#888}</style></head>
<body><div class="ok">✅</div><h1>添加成功</h1><p>电视端已完成添加，可以关闭此页面了</p></body></html>''';

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    if (!_done.isCompleted) _done.complete(false);
    await _server.close(force: true);
  }
}
