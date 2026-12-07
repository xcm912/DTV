import 'dart:convert';
import 'dart:io';

/// Cookies belong to one plugin and retain their domain, path and expiry.
class IduanJuSession {
  IduanJuSession(List<dynamic> rows)
    : cookies = {
        for (final row in rows.whereType<Map>())
          cookieKey(row): Map<String, dynamic>.from(row),
      }.values.toList();

  final List<Map<String, dynamic>> cookies;

  static String _domain(Map row) =>
      '${row['domain'] ?? ''}'.toLowerCase().replaceFirst(RegExp(r'^\.'), '');

  static (Object?, String, String, bool) cookieKey(Map row) => (
    row['name'],
    _domain(row),
    '${row['path'] ?? '/'}',
    row['hostOnly'] == true,
  );

  String header(Uri uri) {
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    final matching =
        cookies.where((c) {
          final host = _domain(c);
          final expiry = (c['expires'] as num?) ?? -1;
          final path = '${c['path'] ?? '/'}';
          final requestPath = uri.path.isEmpty ? '/' : uri.path;
          return (expiry < 0 || expiry > now) &&
              (uri.host == host ||
                  c['hostOnly'] != true && uri.host.endsWith('.$host')) &&
              (requestPath == path ||
                  requestPath.startsWith(
                    path.endsWith('/') ? path : '$path/',
                  )) &&
              (c['secure'] != true || uri.scheme == 'https');
        }).toList()..sort(
          (a, b) => '${b['path']}'.length.compareTo('${a['path']}'.length),
        );
    return matching.map((c) => '${c['name']}=${c['value']}').join('; ');
  }

  void receive(Uri uri, List<Cookie> values) {
    for (final cookie in values) {
      final domain =
          cookie.domain?.toLowerCase().replaceFirst(RegExp(r'^\.'), '') ??
          uri.host;
      if (!domain.contains('.') ||
          uri.host != domain && !uri.host.endsWith('.$domain')) {
        continue;
      }
      final lastSlash = uri.path.lastIndexOf('/');
      final directory = lastSlash > 0 ? uri.path.substring(0, lastSlash) : '/';
      final path = cookie.path?.startsWith('/') == true
          ? cookie.path!
          : (directory.isEmpty ? '/' : directory);
      final key = (cookie.name, domain, path, cookie.domain == null);
      cookies.removeWhere((c) => cookieKey(c) == key);
      if (cookie.maxAge != null && cookie.maxAge! <= 0 ||
          cookie.maxAge == null &&
              cookie.expires != null &&
              cookie.expires!.isBefore(DateTime.now())) {
        continue;
      }
      cookies.add({
        'name': cookie.name,
        'value': cookie.value,
        'domain': domain,
        'path': path,
        'hostOnly': cookie.domain == null,
        'secure': cookie.secure,
        'httpOnly': cookie.httpOnly,
        'expires': cookie.maxAge != null
            ? DateTime.now().millisecondsSinceEpoch / 1000 + cookie.maxAge!
            : (cookie.expires?.millisecondsSinceEpoch ?? -1000) / 1000,
      });
    }
    if (cookies.length > 300) cookies.removeRange(0, cookies.length - 300);
  }

  static void validate(List<dynamic> rows) {
    if (rows.length > 300 ||
        utf8.encode(jsonEncode(rows)).length > 128 * 1024) {
      throw const FormatException('Cookie 数据过大');
    }
    for (final row in rows) {
      if (row is! Map ||
          row['name'] is! String ||
          row['value'] is! String ||
          row['domain'] is! String ||
          row['path'] is! String ||
          row['expires'] != null && row['expires'] is! num ||
          !RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$").hasMatch(row['name']) ||
          RegExp(r'[\x00-\x20\x7f;]').hasMatch(row['value']) ||
          !RegExp(
            r'^\.?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$',
          ).hasMatch(row['domain']) ||
          !row['path'].startsWith('/')) {
        throw const FormatException('Cookie 格式无效');
      }
    }
  }
}
