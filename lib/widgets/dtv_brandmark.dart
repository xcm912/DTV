import 'package:flutter/material.dart';

/// A vector wordmark keeps the brand sharp on phones, desktops and TVs.
class DtvBrandmark extends StatelessWidget {
  const DtvBrandmark({super.key, this.height = 42});
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'DTV',
    image: true,
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Image.asset('assets/icon/brand_emblem.png', width: height, height: height,
        filterQuality: FilterQuality.high),
      SizedBox(width: height * .23),
      CustomPaint(size: Size(height * 1.72, height * .63),
        painter: _WordmarkPainter(Theme.of(context).colorScheme.onSurface)),
    ]),
  );
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 94, size.height / 34);
    final paint = Paint()..color = color..style = PaintingStyle.stroke
      ..strokeWidth = 5.5..strokeCap = StrokeCap.square..strokeJoin = StrokeJoin.round;
    // Open counters, squared terminals and an angled V form one coherent mark.
    canvas.drawPath(Path()..moveTo(4, 3)..lineTo(4, 31)..lineTo(14, 31)
      ..cubicTo(32, 31, 32, 3, 14, 3)..close(), paint);
    canvas.drawPath(Path()..moveTo(36, 3)..lineTo(60, 3)
      ..moveTo(48, 3)..lineTo(48, 31), paint);
    canvas.drawPath(Path()..moveTo(66, 3)..lineTo(78, 31)..lineTo(90, 3), paint);
  }

  @override
  bool shouldRepaint(_WordmarkPainter oldDelegate) => color != oldDelegate.color;
}
