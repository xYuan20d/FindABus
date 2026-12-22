import 'dart:math' as math;
import 'package:chelaile/chelaile.dart';
import 'package:flutter/material.dart';
import 'vehicle_icon.dart';

/// The street artwork is illustrative. The overlay follows the real stop
/// sequence, with vehicles grouped by the order reported by the bus service.
class RouteMap extends StatelessWidget {
  const RouteMap({
    super.key,
    required this.detail,
    required this.order,
    required this.onSelect,
    required this.topInset,
    required this.expanded,
    this.showRoute = true,
    this.ridingBusId,
  });

  final LineDetail detail;
  final int? order;
  final ValueChanged<int> onSelect;
  final double topInset;
  final bool expanded, showRoute;
  final String? ridingBusId;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, box) {
        if (!showRoute) return const RouteBackdrop();
        final size = box.biggest;
        final bounds = Rect.fromLTRB(
          size.width * .115,
          topInset + 40,
          size.width * .885,
          math.max(topInset + 68, size.height - 106),
        );
        final points = projectStops(detail.stops, bounds);
        final groups = <int, List<Vehicle>>{};
        for (final v in detail.vehicles) {
          (groups[v.order] ??= []).add(v);
        }
        return InteractiveViewer(
          key: ValueKey((detail.line.key, expanded)),
          minScale: 1,
          maxScale: 4,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: (event) {
              var radius = 19.0;
              int? nearest;
              for (var i = 0; i < points.length; i++) {
                final distance = (event.localPosition - points[i]).distance;
                if (distance < radius) {
                  nearest = detail.stops[i].order;
                  radius = distance;
                }
              }
              if (nearest != null) onSelect(nearest);
            },
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                // Keep the street layer at a stable size as the sheet moves.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: MediaQuery.sizeOf(context).height,
                  child: RepaintBoundary(child: const RouteBackdrop()),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _RoutePainter(
                      detail.stops,
                      points,
                      order,
                      dark,
                      topInset,
                    ),
                  ),
                ),
                for (final (i, stop) in detail.stops.indexed)
                  if (groups[stop.order] case final List<Vehicle> buses)
                    Positioned(
                      left: points[i].dx - 16,
                      top: points[i].dy - 17,
                      child: IgnorePointer(
                        child: _BusMarker(
                          buses.length,
                          sharedDeck(buses.map((b) => b.features.deck)),
                          riding:
                              ridingBusId != null &&
                              buses.any((b) => b.id == ridingBusId),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BusMarker extends StatelessWidget {
  const _BusMarker(this.count, this.deck, {this.riding = false});
  final VehicleDeck deck;
  final int count;
  final bool riding;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '${riding ? "当前乘坐，" : ""}$count 辆${deck.label}公交车',
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: riding
            ? ridingBusColor
            : deck == VehicleDeck.doubleDeck
            ? doubleDeckColor
            : const Color(0xff135bea),
        border: Border.all(
          color: riding ? const Color(0xffffd267) : Colors.white,
          width: 2.5,
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: riding
                ? ridingBusColor.withValues(alpha: .45)
                : const Color(0x5511348f),
            blurRadius: riding ? 12 : 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (deck != VehicleDeck.unknown)
            VehicleIcon(deck, size: 19, compact: true, riding: riding)
          else
            const Icon(
              Icons.directions_bus_rounded,
              color: Colors.white,
              size: 19,
            ),
          if (count > 1)
            Text(
              '×$count',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Normalise both axes for a schematic map. Never mix coordinate systems.
/// A missing or unusable position falls back to an ordered diagram.
List<Offset> projectStops(List<Stop> stops, Rect box) {
  final positions = stops.map((s) => s.position).whereType<GeoPoint>().toList();
  if (positions.length == stops.length &&
      positions.isNotEmpty &&
      positions.every((p) => p.system == positions.first.system)) {
    final xs = positions.map((p) => p.longitude);
    final ys = positions.map((p) => p.latitude);
    final left = xs.reduce(math.min), right = xs.reduce(math.max);
    final south = ys.reduce(math.min), north = ys.reduce(math.max);
    final dx = right - left, dy = north - south;
    if (dx > 0 || dy > 0) {
      // Limit stretching of nearly horizontal and nearly vertical lines.
      final sx = math.max(dx, dy * .32), sy = math.max(dy, dx * .18);
      return [
        for (final p in positions)
          box.center +
              Offset(
                (p.longitude - (left + right) / 2) / sx * box.width,
                ((north + south) / 2 - p.latitude) / sy * box.height,
              ),
      ];
    }
  }
  return List.generate(stops.length, (i) {
    final t = stops.length <= 1 ? .5 : i / (stops.length - 1);
    return Offset(
      box.left + t * box.width,
      box.top + box.height * (.50 + .33 * math.cos(t * math.pi * 1.34)),
    );
  });
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter(
    this.stops,
    this.points,
    this.selected,
    this.dark,
    this.top,
  );
  final List<Stop> stops;
  final List<Offset> points;
  final int? selected;
  final bool dark;
  final double top;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final brush = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final route = Path()..addPolygon(points, false);
    final ink = dark ? const Color(0xff66a3ff) : const Color(0xff2364ef);
    final edge = dark ? const Color(0xff162e5e) : Colors.white;
    canvas.drawPath(
      route,
      brush
        ..style = PaintingStyle.stroke
        ..strokeWidth = 11
        ..color = edge,
    );
    canvas.drawPath(
      route,
      brush
        ..strokeWidth = 6
        ..color = ink,
    );
    brush.style = PaintingStyle.fill;
    for (var i = 1; i < points.length; i++) {
      final v = points[i] - points[i - 1];
      if (v.distance < 31) continue;
      final p = points[i - 1] + v * .5;
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(v.direction);
      canvas.drawPath(
        Path()
          ..moveTo(-2, -2)
          ..lineTo(1, 0)
          ..lineTo(-2, 2),
        brush
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white,
      );
      canvas.restore();
    }
    brush.style = PaintingStyle.fill;
    for (final p in points) {
      canvas.drawCircle(p, 5, brush..color = ink);
      canvas.drawCircle(p, 2.8, brush..color = edge);
    }
    // Reserve the bottom corners for the diagram label and map toggle.
    final labelRects = <Rect>[
      Rect.fromLTWH(0, size.height - 72, 100, 72),
      Rect.fromLTWH(size.width - 78, size.height - 92, 78, 92),
    ];
    // A long segment may cross the text even when both stops lie outside.
    bool clearOfRoute(Rect r) {
      final area = r.inflate(6);
      for (var i = 1; i < points.length; i++) {
        if (area.overlaps(
          Rect.fromPoints(points[i - 1], points[i]).inflate(1),
        )) {
          return false;
        }
      }
      return true;
    }

    void label(int index, String symbol, Color accent) {
      final point = points[index];
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        text: TextSpan(
          text: stops[index].name,
          style: TextStyle(
            fontFamily: 'Roboto',
            color: dark ? Colors.white : const Color(0xff19253e),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      )..layout(maxWidth: math.min(144, size.width * .38));
      final width = painter.width + 36;
      final x = (point.dx - width / 2).clamp(8.0, size.width - width - 8);
      final preferAbove = point.dy < (top + size.height - 46) / 2;
      final candidates =
          <Rect>[
            for (final above in [preferAbove, !preferAbove])
              Rect.fromLTWH(x, point.dy + (above ? -48 : 20), width, 28),
            Rect.fromLTWH(point.dx - width - 20, point.dy - 14, width, 28),
            Rect.fromLTWH(point.dx + 20, point.dy - 14, width, 28),
            for (final offset in [38.0, 56.0]) ...[
              Rect.fromLTWH(
                point.dx - width - offset,
                point.dy - 14,
                width,
                28,
              ),
              Rect.fromLTWH(point.dx + offset, point.dy - 14, width, 28),
            ],
            for (final above in [preferAbove, !preferAbove])
              Rect.fromLTWH(x, point.dy + (above ? -65 : 37), width, 28),
          ].where(
            (r) =>
                r.left >= 6 &&
                r.right <= size.width - 6 &&
                r.top >= top - 5 &&
                r.bottom <= size.height - 38 &&
                !labelRects.any((other) => r.inflate(3).overlaps(other)),
          );
      final rect =
          candidates.where(clearOfRoute).firstOrNull ??
          candidates
              .where((r) => !points.any(r.inflate(6).contains))
              .firstOrNull ??
          candidates.firstOrNull;
      if (rect == null) {
        painter.dispose();
        return;
      }
      labelRects.add(rect);
      final bg = dark ? const Color(0xff1a2840) : Colors.white;
      final path = Path()
        ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(10)));
      canvas.drawShadow(path, const Color(0x55213961), 4, false);
      canvas.drawPath(path, brush..color = bg);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left + 4, rect.top + 4, 20, 20),
          const Radius.circular(7),
        ),
        brush..color = accent,
      );
      final icon = TextPainter(
        text: TextSpan(
          text: symbol,
          style: const TextStyle(
            fontFamily: 'Roboto',
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      icon.paint(
        canvas,
        Offset(
          rect.left + 14 - icon.width / 2,
          rect.center.dy - icon.height / 2,
        ),
      );
      painter.paint(
        canvas,
        Offset(rect.left + 28, rect.center.dy - painter.height / 2),
      );
      painter.dispose();
      icon.dispose();
    }

    const start = Color(0xff008969), end = Color(0xffe14a4c);
    for (final i in [0, points.length - 1]) {
      canvas.drawCircle(points[i], 9, brush..color = edge);
      canvas.drawCircle(points[i], 6.5, brush..color = i == 0 ? start : end);
    }
    final picked = stops.indexWhere(
      (s) => selected != null && s.order == selected,
    );
    if (picked >= 0) {
      canvas.drawCircle(
        points[picked],
        15,
        brush..color = ink.withValues(alpha: .22),
      );
      canvas.drawCircle(points[picked], 8, brush..color = edge);
      canvas.drawCircle(points[picked], 5.5, brush..color = ink);
      label(picked, '上', const Color(0xff2058dc));
    }
    if (picked != 0) label(0, '起', start);
    if (picked != points.length - 1) label(points.length - 1, '终', end);
  }

  @override
  bool shouldRepaint(_RoutePainter old) =>
      old.stops != stops ||
      old.selected != selected ||
      old.top != top ||
      old.dark != dark;
}

class RouteBackdrop extends StatelessWidget {
  const RouteBackdrop({super.key});
  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Streets(Theme.of(context).brightness == Brightness.dark),
  );
}

class _Streets extends CustomPainter {
  const _Streets(this.dark);
  final bool dark;
  @override
  void paint(Canvas c, Size size) {
    final paint = Paint();
    final road = dark ? const Color(0xff39495f) : Colors.white;
    final park = dark ? const Color(0xff214b48) : const Color(0xffc6e8ce);
    final water = dark ? const Color(0xff23456c) : const Color(0xffabd9fc);
    final base = dark ? const Color(0xff202c3f) : const Color(0xffedf1f5);
    final building = dark ? const Color(0xff29374b) : const Color(0xffe2e8ef);
    c.drawRect(Offset.zero & size, paint..color = base);
    c.save();
    c.translate(size.width * .52, 145);
    c.rotate(-.30);
    final length = size.longestSide + 330;
    final rand = math.Random(663);
    for (double x = -540; x < 540; x += 84) {
      for (double y = -320; y < length; y += 62) {
        final green = rand.nextInt(9) == 0;
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x + 3, y + 3, 78, 56),
            const Radius.circular(6),
          ),
          paint..color = green ? park : building,
        );
        if (green) continue;
        final split = rand.nextDouble() * 30 + 20;
        c.drawRect(Rect.fromLTWH(x + split, y + 3, 4, 56), paint..color = base);
        c.drawRect(Rect.fromLTWH(x + 2, y + 30, 80, 4), paint);
      }
    }
    void stroke(Path path, double w, Color color) {
      c.drawPath(
        path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );
    }

    for (double x = -540; x < 540; x += 84) {
      stroke(
        Path()
          ..moveTo(x, -380)
          ..lineTo(x, length),
        x == 48 ? 12 : 5,
        road,
      );
    }
    for (double y = -320; y < length; y += 62) {
      stroke(
        Path()
          ..moveTo(-540, y)
          ..lineTo(540, y),
        y == 52 ? 12 : 5,
        road,
      );
    }
    final river = Path()
      ..moveTo(-400, 620)
      ..cubicTo(-180, 424, -270, 280, 16, 190)
      ..cubicTo(200, 132, 102, 46, 202, -34)
      ..quadraticBezierTo(250, -74, 290, -280);
    stroke(river, 49, park);
    stroke(river, 32, water);
    for (final street in [
      Path()
        ..moveTo(-550, -155)
        ..lineTo(-210, -155)
        ..quadraticBezierTo(-155, -155, -131, -84)
        ..lineTo(-53, 225)
        ..quadraticBezierTo(-35, 284, 41, 301)
        ..lineTo(540, 400),
      Path()
        ..moveTo(-550, 330)
        ..lineTo(-186, 105)
        ..quadraticBezierTo(-134, 70, -70, 78)
        ..lineTo(420, 116),
      Path()
        ..moveTo(-170, -340)
        ..lineTo(15, -40)
        ..quadraticBezierTo(48, 5, 138, 6)
        ..lineTo(540, 6),
      Path()
        ..moveTo(-170, 1000)
        ..lineTo(-170, 660)
        ..quadraticBezierTo(-165, 547, -60, 481)
        ..lineTo(540, 220),
    ]) {
      stroke(street, 13, dark ? base : const Color(0xffd7dfe9));
      stroke(street, 11, road);
      stroke(
        street,
        4,
        dark ? const Color(0xff655c4c) : const Color(0xffffe0a7),
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Streets old) => dark != old.dark;
}
