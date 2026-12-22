library;

import 'package:http/http.dart' as http;
import 'src/transport.dart';

export 'src/transport.dart' show BusException;

part 'src/models.dart';
part 'src/vehicle_features.dart';

abstract interface class BusApi {
  Future<List<City>> cities();
  Future<List<GeoPoint>> route(String cityId, String lineId);
  Future<City> localCity(GeoPoint point);
  Future<List<NearbyStop>> nearby(String cityId, GeoPoint point);
  Future<SearchResult> search(String cityId, String keyword);
  Future<List<BusLine>> moreLines(String cityId, String keyword);
  Future<LineDetail> detail(String cityId, BusLine line, {int? targetOrder});
  Future<List<Platform>> station(String cityId, String stationId);
  Future<List<Vehicle>> vehicles(
    String cityId,
    BusLine line, {
    int? targetOrder,
  });
}

extension TimetableQuery on BusApi {
  /// Request the current direction's origin even when a mid-route stop is selected.
  Future<LineDetail> timetable(String cityId, BusLine line) =>
      detail(cityId, line, targetOrder: 1);
}

class ChelaileClient implements BusApi {
  final BusTransport _transport;

  /// Owns [client] and closes it when [close] is called.
  ChelaileClient({
    required String signKey,
    required String dataKey,
    http.Client? client,
    Duration timeout = const Duration(seconds: 15),
  }) : _transport = BusTransport(
         signKey: signKey,
         dataKey: dataKey,
         client: client,
         timeout: timeout,
       );

  /// Stop-to-stop road geometry, in the coordinate system returned by the server.
  @override
  Future<List<GeoPoint>> route(String cityId, String lineId) async {
    if (lineId.isEmpty) return const [];
    final data = await _transport.get('/bus/line!lineRoute.action', cityId, {
      'lineId': lineId,
      'gpstype': 'gcj',
    });
    if (_s(_object(data['line'])['lineId']) != lineId) {
      throw const BusException('轨迹与线路方向不匹配');
    }
    final system = switch (_s(data['gpstype']).toLowerCase()) {
      'wgs' || 'wgs84' => CoordinateSystem.wgs,
      'gcj' || 'gcj02' => CoordinateSystem.gcj,
      _ => throw const BusException('未知轨迹坐标系'),
    };
    return [
      for (final row in _rows(data['route']))
        ?GeoPoint.tryParse(row['lat'], row['lng'], system),
    ];
  }

  @override
  Future<List<City>> cities() async {
    final data = await _transport.get('/goocity/city/moreCities', '040');
    final cities = _rows(data['cities']).map(City.fromJson).toList();
    if (cities.isEmpty) throw const BusException('未能获取城市列表');
    return cities;
  }

  @override
  Future<City> localCity(GeoPoint point) async {
    final data = await _transport.get(
      '/goocity/city/localCity',
      '040',
      point.params,
    );
    return City.fromJson(_object(data['localCity']));
  }

  @override
  Future<List<NearbyStop>> nearby(String cityId, GeoPoint point) async {
    final data = await _transport
        .get('/bus/stop!encryptedNearPhysicalStns.action', cityId, {
          ...point.params,
          'mapLat': '${point.latitude}',
          'mapLng': '${point.longitude}',
          'mapGpsType': point.system.name,
        });
    if (data['nearStations'] is! List) throw const BusException('未获取到附近站点');
    final stops = <NearbyStop>[];
    for (final row in _rows(data['nearStations'])) {
      final meters = _i(row['distance']);
      if (meters == null ||
          meters < 0 ||
          _s(row['sn']).isEmpty ||
          _s(row['sId']).isEmpty) {
        continue;
      }
      stops.add(NearbyStop(Stop.fromJson(row), meters));
    }
    stops.sort((a, b) => a.meters.compareTo(b.meters));
    final seen = <String>{};
    return stops.where((s) => seen.add(s.stop.id)).toList();
  }

  @override
  Future<SearchResult> search(String cityId, String keyword) async {
    if (keyword.trim().isEmpty) return const SearchResult([], []);
    final data = await _transport.get(
      '/bus/query!encryptedNSearch.action',
      cityId,
      {'key': keyword.trim(), 'queryType': '1'},
    );
    final result = _object(data['result']);
    if (_rows(result['lines']).isEmpty &&
        _rows(result['stations']).isEmpty &&
        RegExp(r'^\d+专线$').hasMatch(keyword.trim())) {
      return search(cityId, keyword.trim().replaceFirst('专线', '路专线'));
    }
    return SearchResult(
      _lines(result['lines']),
      _stops(result['stations']),
      lineCount: _i(result['lineCount']) ?? 0,
    );
  }

  @override
  Future<List<BusLine>> moreLines(String cityId, String keyword) async {
    if (keyword.trim().isEmpty) return const [];
    final data = await _transport.get(
      '/bus/query!encryptedSearchMore.action',
      cityId,
      {'key': keyword.trim(), 'queryType': '1'},
    );
    return _lines(_object(data['result'])['lines']);
  }

  @override
  Future<LineDetail> detail(
    String cityId,
    BusLine line, {
    int? targetOrder,
  }) async {
    final data = await _transport
        .get('/bus/line!encNLineDetail.action', cityId, {
          'lineNo': line.number,
          'lineName': line.name,
          'timetableType': '0',
          if (line.id.isNotEmpty) 'lineId': line.id,
          if (line.direction != null) 'direction': '${line.direction}',
          if (targetOrder != null) 'targetOrder': '$targetOrder',
        });
    final detail = LineDetail.fromJson(data);
    if (line.id.isNotEmpty &&
            detail.line.id.isNotEmpty &&
            line.id != detail.line.id ||
        line.direction != null &&
            detail.line.direction != null &&
            line.direction != detail.line.direction) {
      throw const BusException('返回方向不一致，请重新搜索线路');
    }
    return detail;
  }

  @override
  Future<List<Vehicle>> vehicles(
    String cityId,
    BusLine line, {
    int? targetOrder,
  }) async {
    final data = await _transport.get('/bus/line!busList.action', cityId, {
      'lineNo': line.number,
      if (line.id.isNotEmpty) 'lineId': line.id,
      if (line.direction != null) 'direction': '${line.direction}',
      'targetOrder': '${targetOrder ?? 1}',
      'needPassedBus': '1',
      'timetableType': '0',
    });
    final reply = _object(data['line']);
    if ((line.id.isNotEmpty && _s(reply['lineId']) != line.id) ||
        (line.direction != null && _i(reply['direction']) != line.direction)) {
      throw const BusException('车辆方向不匹配');
    }
    if (data['buses'] is! List) throw const BusException('未获取到全线车辆数据');
    return _vehicles(
      data,
      _i(data['targetOrder']) == targetOrder ? targetOrder : null,
    );
  }

  @override
  Future<List<Platform>> station(String cityId, String stationId) async {
    final data = await _transport.get(
      '/bus/stop!encryptedPhyStnDetail.action',
      cityId,
      {'stationId': stationId},
    );
    if (data['stationList'] is! List) throw const BusException('未获取到站台信息');
    return _rows(data['stationList']).map(Platform.fromJson).toList();
  }

  void close() => _transport.close();
}
