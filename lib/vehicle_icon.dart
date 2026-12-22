import 'package:chelaile/chelaile.dart';
import 'package:flutter/material.dart';

const doubleDeckColor = Color(0xff6943bb);
const ridingBusColor = Color(0xff008969);

/// Only homogeneous clusters get a deck-specific silhouette.
VehicleDeck sharedDeck(Iterable<VehicleDeck> decks) {
  final kinds = decks.toSet();
  return kinds.length == 1 ? kinds.single : VehicleDeck.unknown;
}

/// Draw around (0,0) so the rail, vehicle, and direction notch share an axis.
void paintVehicleBody(
  Canvas c,
  VehicleDeck deck,
  Color blue,
  Color border, {
  bool riding = false,
}) {
  final two = deck == VehicleDeck.doubleDeck;
  final top = two ? -14.0 : -12.0;
  final shape = RRect.fromRectAndRadius(
    Rect.fromLTRB(-10.5, top, 10.5, -top),
    const Radius.circular(6.5),
  );
  final paint = Paint();
  if (riding) {
    c.drawRRect(
      shape.inflate(4.2),
      paint..color = ridingBusColor.withValues(alpha: .32),
    );
  }
  c.drawRRect(shape.inflate(1.75), paint..color = border);
  c.drawRRect(
    shape,
    paint..color = riding
        ? ridingBusColor
        : two
        ? doubleDeckColor
        : blue,
  );
  void window(
    double y,
    double height, {
    Color color = Colors.white,
    double width = 13,
  }) {
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(-width / 2, y, width, height),
        const Radius.circular(1.65),
      ),
      paint..color = color,
    );
  }

  if (two) {
    window(-10, 5);
    window(-3, 5);
  } else if (deck == VehicleDeck.single) {
    window(-9.5, 2, width: 8, color: const Color(0xffffd267));
    window(-6, 6);
  } else {
    window(-8, 7);
  }
  for (final x in [-5.0, 5.0]) {
    c.drawCircle(Offset(x, two ? 5 : 2.75), 1.3, paint);
  }
  final y = two ? 8.5 : 6.0;
  c.drawPath(
    Path()
      ..moveTo(-3, y)
      ..lineTo(0, y + 2.25)
      ..lineTo(3, y),
    paint
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.65,
  );
  if (riding) {
    const badge = Offset(-9.5, -10.5);
    c.drawCircle(
      badge,
      4.8,
      Paint()
        ..style = PaintingStyle.fill
        ..color = Colors.white,
    );
    c.drawCircle(
      badge,
      3.5,
      Paint()
        ..style = PaintingStyle.fill
        ..color = const Color(0xffffb300),
    );
  }
}

class VehicleIcon extends StatelessWidget {
  const VehicleIcon(
    this.deck, {
    super.key,
    this.size = 32,
    this.compact = false,
    this.riding = false,
  });
  final VehicleDeck deck;
  final double size;
  final bool compact;
  final bool riding;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _VehiclePainter(deck, compact, riding)),
  );
}

class _VehiclePainter extends CustomPainter {
  const _VehiclePainter(this.deck, this.compact, this.riding);
  final bool compact;
  final bool riding;
  final VehicleDeck deck;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / (compact ? 23 : 32));
    paintVehicleBody(
      canvas,
      deck,
      compact ? const Color(0xff135bea) : const Color(0xff2058dc),
      compact ? Colors.transparent : Colors.white,
      riding: riding,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VehiclePainter old) =>
      deck != old.deck || compact != old.compact || riding != old.riding;
}
