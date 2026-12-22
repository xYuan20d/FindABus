part of '../chelaile.dart';

Json _object(Object? value) =>
    value is Json ? value : throw const BusException('公交数据不完整');
Iterable<Json> _rows(Object? value) =>
    value is List ? value.whereType<Json>() : const [];
String _s(Object? value) => value?.toString().trim() ?? '';
int? _i(Object? value) => int.tryParse(_s(value));
double? _distance(Object? value) {
  final n = double.tryParse(_s(value));
  return n != null && n.isFinite && n >= 0 ? n : null;
}

String _required(Object? value) {
  final s = _s(value);
  if (s.isEmpty) throw const BusException('公交数据缺少必要字段');
  return s;
}

class City {
  final String id, name, province, pinyin;
  final bool hot;
  const City(
    this.id,
    this.name,
    this.province, {
    this.pinyin = '',
    this.hot = false,
  });

  factory City.fromJson(Json j) {
    final province = switch (_s(j['cityProvince'])) {
      '成都' || '四川省' => '四川',
      '延边朝鲜族自治州' => '吉林',
      '宁夏回族自治区' => '宁夏',
      '新疆维吾尔自治区' || '新疆维吾尔族自治区' => '新疆',
      '广西壮族自治区' => '广西',
      '海南省' => '海南',
      '' => '其他',
      final s => s,
    };
    return City(
      _required(j['cityId']),
      _required(j['cityName']),
      province,
      pinyin: _s(j['pinyin']),
      hot: _i(j['hot']) == 1,
    );
  }
  Json toJson() => {
    'cityId': id,
    'cityName': name,
    'cityProvince': province,
    'pinyin': pinyin,
    'hot': hot ? 1 : 0,
  };
  bool matches(String input) {
    final q = input.toLowerCase().trim();
    return name.contains(q) ||
        province.contains(q) ||
        pinyin.toLowerCase().contains(q) ||
        pinyin.replaceAll(RegExp('[^A-Z]'), '').toLowerCase().startsWith(q);
  }
}

class BusLine {
  final String id, number, name, start, end, first, last, price, description;
  final int? direction;
  const BusLine({
    required this.number,
    required this.name,
    required this.start,
    required this.end,
    this.id = '',
    this.direction,
    this.first = '',
    this.last = '',
    this.price = '',
    this.description = '',
  });
  factory BusLine.fromJson(Json j) => BusLine(
    id: _s(j['lineId']),
    number: _required(j['lineNo']),
    name: _required(j['name']),
    start: _s(j['startSn']),
    end: _s(j['endSn']),
    direction: _i(j['direction']),
    first: _s(j['firstTime']),
    last: _s(j['lastTime']),
    price: _s(j['price']),
    description: _s(j['desc']),
  );
  String get key => id.isEmpty ? '$number:$direction:$end' : id;
  String get label =>
      RegExp(r'^[a-zA-Z0-9]+$').hasMatch(name) ? '$name路' : name;
  Json toJson() => {
    'lineId': id,
    'lineNo': number,
    'name': name,
    'startSn': start,
    'endSn': end,
    'direction': direction,
  };
}

bool _isBus(Json j) => _i(j['subwayV2']) != 1 && _i(j['isSubway']) != 1;
List<BusLine> _lines(Object? value) => _rows(value)
    .where(_isBus)
    .where((j) => _s(j['lineNo']).isNotEmpty && _s(j['name']).isNotEmpty)
    .map(BusLine.fromJson)
    .toList();

enum CoordinateSystem { wgs, gcj }

class GeoPoint {
  final double latitude, longitude;
  final CoordinateSystem system;
  GeoPoint(
    this.latitude,
    this.longitude, {
    this.system = CoordinateSystem.wgs,
  }) {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      throw ArgumentError('无效的经纬度');
    }
  }
  static GeoPoint? tryParse(Object? lat, Object? lng, CoordinateSystem system) {
    final y = double.tryParse(_s(lat)), x = double.tryParse(_s(lng));
    if (y == null ||
        x == null ||
        !y.isFinite ||
        !x.isFinite ||
        y.abs() > 90 ||
        x.abs() > 180 ||
        (x == 0 && y == 0) ||
        (x == -1 && y == -1)) {
      return null;
    }
    return GeoPoint(y, x, system: system);
  }

  Map<String, String> get params => {
    'lat': '$latitude',
    'lng': '$longitude',
    'gpstype': system.name,
  };
}

