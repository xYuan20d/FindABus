part of 'main.dart';

typedef _Observation = ({
  RideFix fix,
  Vehicle bus,
  DateTime report,
  double gap,
});

double _metersBetween(GeoPoint a, GeoPoint b) {
  if (a.system == b.system) {
    return Geolocator.distanceBetween(
      a.latitude,
      a.longitude,
      b.latitude,
      b.longitude,
    );
  }
  final x = mapPoint(a), y = mapPoint(b);
  return Geolocator.distanceBetween(
    x.latitude,
    x.longitude,
    y.latitude,
    y.longitude,
  );
}

/// Local-only rolling evidence. Pair a GPS fix with the time the vehicle
/// reported its position, not the time the HTTP response arrived.
class RideDetector {
  final _fixes = <RideFix>[];
  final _tracks = <String, List<_Observation>>{};
  String? _line;
  String? _locked;
  bool ambiguous = false;
  bool get hasFix => _fixes.isNotEmpty;
  bool get nearby => _tracks.isNotEmpty;

  void clear() {
    _fixes.clear();
    _tracks.clear();
    _locked = null;
    _line = null;
    ambiguous = false;
  }

  void add(RideFix fix) {
    if (!fix.accuracy.isFinite ||
        fix.accuracy < 0 ||
        fix.accuracy > 45 ||
        (_fixes.isNotEmpty && !fix.time.isAfter(_fixes.last.time))) {
      return;
    }
    _fixes.add(fix);
    if (_fixes.length > 40) _fixes.removeAt(0);
  }

  Vehicle? observe(LineDetail d, DateTime now) {
    if (_line != null && _line != d.line.key) clear();
    _line = d.line.key;
    ambiguous = false;
    _fixes.removeWhere(
      (f) =>
          now.difference(f.time).inSeconds > 45 ||
          f.time.isAfter(now.add(const Duration(seconds: 2))),
    );
    _tracks.removeWhere(
      (_, samples) => now.difference(samples.last.fix.time).inSeconds > 30,
    );
    if (_fixes.isEmpty || now.difference(_fixes.last.time).inSeconds > 15) {
      _tracks.clear();
      _locked = null;
      return null;
    }
    final candidates = <_Observation>[];
    for (final bus in d.vehicles) {
      final position = bus.position;
      final lag = bus.syncSeconds ?? 0;
      if (bus.id.isEmpty ||
          bus.order <= 0 ||
          position == null ||
          lag > 18 ||
          lag < 0) {
        continue;
      }
      final report = now.subtract(Duration(seconds: lag));
      // A delayed provider can publish a whole batch at once. Look in a
      // bounded window around the report, penalizing time skew as well as
      // spatial error. Do not match an older point from an earlier stop.
      RideFix? fix;
      var gap = double.infinity, bestScore = double.infinity;
      for (final candidate in _fixes.reversed) {
        final skew = candidate.time.difference(report).inMilliseconds;
        if (skew < -5500) break;
        if (skew > 6500) continue;
        final separation = _metersBetween(candidate.point, position);
        if (separation > 50 + candidate.accuracy.clamp(0, 25)) continue;
        final score = separation + skew.abs() * .003;
        if (score < bestScore) {
          bestScore = score;
          fix = candidate;
          gap = separation;
        }
      }
      if (fix == null) continue;
      final samples = _tracks.putIfAbsent(bus.id, () => []);
      if (samples.isNotEmpty) {
        final last = samples.last;
        if (bus.order < last.bus.order ||
            fix.time.difference(last.fix.time).inSeconds > 16) {
          samples.clear();
        } else if (!fix.time.isAfter(last.fix.time) ||
            report.difference(last.report).inMilliseconds < 1800 ||
            (bus.time.isNotEmpty && bus.time == last.bus.time)) {
          continue;
        }
      }
      final observation = (fix: fix, bus: bus, report: report, gap: gap);
      samples.add(observation);
      samples.removeWhere(
        (o) => observation.fix.time.difference(o.fix.time).inSeconds > 65,
      );
      candidates.add(observation);
    }
    // Keep one identity through short signal gaps or traffic lights.
    if (_locked != null) {
      final samples = _tracks[_locked];
      if (samples != null &&
          now.difference(samples.last.fix.time).inSeconds <= 25) {
        return samples.last.bus;
      }
      _locked = null;
    }
    final valid =
        candidates.where((o) => _consistent(_tracks[o.bus.id]!)).toList()..sort(
          (a, b) =>
              _mean(_tracks[a.bus.id]!).compareTo(_mean(_tracks[b.bus.id]!)),
        );
    if (valid.isEmpty) return null;
    final best = valid.first;
    if (valid
        .skip(1)
        .any(
          (other) =>
              _mean(_tracks[other.bus.id]!) - _mean(_tracks[best.bus.id]!) < 25,
        )) {
      ambiguous = true;
      return null;
    }
    _locked = best.bus.id;
    return best.bus;
  }

