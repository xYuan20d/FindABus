import 'dart:convert';
import 'package:chelaile/chelaile.dart';
import 'package:findabus/amap_route.dart';
import 'package:findabus/map_settings.dart';
import 'package:flutter/material.dart';
import 'package:amap_kit_map/amap_kit_map.dart' as amap;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widget_test.dart' show launch, tap;

void main() {
  test('同站多车按车辆 ID 追踪，经纬度更新后旧位置消失', () {
    const a = Vehicle(
      2,
      '12:00',
      id: 'A',
      latitude: 39.901,
      longitude: 116.421,
    );
    const b = Vehicle(
      2,
      '12:00',
      id: 'B',
      latitude: 39.902,
      longitude: 116.423,
    );
    final initial = vehicleLocations([a, b]);
    expect(initial.keys, containsAll(['A', 'B']));
    expect(initial['A'], mapPoint(a.position!));
    expect(initial['A'], isNot(initial['B']));
    const moved = Vehicle(
      3,
      '12:01',
      id: 'A',
      latitude: 39.902,
      longitude: 116.429,
    );
    final next = vehicleLocations([b, moved]);
    expect(next['A'], isNot(initial['A']));
    expect(next['B'], initial['B']);
    expect(vehicleLocations([moved]).containsKey('B'), isFalse);
  });
  test('不把无经纬度、无效坐标或过期位置画成实时车辆', () {
    const invalid = [
      Vehicle(1, '12:00'),
      Vehicle(1, '12:00', latitude: 0, longitude: 0),
      Vehicle(1, '12:00', latitude: 39, longitude: 117, syncSeconds: 220),
    ];
    expect(vehicleLocations(invalid), isEmpty);
    final bus = Vehicle.fromJson({
      'busId': 'T',
      'order': 7,
      'timeStr': '12:03',
      'lat': 39.1,
      'lng': 117.7,
      'syncTime': 3,
      'gpstype': 'gcj',
    }, null);
    expect(vehicleLocations([bus])['T']!.longitude, closeTo(117.7, 1e-6));
  });

  test('坐标只转换一次，天津线路起终点落在地图可见区域', () {
    final start = mapPoint(GeoPoint(39.103199, 117.713582));
    final end = mapPoint(GeoPoint(38.99328, 117.674147));
    expect(start.longitude, closeTo(117.72, .002));
    expect(start.latitude, closeTo(39.104, .002));
    expect(
      mapPoint(
        GeoPoint(start.latitude, start.longitude, system: CoordinateSystem.gcj),
      ),
      start,
    );
    final frame = MapFrame.fit([start, end], const Size(390, 320), 64);
    for (final p in [start, end]) {
      expect(frame.pixel(p).dx, inInclusiveRange(0, 390));
      expect(frame.pixel(p).dy, inInclusiveRange(64, 320));
    }
    expect(
      (frame.pixel(frame.center) - const Offset(195, 160)).distance,
      lessThan(.01),
    );
  });
  test('静态底图只请求高德 HTTPS，错误不暴露凭证', () async {
    final frame = MapFrame.fit(
      [mapPoint(GeoPoint(39, 117))],
      const Size(390, 320),
      64,
    );
    final client = MockClient((r) async {
      expect(r.url.host, 'restapi.amap.com');
      expect(r.url.scheme, 'https');
      expect(r.url.path, '/v3/staticmap');
      expect(r.url.queryParameters['size'], '390*320');
      expect(r.followRedirects, isFalse);
      return http.Response(
        jsonEncode({'infocode': '10009', 'info': 'fixture'}),
        200,
      );
    });
    await expectLater(
      staticBaseMap(frame, 'fixture', client),
      throwsA(
        isA<BusException>()
            .having((e) => e.status, 'error', '10009')
            .having((e) => e.message, 'message', isNot(contains('fixture'))),
      ),
    );
    client.close();
  });
  test('面板拖动时，线路与站点始终保持在未被遮挡的地图中央', () {
    const size = Size(390, 844);
    final path = [
      const amap.LatLng(39.904, 116.30),
      const amap.LatLng(39.94, 116.48),
    ];
    final bounds = RouteViewport.boundsOf(path);
    for (final density in [.75, 1.0, 1.5]) {
      final viewport = RouteViewport(bounds, size, 94, tileScale: density);
      for (final height in [220.0, 320.0, 500.0, 720.0]) {
        final pose = viewport.overview(height);
        final cam = viewport.camera(pose, height);
        final recovered = viewport.fromCamera(cam, height);
        expect((recovered.world - pose.world).distance, lessThan(1e-7));
        final focus = viewport.station(path.last);
        expect(focus.zoom, greaterThanOrEqualTo(pose.zoom));
        expect(focus.zoom, lessThanOrEqualTo(15));
        expect(focus.zoom, viewport.station(path.first).zoom);
        expect(
          viewport
              .fromCamera(viewport.camera(focus, height), height)
              .target
              .latitude,
          closeTo(path.last.latitude, 1e-6),
        );
      }
    }
  });
  test('无编译配置时只显示线路示意图', () async {
    SharedPreferences.setMockInitialValues({'amap.consent.v1': true});
    final prefs = await SharedPreferences.getInstance();
    final maps = MapSettings(prefs, platform: TargetPlatform.android);
    expect(maps.active, isFalse);
    expect(maps.credential, isNull);
  });
  testWidgets('首页没有密钥设置，线路详情没有全屏按钮', (t) async {
    await launch(t);
    expect(find.byTooltip('地图设置'), findsNothing);
    expect(find.byIcon(Icons.layers_outlined), findsNothing);
    await tap(t, find.text('1路'));
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
    final button = t.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.swap_horiz_rounded),
    );
    expect(button.style!.backgroundColor!.resolve({}), Colors.transparent);
  });
}
