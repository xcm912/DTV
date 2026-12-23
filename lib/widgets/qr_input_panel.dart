import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/qr_input_service.dart';

/// Shows a QR code for one-shot phone form input. Starts the LAN server
/// when mounted and stops it when removed, on success, or after timeout.
/// Excluded from focus so it never steals the dialog's remote focus.
class QrInputPanel extends StatefulWidget {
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
  State<QrInputPanel> createState() => _QrInputPanelState();
}

class _QrInputPanelState extends State<QrInputPanel> {
  QrInputSession? _session;
  String? _error;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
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
                  (_expired ? '二维码已过期，重新打开此窗口再扫' : '手机扫码输入\n需与电视同一 Wi-Fi'),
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