class NearbyStop {
  final Stop stop;
  final int meters;
  const NearbyStop(this.stop, this.meters);
}

/// A metro connection at one bus stop in one direction.
class MetroLine {
  final String id, number, fullName;

  /// 24-bit RGB value, or null when no valid line colour was provided.
  final int? rgb;

  const MetroLine(this.fullName, {this.id = '', this.number = '', this.rgb});

  String get label {
    final text = number.isEmpty ? fullName : number;
    final compact = text.replaceFirst(RegExp(r'^地铁\s*'), '');
    return compact.isEmpty ? text : compact;
  }

  static int? _parseColor(String raw) {
    if (RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(raw)) {
      return int.parse(raw.replaceFirst('#', ''), radix: 16);
    }
    final parts = raw.split(',');
    if (parts.length != 3) return null;
    var rgb = 0;
    for (final part in parts) {
      final value = int.tryParse(part.trim(), radix: 10);
      if (value == null || value < 0 || value > 255) return null;
      rgb = (rgb << 8) | value;
    }
    return rgb;
  }

  static List<MetroLine> _fromRows(Object? value) {
    final lines = <String, MetroLine>{};
    for (final row in _rows(value)) {
      final id = _s(row['lineId']);
      final number = _s(row['lineNo']);
      final name = _s(row['fullName']);
      if (name.isEmpty && number.isEmpty) continue;
      final line = MetroLine(
        name.isEmpty ? number : name,
        id: id,
        number: number,
        rgb: _parseColor(_s(row['color'])),
      );
      final key = id.isEmpty ? 'name:${line.label}' : 'id:$id';
      if (lines[key]?.rgb == null) lines[key] = line;
    }
    return lines.values.toList(growable: false);
  }
}

class Stop {
  final String id, name;
  final int? order;
  final String platformId;
  final String? skipReason;

  /// Road distance in metres from the preceding stop on this direction.
  final double? segmentMeters;
  bool get skipped => skipReason != null;

  /// Geographic position when the provider includes a valid pair.
  final GeoPoint? position;
  final List<String> _names;
  final List<MetroLine> _metroLines;
  List<String> get metros => _metroLines.isEmpty
      ? _names
      : _metroLines.map((line) => line.fullName).toList(growable: false);
  List<MetroLine> get metroLines => _metroLines.isNotEmpty || _names.isEmpty
      ? _metroLines
      : _names.map(MetroLine.new).toList(growable: false);
  const Stop(
    this.id,
    this.name, {
    this.order,
    List<String> metros = const [],
    List<MetroLine> metroLines = const [],
    this.platformId = '',
    this.skipReason,
    this.segmentMeters,
    this.position,
  }) : _names = metros,
       _metroLines = metroLines;
  static GeoPoint? _position(Json j) {
    final type = _s(j['gpsType'] ?? j['gpstype']).toLowerCase();
    return GeoPoint.tryParse(j['wgsLat'], j['wgsLng'], CoordinateSystem.wgs) ??
        GeoPoint.tryParse(
          j['lat'],
          j['lng'],
          type.startsWith('wgs') ? CoordinateSystem.wgs : CoordinateSystem.gcj,
        );
  }

  factory Stop.fromJson(Json j) {
    final order = _i(j['order']);
    final labels = [
      _s(j['specialLabel']),
      ..._rows(j['stationTags']).map((t) => _s(t['name'])),
    ];
    final skip =
        labels.any(
          (s) => s.contains('不停靠') || s.contains('暂不停') || s.contains('甩站'),
        ) ||
        (order == 999 && _i(j['specialType']) == 2);
    return Stop(
      _s(j['sId']),
      _required(j['sn']),
      platformId: _s(j['physicalStId']),
      position: _position(j),
      segmentMeters: _distance(j['distanceToSp']),
      order: order == 999 || skip ? null : order,
      skipReason: skip
          ? (_s(j['fakeDesc']).isEmpty ? '该站不停靠' : _s(j['fakeDesc']))
          : null,
      metroLines: MetroLine._fromRows(j['metros']),
    );
  }
}

