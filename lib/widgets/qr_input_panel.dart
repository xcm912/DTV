import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/android_tv_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/qr_input_service.dart';

/// Shows a QR code for one-shot phone form input. Starts the LAN server
/// when mounted and stops it when removed, on success, or after timeout.
/// Excluded from focus so it never steals the dialog's remote focus.
class QrInputPanel extends ConsumerStatefulWidget {
  const QrInputPanel({
    super.key,
    required this.title,
    required this.fields,
    required this.onSubmit,
    required this.onSuccess,
    this.size = 132,
  });

  final String title;
  final List<QrFormField> fields;
  final QrSubmitHandler onSubmit;
  final VoidCallback onSuccess;
  final double size;

  @override
  ConsumerState<QrInputPanel> createState() => _QrInputPanelState();
}

class _QrInputPanelState extends ConsumerState<QrInputPanel> {
  QrInputSession? _session;
  String? _error;
  bool _expired = false;
  bool _started = false;

  /// QR phone-input only makes sense where typing is painful: Android
  /// TV (remote) and desktop (Windows/macOS/Linux, scan with phone).
  /// On iOS/Android phones the user already has a keyboard in hand, so
  /// the panel (and its LAN server) stays hidden there.
  bool get _enabled {
    final platform = Theme.of(context).platform;
    if (platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux) {
      return true;
    }
    return isTvMode(context, ref.read(androidTvProvider).value ?? false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStart());
  }

  void _maybeStart() {
    if (!mounted || _started || !_enabled) return;
    _started = true;
    _start();
  }

  Future<void> _start() async {
    try {
      final session = await QrInputSession.start(
        title: widget.title,
        fields: widget.fields,
        onSubmit: widget.onSubmit,
      );
      if (!mounted) {
        await session.close();
        return;
      }
      setState(() => _session = session);
      unawaited(
        session.done.then((success) {
          if (!mounted) return;
          if (success) {
            widget.onSuccess();
          } else {
            setState(() => _expired = true);
          }
        }),
      );
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is StateError ? error.message : '扫码服务启动失败',
        );
      }
    }
  }

  @override
  void dispose() {
    unawaited(_session?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(androidTvProvider);
    if (!_enabled) return const SizedBox.shrink();
    if (!_started) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStart());
    }
    final theme = Theme.of(context);
    final session = _session;
    return ExcludeFocus(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: widget.size,
            height: widget.size,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: session == null
                ? Center(
                    child: _error == null && !_expired
                        ? const CircularProgressIndicator()
                        : Icon(
                            Icons.qr_code_2,
                            size: 40,
                            color: Colors.grey.shade400,
                          ),
                  )
                : QrImageView(
                    data: session.url,
                    version: QrVersions.auto,
                    backgroundColor: Colors.white,
                  ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: widget.size + 24,
            child: Text(
              _error ??
                  (_expired ? '二维码已过期，重新打开此窗口再扫' : '手机扫码输入\n需在同一局域网'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: theme.colorScheme.secondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether QR phone-input should be offered on this device (TV remote
/// or desktop; hidden on phones that already have a keyboard).
bool qrInputEnabled(BuildContext context, WidgetRef ref) {
  final platform = Theme.of(context).platform;
  if (platform == TargetPlatform.windows ||
      platform == TargetPlatform.macOS ||
      platform == TargetPlatform.linux) {
    return true;
  }
  return isTvMode(context, ref.read(androidTvProvider).value ?? false);
}

/// Generic "手机扫码输入" button: opens a dialog with a QR code; the
/// phone form submission delivers values to [onValues]. Reused by
/// search, live subscription and every enhanced-source input dialog
/// so each call site only declares its fields. Hidden off TV/desktop.
class QrInputButton extends ConsumerWidget {
  const QrInputButton({
    super.key,
    required this.title,
    required this.fields,
    required this.onValues,
    this.label = '手机扫码输入',
    this.focusNode,
  });

  final String title;
  final List<QrFormField> fields;
  final void Function(Map<String, String> values) onValues;
  final String label;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(androidTvProvider);
    if (!qrInputEnabled(context, ref)) return const SizedBox.shrink();
    return OutlinedButton.icon(
      focusNode: focusNode,
      icon: const Icon(Icons.qr_code_2, size: 18),
      label: Text(label),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrInputPanel(
                title: title,
                fields: fields,
                size: 180,
                onSubmit: (values) async {
                  // Close the QR dialog first, then deliver values: many
                  // call sites pop their own parent dialog in onValues,
                  // and Navigator.pop always pops the topmost route, so
                  // delivering first popped the QR dialog with the
                  // values and the delayed pop discarded the parent
                  // dialog as cancelled (web-source QR add did nothing).
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    onValues(values);
                  });
                  return null;
                },
                onSuccess: () {},
              ),
              const SizedBox(height: 8),
              const Text('用手机扫码填写，提交后这里自动生效（同一局域网）'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }
}
