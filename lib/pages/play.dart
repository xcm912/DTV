import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../widgets/video_player.dart';
import '../services/tvbox_service.dart';

class PlayPage extends ConsumerStatefulWidget {
  final String videoUrl;
  final String title;
  final bool isLive;
  final Map<String, String> httpHeaders;
  final Future<TvBoxPlayback> Function()? reloadPlayback;

  const PlayPage({
    super.key,
    required this.videoUrl,
    required this.title,
    this.isLive = true,
    this.httpHeaders = const {},
    this.reloadPlayback,
  });

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  final GlobalKey _playerKey = GlobalKey();
  TvBoxPlayback? _playback;
  bool _reloading = false;
  String? _reloadError;

  Future<void> _retry() async {
    if (_reloading || widget.reloadPlayback == null) return;
    setState(() {
      _reloading = true;
      _reloadError = null;
    });
    try {
      final playback = await widget.reloadPlayback!();
      if (mounted) setState(() => _playback = playback);
    } catch (error) {
      if (mounted) {
        setState(
          () => _reloadError = error is FormatException
              ? error.message
              : '重新解析播放地址失败',
        );
      }
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _reloading
                    ? const Center(child: CircularProgressIndicator())
                    : _reloadError != null
                    ? Center(
                        child: TextButton(
                          onPressed: _retry,
                          child: Text('$_reloadError · 重试'),
                        ),
                      )
                    : EchoVideoPlayer(
                        key: _playerKey,
                        url: _playback?.url.toString() ?? widget.videoUrl,
                        title: widget.title,
                        isLive: widget.isLive,
                        httpHeaders: _playback?.headers ?? widget.httpHeaders,
                        onRetry: widget.reloadPlayback == null ? null : _retry,
                        referer:
                            widget.isLive && widget.videoUrl.startsWith('http')
                            ? Uri.parse(widget.videoUrl).origin
                            : '',
                      ),
              ),
            ),

            // Back button - 采用与点播页一致的简洁风格
            Positioned(
              top: 40,
              left: 20,
              child: IconButton(
                icon: const Icon(
                  LucideIcons.chevronLeft,
                  size: 28,
                  color: Colors.white,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
