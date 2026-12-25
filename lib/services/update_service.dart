import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/edit_dialog.dart';
import '../widgets/zen_ui.dart';

/// In-app update: 关于 DTV → check GitHub Releases latest → one-tap
/// download + overlay install on Android/TV (fixed signing keeps
/// data). Downloads go through Jason's proxy first
/// (proxy prefix + github url) and fall back to the
/// direct GitHub link. Windows/iOS get the download link / release
/// page (iOS is unsigned, no automatic install).
class UpdateService {
  static const String githubRepo = 'xcm912/DTV';
  static const String releaseUrl = 'https://github.com/$githubRepo/releases';
  static const String apiUrl =
      'https://api.github.com/repos/$githubRepo/releases/latest';
  static const String proxyPrefix = 'https://445569.pages.dev/';
  static const _channel = MethodChannel('dtv/update');

  /// Proxy-first download URL for a GitHub asset URL.
  static String proxiedUrl(String url) =>
      url.startsWith(proxyPrefix) ? url : '$proxyPrefix$url';

  static bool hasNewVersion(String current, String latest) {
    if (latest.isEmpty) return false;
    List<int> parts(String v) =>
        v.replaceAll('v', '').split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final curr = parts(current);
    final late = parts(latest);
    for (var i = 0; i < 3; i++) {
      final c = i < curr.length ? curr[i] : 0;
      final l = i < late.length ? late[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  /// Pick the release asset for this platform from the GitHub API
  /// `assets` list. Android/TV: .apk; Windows: .zip; iOS: .ipa.
  static Map<String, dynamic>? pickAsset(
    List<dynamic> assets, {
    TargetPlatform? platform,
  }) {
    final target = platform ?? defaultTargetPlatform;
    final ext = switch (target) {
      TargetPlatform.android => '.apk',
      TargetPlatform.windows => '.zip',
      TargetPlatform.iOS => '.ipa',
      _ => null,
    };
    if (ext == null) return null;
    for (final asset in assets.whereType<Map>()) {
      final name = asset['name']?.toString().toLowerCase() ?? '';
      if (name.endsWith(ext)) return Map<String, dynamic>.from(asset);
    }
    return null;
  }

  static Future<void> checkUpdate(
    BuildContext context, {
    bool showNoUpdate = false,
  }) async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      Response<dynamic> response;
      try {
        response = await dio.get(
          apiUrl,
          options: Options(validateStatus: (status) => status! < 500),
        );
      } catch (_) {
        // Direct API unreachable (common on TV networks): retry via proxy.
        response = await dio.get(
          proxiedUrl(apiUrl),
          options: Options(validateStatus: (status) => status! < 500),
        );
      }
      if (!context.mounted) return;
      if (response.statusCode == 200 && response.data is Map) {
        final data = Map<String, dynamic>.from(response.data as Map);
        final latestVersion =
            data['tag_name']?.toString().replaceAll('v', '') ?? '';
        final packageInfo = await PackageInfo.fromPlatform();
        if (!context.mounted) return;
        if (hasNewVersion(packageInfo.version, latestVersion)) {
          final assets = (data['assets'] as List?) ?? const [];
          _showUpdateDialog(
            context,
            latestVersion,
            data['body']?.toString() ?? '发现新版本，建议立即更新。',
            pickAsset(assets),
          );
        } else if (showNoUpdate) {
          _showSnackBar(context, '当前已是最新版本 v${packageInfo.version}');
        }
      } else if (showNoUpdate) {
        _showSnackBar(context, '检查更新失败，请稍后再试');
      }
    } catch (_) {
      if (showNoUpdate && context.mounted) {
        _showSnackBar(context, '检查更新失败：请检查网络连接');
      }
    }
  }

  static void _showSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  static void _showUpdateDialog(
    BuildContext context,
    String version,
    String changelog,
    Map<String, dynamic>? asset,
  ) {
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final assetUrl = asset?['browser_download_url']?.toString();
    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: Text('发现新版本 v$version'),
        width: 460,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('更新内容：', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: SingleChildScrollView(
                child: Text(
                  changelog,
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
              ),
            ),
            if (isAndroid && assetUrl != null) ...[
              const SizedBox(height: 12),
              const Text(
                '点「下载并安装」即可覆盖升级，数据和设置都会保留。',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              '稍后再说',
              style: TextStyle(color: Theme.of(context).colorScheme.secondary),
            ),
          ),
          ZenButton(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            borderRadius: 12,
            onPressed: () async {
              if (isAndroid && assetUrl != null) {
                Navigator.pop(context);
                await _downloadAndInstall(context, assetUrl);
              } else {
                final url = Uri.parse(
                  assetUrl == null ? releaseUrl : proxiedUrl(assetUrl),
                );
                final launched = await launchUrl(
                  url,
                  mode: LaunchMode.externalApplication,
                );
                if (!launched && context.mounted) {
                  _showSnackBar(context, '无法打开下载链接，请手动前往浏览器访问');
                }
              }
            },
            child: Text(
              isAndroid && assetUrl != null ? '下载并安装' : '前往下载',
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  /// Download the APK (proxy first, direct fallback) with progress,
  /// then hand it to the system installer for overlay install.
  static Future<void> _downloadAndInstall(
    BuildContext context,
    String assetUrl,
  ) async {
    final progress = ValueNotifier<double?>(null);
    var cancelled = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('正在下载新版本'),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (_, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: value),
              const SizedBox(height: 12),
              Text(
                value == null
                    ? '连接中…'
                    : '已下载 ${(value * 100).clamp(0, 100).toStringAsFixed(0)}%',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.pop(dialogContext);
            },
            child: const Text('取消'),
          ),
        ],
      ),
    );

    String? path;
    Object? lastError;
    for (final url in [proxiedUrl(assetUrl), assetUrl]) {
      if (cancelled) return;
      try {
        final dir = await getTemporaryDirectory();
        path = '${dir.path}/dtv-update.apk';
        await Dio().download(
          url,
          path,
          onReceiveProgress: (received, total) {
            if (total > 0) progress.value = received / total;
          },
          options: Options(
            receiveTimeout: const Duration(minutes: 10),
            followRedirects: true,
          ),
        );
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        path = null;
      }
    }
    if (!context.mounted || cancelled) return;
    Navigator.pop(context); // progress dialog
    if (path == null || lastError != null) {
      _showSnackBar(context, '下载失败，请检查网络后重试');
      return;
    }
    // Android 8+: per-app install grant. Guide the user if missing.
    var canInstall = true;
    try {
      canInstall = await _channel.invokeMethod<bool>('canInstall') ?? true;
    } catch (_) {}
    if (!context.mounted) return;
    if (!canInstall) {
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('需要允许安装'),
          content: const Text(
            '第一次在应用内更新，需要允许 DTV 安装应用。点「去设置」打开开关，回来再点一次「关于 DTV」即可。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('去设置'),
            ),
          ],
        ),
      );
      if (go == true) {
        try {
          await _channel.invokeMethod('openInstallSettings');
        } catch (_) {}
      }
      return;
    }
    try {
      await _channel.invokeMethod('installApk', {'path': path});
    } catch (_) {
      if (context.mounted) {
        _showSnackBar(context, '无法打开安装器，请到发布页手动下载安装');
      }
    }
  }
}
