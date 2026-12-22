part of 'main.dart';

typedef _Observation = ({
  RideFix fix,
  Vehicle bus,
  DateTime observed,
  double lagSeconds,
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

/// Local-only rolling evidence. Real bus GPS often uploads in 8–15 s bursts
/// with an unannounced pipeline delay while server timestamps keep ticking.
/// Deduplicate frozen coordinates and match each genuinely new bus position
/// against the passenger's rolling GPS trajectory with lag-consistency checks.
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
        fix.accuracy > 65 ||
        (_fixes.isNotEmpty && !fix.time.isAfter(_fixes.last.time))) {
      return;
    }
    _fixes.add(fix);
    if (_fixes.length > 60) _fixes.removeAt(0);
  }

  Vehicle? observe(LineDetail d, DateTime now) {
    if (_line != null && _line != d.line.key) clear();
    _line = d.line.key;
    ambiguous = false;
    _fixes.removeWhere(
      (f) =>
          now.difference(f.time).inSeconds > 90 ||
          f.time.isAfter(now.add(const Duration(seconds: 2))),
    );
    _tracks.removeWhere(
      (_, samples) => now.difference(samples.last.observed).inSeconds > 40,
    );
    if (_fixes.isEmpty || now.difference(_fixes.last.time).inSeconds > 20) {
      _tracks.clear();
      _locked = null;
      return null;
    }
    final latestPhone = _fixes.last;
    final candidates = <_Observation>[];
    for (final bus in d.vehicles) {
      final position = bus.position;
      final lag = bus.syncSeconds ?? 0;
      if (bus.id.isEmpty ||
          bus.order <= 0 ||
          position == null ||
          lag > 35 ||
          lag < 0) {
        continue;
      }
      final samples = _tracks[bus.id];
      if (samples != null && samples.isNotEmpty) {
        final last = samples.last;
        if (bus.order < last.bus.order ||
            now.difference(last.observed).inSeconds > 35) {
          samples.clear();
        } else {
          if (bus.time.isNotEmpty && bus.time == last.bus.time) continue;
          if (now.difference(last.observed).inMilliseconds < 1500) continue;
          // Providers keep ticking timeStr/syncTime while the bus GPS coordinate
          // stays frozen between hardware uploads. Keep the track alive without
          // recording a fake stationary sample.
          if (_metersBetween(last.bus.position!, position) < 2) {
            if (_locked == bus.id) {
              candidates.add((
                fix: last.fix,
                bus: bus,
                observed: last.observed,
                lagSeconds: last.lagSeconds,
                gap: last.gap,
              ));
            }
            continue;
          }
        }
      }
      // Allow realistic OBD/server pipeline lag beyond syncTime, bounded tight
      // enough to reject a trailing bus 25–40 s behind on the same route.
      final maxLagMs = math.max(22000, (lag + 18) * 1000);
      final expectedLag = samples != null && samples.isNotEmpty
          ? _medianLag(samples)
          : lag.toDouble();
      final minTime = samples != null && samples.isNotEmpty
          ? samples.last.fix.time
          : null;
      RideFix? fix;
      var gap = double.infinity, bestScore = double.infinity;
      var bestLag = 0.0;
      for (final candidate in _fixes.reversed) {
        final impliedMs = now.difference(candidate.time).inMilliseconds;
        if (impliedMs > maxLagMs) break;
        if (impliedMs < -3000) continue;
        if (minTime != null && !candidate.time.isAfter(minTime)) break;
        final separation = _metersBetween(candidate.point, position);
        if (separation > 65 + candidate.accuracy.clamp(0, 30)) continue;
        final lagSec = math.max(0.0, impliedMs / 1000);
        final score = separation + (lagSec - expectedLag).abs() * 1.2;
        if (score < bestScore) {
          bestScore = score;
          fix = candidate;
          gap = separation;
          bestLag = lagSec;
        }
      }
      if (fix == null) continue;
      final track = _tracks.putIfAbsent(bus.id, () => []);
      final observation = (
        fix: fix,
        bus: bus,
        observed: now,
        lagSeconds: bestLag,
        gap: gap,
      );
      track.add(observation);
      track.removeWhere(
        (o) => observation.fix.time.difference(o.fix.time).inSeconds > 80,
      );
      candidates.add(observation);
    }
    // Keep one identity through short signal gaps, red lights, or frozen feeds.
    if (_locked != null) {
      final samples = _tracks[_locked];
      if (samples != null &&
          samples.isNotEmpty &&
          now.difference(samples.last.observed).inSeconds <= 35) {
        final live = d.vehicles
            .where((v) => v.id == _locked && (v.syncSeconds ?? 0) <= 60)
            .firstOrNull;
        return live ?? samples.last.bus;
      }
      _locked = null;
    }
    final valid =
        candidates
            .where((o) => _consistent(_tracks[o.bus.id]!, latestPhone))
            .toList()
          ..sort(
            (a, b) => _rank(_tracks[a.bus.id]!).compareTo(
              _rank(_tracks[b.bus.id]!),
            ),
          );
    if (valid.isEmpty) return null;
    final best = valid.first;
    if (valid
        .skip(1)
        .any(
          (other) =>
              _rank(_tracks[other.bus.id]!) - _rank(_tracks[best.bus.id]!) < 25,
        )) {
      ambiguous = true;
      return null;
    }
    _locked = best.bus.id;
    return best.bus;
  }

  double _meanGap(List<_Observation> track) =>
      track.fold<double>(0, (v, o) => v + o.gap) / track.length;

  double _meanLag(List<_Observation> track) =>
      track.fold<double>(0, (v, o) => v + o.lagSeconds) / track.length;

  double _medianLag(List<_Observation> track) {
    final values = track.map((o) => o.lagSeconds).toList()..sort();
    return values[values.length ~/ 2];
  }

  double _rank(List<_Observation> track) =>
      _meanGap(track) + _meanLag(track) * 2.0;

  bool _consistent(List<_Observation> track, RideFix latestPhone) {
    if (track.length < 4 || _meanGap(track) > 55 || _meanLag(track) > 22) {
      return false;
    }
    final first = track.first, last = track.last;
    final elapsed =
        last.fix.time.difference(first.fix.time).inMilliseconds / 1000;
    if (elapsed < 30 || last.observed.difference(first.observed).inSeconds < 24) {
      return false;
    }
    // Reject trailing vehicles or mismatched speeds whose implied lag drifts.
    var minLag = double.infinity, maxLag = -double.infinity;
    for (final o in track) {
      if (o.lagSeconds < minLag) minLag = o.lagSeconds;
      if (o.lagSeconds > maxLag) maxLag = o.lagSeconds;
    }
    if (maxLag - minLag > 16) return false;
    // Sanity bound: the latest bus report cannot be far behind the current phone.
    if (_metersBetween(latestPhone.point, last.bus.position!) > 380) {
      return false;
    }
    final rider = _metersBetween(first.fix.point, last.fix.point);
    final vehicle = _metersBetween(first.bus.position!, last.bus.position!);
    final tolerance = math.max(65.0, vehicle * 0.28);
    if (rider < 120 ||
        vehicle < 120 ||
        rider / elapsed < 2.5 ||
        rider / elapsed > 38 ||
        (rider - vehicle).abs() > tolerance) {
      return false;
    }
    // Both paths must move together on multiple distinct reports. A single
    // GPS jump, a stationary queue or someone walking past cannot qualify.
    var moving = 0;
    for (var i = 1; i < track.length; i++) {
      final a = track[i - 1], b = track[i];
      final dt = b.fix.time.difference(a.fix.time).inMilliseconds / 1000;
      if (dt <= 0) return false;
      final step = _metersBetween(a.fix.point, b.fix.point);
      final busStep = _metersBetween(a.bus.position!, b.bus.position!);
      if (step > 45 * dt + 25) return false;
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
