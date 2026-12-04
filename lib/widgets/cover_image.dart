import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/config_service.dart';

/// 通用封面图片组件
/// - 采用静态处理逻辑，避免 FutureBuilder 频繁触发
/// - 内部自动处理豆瓣代理逻辑
class CoverImage extends ConsumerStatefulWidget {
  final String imageUrl;
  final BoxFit fit;
  final Widget? placeholder;
  final Widget? errorWidget;
  final double aspectRatio;

  const CoverImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.errorWidget,
    this.aspectRatio = 2 / 3,
  });

  @override
  ConsumerState<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends ConsumerState<CoverImage> {
  String? _processedUrl;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _processUrl();
  }

  @override
  void didUpdateWidget(CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _processUrl();
    }
  }

  void _processUrl() async {
    final request = ++_request;
    final original = widget.imageUrl;
    if (!original.contains('doubanio.com')) {
      _processedUrl = original;
      return;
    }
    _processedUrl = null;
    var processed = original;
    try {
      processed = await ref.read(configServiceProvider).processImageUrl(original);
    } catch (_) {
      // A proxy preference failure still allows a direct cover request.
    }
    if (mounted && request == _request) setState(() => _processedUrl = processed);
  }

  @override
  Widget build(BuildContext context) {
    final loadingPlaceholder = widget.placeholder ?? ColoredBox(
      color: Theme.of(context).brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.05)
          : Colors.black.withValues(alpha: 0.05),
    );
    final finalUrl = _processedUrl;
    final uri = finalUrl != null && finalUrl.length <= 8192 ? Uri.tryParse(finalUrl) : null;
    final unavailable = widget.errorWidget ?? const ColoredBox(
      color: Colors.black12,
      child: Center(child: Icon(Icons.broken_image_outlined, size: 24, color: Colors.grey)),
    );

    return AspectRatio(
      aspectRatio: widget.aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (finalUrl == null) return loadingPlaceholder;
          if (uri == null || !const {'http', 'https'}.contains(uri.scheme) ||
              uri.host.isEmpty || uri.userInfo.isNotEmpty) {
            return unavailable;
          }

          final pixels = constraints.maxHeight * MediaQuery.devicePixelRatioOf(context);
          const decodeHeights = [128, 192, 256, 384, 420];
          final decodeHeight = decodeHeights.firstWhere(
            (height) => height >= pixels, orElse: () => decodeHeights.last,
          );
          return CachedNetworkImage(
            imageUrl: finalUrl,
            fit: widget.fit,
            httpHeaders: widget.imageUrl.contains('doubanio.com')
                ? const {'Referer': 'https://movie.douban.com/'}
                : null,
            memCacheHeight: decodeHeight,
            maxHeightDiskCache: 540,
            placeholder: (context, url) => loadingPlaceholder,
            errorWidget: (context, url, error) => unavailable,
          );
        },
      ),
    );
  }
}
