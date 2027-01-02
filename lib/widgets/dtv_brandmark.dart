import 'package:flutter/material.dart';

/// App brand: Jason-approved gradient wordmark (metallic DTV letters with a
/// swoosh arc, navy -> amber; dark theme starts from a lighter blue so the
/// D stays readable). The artwork is a transparent PNG per theme.
class DtvBrandmark extends StatelessWidget {
  const DtvBrandmark({super.key, this.height = 36});

  final double height;

  /// Artwork aspect ratio (460x149).
  static const double aspectRatio = 460 / 149;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: 'DTV',
      image: true,
      child: Image.asset(
        dark
            ? 'assets/icon/dtv_logo_dark.png'
            : 'assets/icon/dtv_logo_light.png',
        height: height,
        width: height * aspectRatio,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}
