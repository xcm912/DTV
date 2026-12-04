import 'package:flutter/material.dart';

class DtvBrandmark extends StatelessWidget {
  const DtvBrandmark({super.key, this.height = 36});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'DTV',
      image: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/icon/brand_emblem.png',
            width: height,
            height: height,
            filterQuality: FilterQuality.high,
          ),
          SizedBox(width: height * .24),
          CustomPaint(
            size: Size(height * 1.98, height * .67),
            painter: _WordmarkPainter(Theme.of(context).brightness),
          ),
        ],
      ),
    );
  }
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter(this.brightness);

  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    const bounds = Rect.fromLTWH(0, 0, 96, 32);
    final gradient = LinearGradient(
      begin: Alignment.bottomLeft,
      end: Alignment.topRight,
      colors: brightness == Brightness.dark
          ? const [Color(0xFFF77CCD), Color(0xFFA899FF), Color(0xFF41DFC9)]
          : const [Color(0xFFBC287E), Color(0xFF6440DB), Color(0xFF00867D)],
      stops: const [0, .52, 1],
    );
    final paint = Paint()..shader = gradient.createShader(bounds);
    canvas.scale(size.width / bounds.width, size.height / bounds.height);

    final letterD = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(9, 3)
      ..lineTo(21, 3)
      ..cubicTo(31, 3, 35, 9, 33, 17)
      ..cubicTo(31, 25, 26, 29, 17, 29)
      ..lineTo(2, 29)
      ..close()
      ..moveTo(14.5, 10)
      ..lineTo(11.2, 22)
      ..lineTo(17.8, 22)
      ..cubicTo(22, 22, 24.5, 20, 25.6, 16)
      ..cubicTo(26.7, 12, 24.7, 10, 20.5, 10)
      ..close();
    final letterT = Path()
      ..moveTo(38, 3)
      ..lineTo(64, 3)
      ..lineTo(62.2, 10)
      ..lineTo(53.5, 10)
      ..lineTo(48.4, 29)
      ..lineTo(40.4, 29)
      ..lineTo(45.5, 10)
      ..lineTo(36.1, 10)
      ..close();
    final letterV = Path()
      ..moveTo(66.5, 3)
      ..lineTo(74.7, 3)
      ..lineTo(77, 20.2)
      ..lineTo(87.6, 3)
      ..lineTo(95.6, 3)
      ..lineTo(79.3, 29)
      ..lineTo(71.5, 29)
      ..close();
    canvas.drawPath(letterD, paint);
    canvas.drawPath(letterT, paint);
    canvas.drawPath(letterV, paint);
  }

  @override
  bool shouldRepaint(_WordmarkPainter oldDelegate) =>
      brightness != oldDelegate.brightness;
}