List<Stop> _stops(Object? value) => _rows(value)
    .where(_isBus)
    .where((s) => _s(s['sn']).isNotEmpty && _s(s['sId']).isNotEmpty)
    .map(Stop.fromJson)
    .toList();

/// One result per public route, preserving the original direction records
/// for callers that need to switch directions or show individual platforms.
List<BusLine> uniqueRoutes(Iterable<BusLine> lines) {
  final seen = <(String, String)>{};
  return lines.where((line) => seen.add((line.number, line.name))).toList();
}

class SearchResult {
  final List<BusLine> lines;
  final List<Stop> stops;
  final int lineCount;
  const SearchResult(this.lines, this.stops, {this.lineCount = 0});
}

bool _hasStubLines(Json row) => _rows(row['lines']).any((item) {
  final line = item['line'];
  return line is Json &&
      _isBus(line) &&
      _s(line['lineNo']).isEmpty &&
      _s(line['name']).isNotEmpty;
});

class Platform {
  final Stop stop;
  final List<({BusLine line, int? order})> services;
  const Platform(this.stop, this.services);
  factory Platform.fromJson(Json j) => Platform(Stop.fromJson(j), [
    for (final item in _rows(j['lines']))
      for (final line in _lines([item['line']]))
        (
          line: line,
          order: item['targetStation'] is Json
              ? _i(item['targetStation']['order'])
              : null,
        ),
  ]);
}

class Vehicle {
  final int order;
  final String time;
  final String id;
  final int? syncSeconds;
  final double? latitude, longitude;
  final CoordinateSystem coordinateSystem;
  GeoPoint? get position =>
      GeoPoint.tryParse(latitude, longitude, coordinateSystem);
  final int? seconds;
  final int? meters;
  final int? stopsAway;

  /// Distances on the current leg, independent of the passenger's target.
  final double? fromPreviousMeters, toNextMeters;
  final bool atStop;
  final VehicleFeatures features;

  /// Fraction traversed toward [order]. Null means no usable segment report.
  double? segmentProgress({double? segmentMeters}) {
    if (atStop) return 1;
    final from = fromPreviousMeters;
    final to = toNextMeters;
    if (from != null && to != null && from + to > 0) return from / (from + to);
    if (segmentMeters == null || segmentMeters <= 0) return null;
    if (to != null && to <= segmentMeters) return 1 - to / segmentMeters;
    if (from != null && from <= segmentMeters) return from / segmentMeters;
    return null;
  }

  const Vehicle(
    this.order,
    this.time, {
    this.id = '',
    this.syncSeconds,
    this.seconds,
    this.meters,
    this.stopsAway,
    this.fromPreviousMeters,
    this.toNextMeters,
    this.atStop = false,
    this.features = const VehicleFeatures(),
    this.latitude,
    this.longitude,
    this.coordinateSystem = CoordinateSystem.wgs,
  });
  factory Vehicle.fromJson(Json j, int? target) {
    final travel = _rows(
      j['travels'],
    ).where((t) => target != null && _i(t['order']) == target).firstOrNull;
    final seconds = _i(travel?['travelTime']);
    final distance = num.tryParse(_s(j['distanceToWaitStn']));
    final order = _i(j['order']) ?? 0;
    final remaining = target != null && target >= order && order > 0
        ? target - order
        : null;
    return Vehicle(
      order,
      _s(j['timeStr']),
      id: _s(j['busId']),
      syncSeconds: _i(j['syncTime']),
      coordinateSystem:
          _s(j['gpstype'] ?? j['gpsType']).toLowerCase().startsWith('gcj')
          ? CoordinateSystem.gcj
          : CoordinateSystem.wgs,
      latitude: double.tryParse(_s(j['lat'])),
      longitude: double.tryParse(_s(j['lng'])),
      seconds: seconds != null && seconds >= 0 ? seconds : null,
      meters:
          target != null &&
              distance != null &&
              distance.isFinite &&
              distance >= 0
          ? distance.round()
          : null,
      stopsAway: remaining,
      fromPreviousMeters: _distance(j['distToBeforeStopForTimePredict']),
      toNextMeters: _distance(j['distanceToSc']),
      atStop: _i(j['state']) == 1,
      features: VehicleFeatures.fromJson(j),
    );
  }
}

