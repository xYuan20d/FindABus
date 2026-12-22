part of 'main.dart';

// Station discs and vehicle centres share the same axis, in logical pixels.
const double _laneCenter = 44;

String _vehicleKey(Vehicle bus, int index) =>
    bus.id.isEmpty ? 'anonymous:$index' : 'id:${bus.id}';

/// Fractional itinerary indices, including the space occupied by skipped rows.
/// Use leg distances first. GPS is only a fallback when those are missing.
Map<String, double> vehicleLanePositions(LineDetail d) {
  final stops = d.itinerary;
  final segments = <int, (int, int)>{};
  int? previous;
  for (final (i, stop) in stops.indexed) {
    if (stop.skipped || stop.order == null) continue;
    segments[stop.order!] = (previous ?? i, i);
    previous = i;
  }
  final result = <String, double>{};
  for (final (i, bus) in d.vehicles.indexed) {
    final segment = segments[bus.order];
    if (segment == null || (bus.syncSeconds ?? 0) > 180) continue;
    final (a, b) = segment;
    double? fraction = bus.segmentProgress(
      segmentMeters: stops[b].segmentMeters,
    );
    if (fraction == null &&
        a != b &&
        bus.position != null &&
        stops[a].position != null &&
        stops[b].position != null) {
      final point = mapPoint(bus.position!);
      double distance(Stop s) {
        final p = mapPoint(s.position!);
        return Geolocator.distanceBetween(
          p.latitude,
          p.longitude,
          point.latitude,
          point.longitude,
        );
      }

      final from = distance(stops[a]), to = distance(stops[b]);
      if (from + to > 0) fraction = from / (from + to);
    }
    result[_vehicleKey(bus, i)] = a + (b - a) * (fraction ?? 1.0);
  }
  return result;
}

/// Merge only markers whose painted bounds would collide, even if their
/// next stops differ. Cars on a long leg may occupy distinct positions.
List<({double center, int count})> groupLaneMarkers(Iterable<double> centers) {
  final sorted = centers.toList()..sort();
  final groups = <({double center, int count})>[];
  for (final y in sorted) {
    if (groups.isEmpty || y - groups.last.center >= 34) {
      groups.add((center: y, count: 1));
    } else {
      final last = groups.removeLast();
      groups.add((
        center: (last.center * last.count + y) / (last.count + 1),
        count: last.count + 1,
      ));
    }
  }
  return groups;
}

/// Paint inside Scrollable's platform overscroll effect. The scroll offset
/// stays clamped during stretch, so listening to it alone cannot move an
/// overlay outside the viewport with the station rows.
class _StationList extends CustomScrollView {
  _StationList({
    required this.detail,
    required this.panel,
    required super.slivers,
    this.ridingBusId,
    this.onLongPressVehicles,
  }) : super(
         controller: panel.scroll,
         dragStartBehavior: DragStartBehavior.down,
         physics: const ClampingScrollPhysics(
           parent: AlwaysScrollableScrollPhysics(),
         ),
       );

  final LineDetail detail;
  final PanelMotion panel;
  final String? ridingBusId;
  final ValueChanged<List<Vehicle>>? onLongPressVehicles;

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) => _BusLane(
    detail: detail,
    panel: panel,
    ridingBusId: ridingBusId,
    onLongPressVehicles: onLongPressVehicles,
    child: super.buildViewport(context, offset, axisDirection, slivers),
  );
}

typedef _LaneGroup = ({
  double center,
  int count,
  List<Vehicle> vehicles,
  VehicleDeck deck,
  bool riding,
});

List<_LaneGroup> _computeLaneGroups({
  required PanelMotion panel,
  required RenderBox viewport,
  required Size size,
  required Map<String, double> start,
  required Map<String, double> end,
  required Map<String, Vehicle> vehicles,
  required double progress,
  required bool reduced,
  required String? ridingBusId,
}) {
  final items = <({double y, Vehicle bus})>[];
  for (final e in end.entries) {
    final bus = vehicles[e.key];
    if (bus == null) continue;
    final from = start[e.key] ?? e.value;
    final index = reduced ? e.value : from + (e.value - from) * progress;
    final a = index.floor(), b = index.ceil();
    final top = panel.rowCenter(a, viewport);
    final bottom = a == b ? top : panel.rowCenter(b, viewport);
    if (top == null || bottom == null) continue;
    final y = top + (bottom - top) * (index - a);
    if (y.isFinite && y >= -36 && y <= size.height + 36) {
      items.add((y: y, bus: bus));
    }
  }
  items.sort((a, b) => a.y.compareTo(b.y));
  final groups = <_LaneGroup>[];
  var first = 0;
  for (final g in groupLaneMarkers(items.map((m) => m.y))) {
    final slice = items.skip(first).take(g.count).map((m) => m.bus).toList();
    first += g.count;
    final riding =
        ridingBusId != null &&
        ridingBusId.isNotEmpty &&
        slice.any((b) => b.id == ridingBusId);
    final deck = riding
        ? slice.firstWhere((b) => b.id == ridingBusId).features.deck
        : sharedDeck(slice.map((b) => b.features.deck));
    groups.add((
      center: g.center,
      count: g.count,
      vehicles: slice,
      deck: deck,
      riding: riding,
    ));
  }
  return groups;
}

class _BusLane extends StatefulWidget {
  const _BusLane({
    required this.detail,
    required this.panel,
    required this.child,
    this.ridingBusId,
    this.onLongPressVehicles,
  });
  final LineDetail detail;
  final PanelMotion panel;
  final Widget child;
  final String? ridingBusId;
  final ValueChanged<List<Vehicle>>? onLongPressVehicles;

