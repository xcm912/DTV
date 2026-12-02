import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../services/hiker_http.dart';

class HikerCover extends StatefulWidget {
  const HikerCover({super.key, required this.address, this.reader = false});

  final String address;
  final bool reader;

  @override
  State<HikerCover> createState() => _HikerCoverState();
}

class _HikerCoverState extends State<HikerCover> {
  late Future<Uint8List?> _cover = _load(widget.address);

  @override
  void didUpdateWidget(HikerCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) _cover = _load(widget.address);
  }

  static Future<Uint8List?> _load(String address) async {
    if (address.startsWith('data:image/')) {
      return Uri.tryParse(address)?.data?.contentAsBytes();
    }
    final parts = address.split('@Referer=');
    final uri = HikerHttp.url(parts.first);
    if (uri == null) return null;
    return HikerHttp.readBytes(
      uri,
      headers: HikerHttp.headers({
        'Referer': parts.length == 2 ? parts.last : uri.origin,
      }),
      maxBytes: 2 * 1024 * 1024,
      timeout: const Duration(seconds: 6),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(LucideIcons.image, size: 20)),
    );
    if (widget.reader) {
      return FutureBuilder<Uint8List?>(
        future: _cover,
        builder: (_, snapshot) => snapshot.hasData
            ? Image.memory(
                snapshot.data!,
                fit: BoxFit.fitWidth,
                cacheWidth: 1200,
                errorBuilder: (_, _, _) =>
                    SizedBox(height: 80, child: placeholder),
              )
            : SizedBox(height: 80, child: placeholder),
      );
    }
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: FutureBuilder<Uint8List?>(
        future: _cover,
        builder: (_, snapshot) => snapshot.hasData
            ? Image.memory(
                snapshot.data!,
                cacheWidth: 320,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              )
            : placeholder,
      ),
    );
  }
}
