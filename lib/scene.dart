import 'package:flutter/material.dart';

/// Decorative route motif, with no geographic labels or user location.
class RouteArtwork extends StatelessWidget {
  const RouteArtwork({super.key});
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _MapPainter(dark)),
            const Align(
              alignment: Alignment(.52, -.18),
              child: FractionalTranslation(
                translation: Offset(.26, -.35),
                child: Icon(
                  Icons.directions_bus_rounded,
                  size: 27,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  final bool dark;
  const _MapPainter(this.dark);
  @override
  void paint(Canvas c, Size size) {
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final area = Offset.zero & size;
    final base = dark ? const Color(0xff172337) : const Color(0xffeff5ff);
    final roads = dark ? const Color(0xff344560) : Colors.white;
    c.drawRect(area, paint..color = base);
    c.save();
    final pin = Offset(size.width * .76, size.height * .41);
    c.translate(pin.dx, pin.dy + 26);
    c.rotate(-.32);
    for (final r in [
      const Rect.fromLTWH(-124, -109, 54, 72),
      const Rect.fromLTWH(39, -16, 80, 63),
      const Rect.fromLTWH(-62, 21, 37, 27),
    ]) {
      c.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(10)),
        paint..color = dark ? const Color(0xff204c46) : const Color(0xffcceddb),
      );
    }
    void stroke(Path path, double width, Color color) {
      c.drawPath(
        path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color,
      );
    }

    for (double x = -320; x < 300; x += 64) {
      stroke(
        Path()
          ..moveTo(x, -240)
          ..lineTo(x, 240),
        x == 0 ? 12 : 6,
        roads,
      );
    }
    for (double y = -216; y < 235; y += 54) {
      stroke(
        Path()
          ..moveTo(-360, y)
          ..lineTo(300, y),
        y == 0 ? 12 : 5,
        roads,
      );
    }
    stroke(
      Path()
        ..moveTo(-275, 42)
        ..lineTo(-110, -96)
        ..quadraticBezierTo(-90, -108, -60, -108)
        ..lineTo(200, -108),
      10,
      roads,
    );
    final river = Path()
      ..moveTo(-72, 178)
      ..cubicTo(-51, 54, 98, 117, 104, 1)
      ..quadraticBezierTo(108, -90, 195, -148);
    stroke(river, 32, dark ? const Color(0xff204875) : const Color(0xffb5dbff));
    stroke(
      Path()
        ..moveTo(-180, -120)
        ..lineTo(-104, -60)
        ..quadraticBezierTo(-98, -54, -84, -54)
        ..lineTo(180, -54),
      4,
      const Color(0xfffbbc5b),
    );
    final route = Path()
      ..moveTo(-300, 54)
      ..lineTo(-81, 54)
      ..quadraticBezierTo(-64, 54, -64, 37)
      ..lineTo(-64, 16)
      ..quadraticBezierTo(-64, 0, -48, 0)
      ..lineTo(47, 0)
      ..quadraticBezierTo(64, 0, 64, -17)
      ..lineTo(64, -198);
    const blue = Color(0xff3779ff);
    stroke(route, 9, roads);
    stroke(route, 5, blue);
    for (final point in [
      const Offset(-128, 54),
      const Offset(-64, 27),
      const Offset(64, -54),
    ]) {
      c.drawCircle(
        point,
        6,
        paint
          ..style = PaintingStyle.fill
          ..color = blue,
      );
      c.drawCircle(point, 3, paint..color = Colors.white);
    }
    c.restore();
    final fade = LinearGradient(
      colors: [base, base, base.withValues(alpha: 0)],
      stops: const [0, .28, .69],
    ).createShader(area);
    c.drawRect(area, paint..shader = fade);
    paint.shader = null;
    c.translate(pin.dx, pin.dy);
    c.drawOval(
      const Rect.fromLTWH(-15, 23, 30, 9),
      paint..color = const Color(0x402258cc),
    );
    final marker = Path()
      ..moveTo(0, 27)
      ..cubicTo(-9, 17, -24, 10, -24, -7)
      ..arcToPoint(const Offset(24, -7), radius: const Radius.circular(24))
      ..cubicTo(24, 10, 9, 17, 0, 27)
      ..close();
    c.drawShadow(marker, const Color(0x99003cab), 7, true);
    stroke(marker, 6, Colors.white);
    c.drawPath(
      marker,
      paint
        ..style = PaintingStyle.fill
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff508cff), Color(0xff154bdb)],
        ).createShader(marker.getBounds()),
    );
  }

  @override
  bool shouldRepaint(_MapPainter oldDelegate) => dark != oldDelegate.dark;
}
