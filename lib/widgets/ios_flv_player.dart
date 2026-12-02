import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class IosFlvPlayer extends StatefulWidget {
  const IosFlvPlayer({super.key, required this.url, required this.headers});

  final Uri url;
  final Map<String, String> headers;

  @override
  State<IosFlvPlayer> createState() => _IosFlvPlayerState();
}

class _IosFlvPlayerState extends State<IosFlvPlayer> {
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  String? _error;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      MediaKit.ensureInitialized();
      final previous = _player;
      await _errors?.cancel();
      if (previous != null) await previous.dispose();
      if (!mounted) return;
      final player = Player();
      _player = player;
      _errors = player.stream.error.listen((message) {
        if (mounted && identical(_player, player)) {
          setState(() => _error = 'FLV 直播加载失败');
        }
      });
      setState(() {
        _error = null;
        _video = VideoController(player);
      });
      await player.open(
        Media(widget.url.toString(), httpHeaders: widget.headers),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'FLV 直播加载失败');
    }
  }

  @override
  void dispose() {
    unawaited(_errors?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    if (_error != null) {
      return Center(
        child: TextButton(onPressed: _open, child: Text('$_error · 重试')),
      );
    }
    return video == null
        ? const Center(child: CircularProgressIndicator())
        : Video(controller: video);
  }
}