  @override
  State<_BusLane> createState() => _BusLaneState();
}

class _BusLaneState extends State<_BusLane>
    with SingleTickerProviderStateMixin {
  final layer = GlobalKey();
  late final clock = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 2600),
  );
  late Map<String, double> end;
  Map<String, double> start = const {};
  @override
  void initState() {
    super.initState();
    end = vehicleLanePositions(widget.detail);
  }

  @override
  void didUpdateWidget(_BusLane old) {
    super.didUpdateWidget(old);
    if (identical(old.detail, widget.detail)) return;
    final next = vehicleLanePositions(widget.detail);
    final sameLine =
        old.detail.line.key == widget.detail.line.key &&
        old.detail.itinerary.length == widget.detail.itinerary.length;
    if (sameLine &&
        next.length == end.length &&
        next.entries.every((e) => end[e.key] == e.value)) {
      return;
    }
    final origins = <String, double>{};
    if (sameLine && !widget.panel.reduced) {
      for (final e in next.entries) {
        final last = end[e.key];
        if (last == null || !e.key.startsWith('id:')) continue;
        final from = start[e.key] ?? last;
        final current = from + (last - from) * clock.value;
        // Never fly a recycled bus ID backwards through the whole line.
        if (e.value != current && (e.value - current).abs() <= 2.5) {
          origins[e.key] = current;
        }
      }
    }
    start = origins;
    end = next;
    if (origins.isEmpty) {
      clock.value = 1;
    } else {
      clock.forward(from: 0);
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  void _handleLongPress(
    LongPressStartDetails details,
    Map<String, Vehicle> vehicles,
    bool reduced,
  ) {
    final callback = widget.onLongPressVehicles;
    if (callback == null) return;
    final viewport = layer.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || viewport.size.isEmpty) return;
    final pos = details.localPosition;
    if ((pos.dx - _laneCenter).abs() > 34) return;
    final groups = _computeLaneGroups(
      panel: widget.panel,
      viewport: viewport,
      size: viewport.size,
      start: start,
      end: end,
      vehicles: vehicles,
      progress: clock.value,
      reduced: reduced,
      ridingBusId: widget.ridingBusId,
    );
    _LaneGroup? nearest;
    var bestDy = 28.0;
    for (final g in groups) {
      final dy = (pos.dy - g.center).abs();
      if (dy <= bestDy) {
        bestDy = dy;
        nearest = g;
      }
    }
    if (nearest == null) return;
    final selectable = nearest.vehicles.where((v) => v.id.isNotEmpty).toList();
    if (selectable.isEmpty) return;
    HapticFeedback.mediumImpact();
    callback(selectable);
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = {
      for (final (i, bus) in widget.detail.vehicles.indexed)
        _vehicleKey(bus, i): bus,
    };
    final reduced = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPressStart: widget.onLongPressVehicles == null
          ? null
          : (d) => _handleLongPress(d, vehicles, reduced),
      child: CustomPaint(
        key: layer,
        foregroundPainter: _LanePainter(
          panel: widget.panel,
          vehicles: vehicles,
          layer: layer,
          clock: clock,
          start: start,
          end: end,
          blue: context.colors.brightness == Brightness.dark
              ? const Color(0xff3474ef)
              : context.colors.primary,
          border: context.colors.surface,
          reduced: reduced,
          ridingBusId: widget.ridingBusId,
        ),
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

class _LanePainter extends CustomPainter {
  _LanePainter({
    required this.panel,
    required this.layer,
    required this.vehicles,
    required this.clock,
    required this.start,
    required this.end,
    required this.blue,
    required this.border,
    required this.reduced,
    required this.ridingBusId,
  }) : super(repaint: Listenable.merge([panel.scroll, clock]));
  final PanelMotion panel;
  final GlobalKey layer;
  final Map<String, Vehicle> vehicles;
  final Animation<double> clock;
  final Map<String, double> start, end;
  final Color blue, border;
  final bool reduced;
  final String? ridingBusId;

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = layer.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || size.isEmpty) return;
    final groups = _computeLaneGroups(
      panel: panel,
      viewport: viewport,
      size: size,
      start: start,
      end: end,
      vehicles: vehicles,
      progress: clock.value,
      reduced: reduced,
      ridingBusId: ridingBusId,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final group in groups) {
      if (!group.riding) {
        _draw(
          canvas,
          Offset(_laneCenter, group.center),
          group.count,
          group.deck,
          false,
        );
      }
    }
    for (final group in groups) {
      if (group.riding) {
        _draw(
          canvas,
          Offset(_laneCenter, group.center),
          group.count,
          group.deck,
          true,
        );
      }
    }
    canvas.restore();
  }

  void _draw(
    Canvas c,
    Offset center,
    int count,
    VehicleDeck deck,
    bool riding,
  ) {
    c.save();
    c.translate(center.dx, center.dy);
    paintVehicleBody(c, deck, blue, border, riding: riding);
    if (count > 1) {
      final paint = Paint();
      const pivot = Offset(10, -9);
      final radius = count < 10 ? 7.0 : 8.8;
      c.drawCircle(
        pivot,
        radius + 1.25,
        paint
          ..style = PaintingStyle.fill
          ..color = border,
      );
      c.drawCircle(pivot, radius, paint..color = const Color(0xff172d57));
      final label = TextPainter(
        text: TextSpan(
          text: '$count',
          style: const TextStyle(
            fontSize: 10,
            height: 1,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(c, pivot - Offset(label.width / 2, label.height / 2));
      label.dispose();
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_LanePainter oldDelegate) => true;
}