List<Vehicle> _vehicles(Json data, int? target) => [
  for (final b in _rows(data['buses']))
    if (b['render'] != false && _i(b['order']) != null)
      Vehicle.fromJson(b, target),
];

/// Recorded arrivals at a particular stop. These are not planned departures.
class TimetableDay {
  final String date;
  final List<TimeBand> bands;
  const TimetableDay(this.date, this.bands);

  static List<TimetableDay> parse(Json json, String origin) {
    final module = _rows(json['modules'])
        .where(
          (m) => m['layout'] == 'historyArrivalTime' || _i(m['type']) == 20,
        )
        .firstOrNull;
    final data = module?['data'];
    if (data is! Json || _s(data['stationName']) != origin) return const [];
    final days = <TimetableDay>[];
    for (final day in _rows(data['days'])) {
      final date = _s(day['date']);
      if (!RegExp(r'^\d{8}$').hasMatch(date)) continue;
      final bands = <TimeBand>[];
      for (final segment in _rows(day['segments'])) {
        final rows = segment['times'];
        if (rows is! List) continue;
        final times = rows
            .whereType<String>()
            .where((t) => RegExp(r'^[0-2]?\d:[0-5]\d$').hasMatch(t))
            .toList();
        if (times.isNotEmpty) {
          bands.add(
            TimeBand(
              _s(segment['tag']),
              _s(segment['fTime']),
              _s(segment['eTime']),
              times,
            ),
          );
        }
      }
      if (bands.isNotEmpty) days.add(TimetableDay(date, bands));
    }
    return days..sort((a, b) => b.date.compareTo(a.date));
  }
}

class TimeBand {
  final String tag, start, end;
  final List<String> times;
  const TimeBand(this.tag, this.start, this.end, this.times);
}

class LineDetail {
  final BusLine line;
  final List<BusLine> alternatives;
  final List<Stop> stops;
  final List<Vehicle> vehicles;
  final int? refreshSeconds;
  final List<Stop>? _itinerary;

  /// Includes non-boarding rows at their original positions.
  List<Stop> get itinerary => _itinerary ?? stops;
  final List<TimetableDay> originHistory;
  final int? targetOrder;
  const LineDetail(
    this.line,
    this.stops,
    this.vehicles, {
    this.targetOrder,
    this.alternatives = const [],
    List<Stop>? itinerary,
    this.originHistory = const [],
    this.refreshSeconds,
  }) : _itinerary = itinerary;
  factory LineDetail.fromJson(Json j) {
    final module = _rows(
      j['modules'],
    ).where((m) => _i(m['type']) == 1).firstOrNull;
    final data = _object(module?['data']);
    final line = BusLine.fromJson(_object(data['line']));
    final target = _i(data['targetOrder']);
    final itinerary = _stops(
      data['stations'],
    ).where((s) => s.order != null || s.skipped).toList();
    final stops = itinerary.where((s) => !s.skipped).toList();
    if (stops.isEmpty) throw const BusException('暂无站序信息');
    return LineDetail(
      line,
      stops,
      _vehicles(data, target),
      itinerary: itinerary,
      refreshSeconds: _i(data['refreshInterval']),
      originHistory: target == 1
          ? TimetableDay.parse(j, stops.first.name)
          : const [],
      targetOrder: target,
      alternatives: [
        for (final other in _rows(data['otherlines']))
          if (_s(other['lineId']).isNotEmpty && other['lineId'] != line.id)
            BusLine.fromJson({
              'name': line.name,
              'lineNo': line.number,
              ...other,
            }),
      ],
    );
  }
  LineDetail withFleet(List<Vehicle> current, {int? target}) => LineDetail(
    line,
    stops,
    current,
    alternatives: alternatives,
    itinerary: itinerary,
    targetOrder: target,
    originHistory: originHistory,
    refreshSeconds: refreshSeconds,
  );

  List<int> get arrivals =>
      vehicles.map((v) => v.seconds).whereType<int>().toList()..sort();
}
