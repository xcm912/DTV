import 'package:flutter/material.dart';

/// Self-drawn small entry logos for the phone home header
/// (Jason 1.1.73): FM and Bili音乐 sit side by side as same-size
/// badges. No official brand artwork is reused — the Bili badge
/// is a pink TV-ish tile with antenna ticks and a "bili" wordmark,
/// the FM badge a radio tile. Coloured tiles with white glyphs
/// stay legible on light and dark backgrounds alike.

class BiliEntryLogo extends StatelessWidget {
  const BiliEntryLogo({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFFB7299),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: CustomPaint(
        painter: _BiliBadgePainter(),
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(top: size * 0.18),
            child: Text(
              'bili',
              style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.36,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.5,
                height: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BiliBadgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = size.width * 0.07
      ..strokeCap = StrokeCap.round;
    final cx = size.width / 2;
    final top = size.height * 0.16;
    // Antenna ticks above the wordmark.
    canvas.drawLine(
      Offset(cx - size.width * 0.22, top),
      Offset(cx - size.width * 0.05, size.height * 0.34),
      paint,
    );
    canvas.drawLine(
      Offset(cx + size.width * 0.22, top),
      Offset(cx + size.width * 0.05, size.height * 0.34),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class FmEntryLogo extends StatelessWidget {
  const FmEntryLogo({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF2563EB),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: CustomPaint(painter: _FmBadgePainter()),
    );
  }
}

class _FmBadgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.07
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = Colors.white;
    // Antenna.
    canvas.drawLine(
      Offset(w * 0.34, h * 0.42),
      Offset(w * 0.74, h * 0.14),
      stroke,
    );
    canvas.drawCircle(Offset(w * 0.74, h * 0.14), w * 0.05, fill);
    // Radio body.
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.16, h * 0.4, w * 0.68, h * 0.44),
      Radius.circular(w * 0.1),
    );
    canvas.drawRRect(body, stroke);
    // Speaker circle + dial dots.
    canvas.drawCircle(Offset(w * 0.36, h * 0.62), w * 0.11, stroke);
    canvas.drawCircle(Offset(w * 0.62, h * 0.54), w * 0.045, fill);
    canvas.drawCircle(Offset(w * 0.72, h * 0.54), w * 0.045, fill);
    canvas.drawLine(
      Offset(w * 0.56, h * 0.72),
      Offset(w * 0.78, h * 0.72),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
