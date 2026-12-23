import 'package:flutter/material.dart';

/// App brand: the real app icon (amber rounded square, navy play triangle)
/// plus a clean DTV wordmark in matching navy/amber tones.
class DtvBrandmark extends StatelessWidget {
  const DtvBrandmark({super.key, this.height = 36});

  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(height * .24);
    return Semantics(
      label: 'DTV',
      image: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: height,
            height: height,
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFF59E0B)
                      .withValues(alpha: dark ? .28 : .22),
                  blurRadius: height * .28,
                  offset: Offset(0, height * .08),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: height,
                height: height,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
              ),
            ),
          ),
          SizedBox(width: height * .3),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'D',
                  style: TextStyle(
                    color: dark ? Colors.white : const Color(0xFF14213D),
                  ),
                ),
                const TextSpan(
                  text: 'TV',
                  style: TextStyle(color: Color(0xFFF59E0B)),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: height * .74,
              fontWeight: FontWeight.w800,
              letterSpacing: height * .04,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}