  double _mean(List<_Observation> track) =>
      track.fold<double>(0, (v, o) => v + o.gap) / track.length;

  bool _consistent(List<_Observation> track) {
    if (track.length < 5 || _mean(track) > 45) return false;
    final first = track.first, last = track.last;
    final elapsed =
        last.fix.time.difference(first.fix.time).inMilliseconds / 1000;
    if (elapsed < 30 || last.report.difference(first.report).inSeconds < 28) {
      return false;
    }
    final rider = _metersBetween(first.fix.point, last.fix.point);
    final vehicle = _metersBetween(first.bus.position!, last.bus.position!);
    if (rider < 120 ||
        vehicle < 120 ||
        rider / elapsed < 2.6 ||
        rider / elapsed > 38 ||
        (rider - vehicle).abs() > 55) {
      return false;
    }
    // Both paths must move together on multiple distinct reports. A single
    // GPS jump, a stationary queue or someone walking past cannot qualify.
    var moving = 0;
    for (var i = 1; i < track.length; i++) {
      final a = track[i - 1], b = track[i];
      final step = _metersBetween(a.fix.point, b.fix.point);
      final busStep = _metersBetween(a.bus.position!, b.bus.position!);
      if (step >
          45 * b.fix.time.difference(a.fix.time).inMilliseconds / 1000 + 20) {
        return false;
      }
      if (step < 12 || busStep < 12) continue;
      // Twice the displacement dot product, using local distances.
      // Allow a constant GPS offset but reject opposite/perpendicular motion.
      double square(double x) => x * x;
      final twiceDot =
          square(_metersBetween(a.fix.point, b.bus.position!)) +
          square(_metersBetween(b.fix.point, a.bus.position!)) -
          square(a.gap) -
          square(b.gap);
      if (twiceDot > step * busStep) moving++;
    }
    return moving >= 3;
  }
}

int rideStopsRemaining(Vehicle bus, int destination) =>
    destination - bus.order + (bus.atStop ? 0 : 1);

bool canAlight(Vehicle bus, Stop stop) =>
    !stop.skipped &&
    stop.order != null &&
    (stop.order! > bus.order || (stop.order == bus.order && !bus.atStop));

/// Never choose the next fastest vehicle for a passenger already on board.
class AlightTracker {
  AlightTracker(
    this.lineKey,
    this.vehicleId,
    this.order,
    this.stopId,
    this.originOrder,
  );
  final String lineKey, vehicleId, stopId;
  final int order, originOrder;
  int misses = 0, progress = 0;
  int? _initialDistance;
  Map<String, Object> update(LineDetail d) {
    if (d.line.key != lineKey ||
        vehicleId.isEmpty ||
        !d.stops.any((s) => s.id == stopId && s.order == order && !s.skipped)) {
      return {'state': 'unavailable', 'text': '线路或下车站已变更，请核对站点'};
    }
    final bus = d.vehicles
        .where(
          (b) =>
              b.id == vehicleId &&
              b.order >= originOrder &&
              (b.syncSeconds ?? 0) <= 60,
        )
        .firstOrNull;
    if (bus == null || d.targetOrder != order) {
      misses++;
      return {
        'state': misses >= 10 ? 'lost' : 'missing',
        'text': '暂未收到所乘车辆的数据，请留意站名',
        'progress': progress,
      };
    }
    misses = 0;
    if (bus.order > order) return {'state': 'passed', 'progress': 100};
    final seconds = bus.seconds, meters = bus.meters;
    final next = bus.order == order;
    if (next && (bus.atStop || meters == 0)) {
      return {'state': 'arrived', 'progress': 100};
    }
    final remaining = rideStopsRemaining(bus, order);
    final near =
        next ||
        (seconds != null && seconds <= 90) ||
        (meters != null && meters <= 400);
    if (meters != null && meters > 0) _initialDistance ??= meters;
    final fraction = meters != null && _initialDistance != null
        ? 1 - meters / _initialDistance!
        : 1 - remaining / (order - originOrder + 1);
    progress = (fraction * 100).round().clamp(progress, 99);
    return {
      'state': near ? 'near' : 'tracking',
      'progress': progress,
      if (seconds != null && seconds > 0) 'seconds': seconds,
      if (meters != null && meters > 0) 'meters': meters,
      'stops': remaining,
    };
  }
}
