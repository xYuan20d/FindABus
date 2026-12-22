import 'dart:async';
import 'dart:convert';
import 'package:chelaile/chelaile.dart';
import 'package:findabus/main.dart';
import 'package:findabus/location.dart';
import 'package:findabus/amap_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widget_test.dart' show FakeApi, a, b, cities, stops, tap, enter;

final base = DateTime.utc(2026, 12, 22, 7);
DateTime at(int seconds) => base.add(Duration(seconds: seconds));
GeoPoint point(double distance) => GeoPoint(39 + distance / 111195, 117);
Vehicle bus(
  double distance, {
  String id = 'ride',
  int order = 1,
  int lag = 0,
  bool stopped = false,
  int? eta,
  int? meters,
  String time = '',
}) => Vehicle(
  order,
  time,
  id: id,
  syncSeconds: lag,
  latitude: point(distance).latitude,
  longitude: 117,
  atStop: stopped,
  seconds: eta,
  meters: meters,
);
LineDetail sample(List<Vehicle> fleet, {BusLine line = a, int target = 3}) =>
    LineDetail(line, stops, fleet, targetOrder: target);
Vehicle? tick(
  RideDetector detector,
  int t,
  double phone,
  List<Vehicle> fleet, {
  double accuracy = 8,
  BusLine line = a,
}) {
  detector.add(RideFix(point(phone), at(t), accuracy));
  return detector.observe(sample(fleet, line: line), at(t));
}

class _Location implements LocationProvider, RideLocationProvider {
  final fixes = StreamController<RideFix>.broadcast(sync: true);
  bool denied = false;
  @override
  Future<GeoPoint> locate({required bool requestPermission}) async => point(0);
  @override
  Future<Stream<RideFix>> watchRide({required bool requestPermission}) async {
    if (denied) throw const LocationIssue('未授权');
    return fixes.stream;
  }
}

void main() {
  test('同车多次同行，30 秒前不确认，允许固定定位偏差和短暂停车', () {
    final d = RideDetector();
    for (int t = 0; t < 30; t += 5) {
      expect(tick(d, t, t * 5, [bus(t * 5 + 30)]), isNull);
    }
    expect(tick(d, 30, 150, [bus(180)])?.id, 'ride');
    expect(tick(d, 35, 150, [bus(180, stopped: true)])?.id, 'ride');
    expect(tick(d, 40, 150, [])?.id, 'ride');
    expect(tick(d, 75, 450, []), isNull);
  });

  test('真实车来了上报节奏：坐标停顿 10 秒跳变且滞后 12 秒可识别，后方 30 秒尾随车不误判', () {
    final d = RideDetector();
    Vehicle? matched;
    // Simulate phone moving at 8 m/s; bus GPS jumps every 10s with 12s pipeline lag,
    // while timeStr keeps ticking and syncTime stays 1..4 on frozen polls.
    var reportedBusDist = 0.0;
    for (int t = 0; t <= 48; t += 2) {
      d.add(RideFix(point(t * 8.0), at(t), 18));
      if (t % 4 == 0) {
        if (t >= 12 && (t - 12) % 10 < 4) {
          reportedBusDist = (t - 12) * 8.0;
        }
        final tickTime = '19:28:${t.toString().padLeft(2, '0')}';
        matched = d.observe(
          sample([
            bus(
              reportedBusDist,
              id: 'real-bus',
              order: 2,
              lag: 2,
              time: tickTime,
            ),
          ]),
          at(t),
        );
      }
    }
    expect(matched?.id, 'real-bus');

    // A trailing bus 32 seconds behind on the same road must NOT falsely match.
    final trailing = RideDetector();
    Vehicle? falseMatch;
    for (int t = 0; t <= 60; t += 2) {
      trailing.add(RideFix(point(t * 8.0), at(t), 10));
      if (t % 4 == 0 && t >= 32) {
        falseMatch = trailing.observe(
          sample([bus((t - 32) * 8.0, id: 'trailing', order: 1, lag: 2)]),
          at(t),
        );
      }
    }
    expect(falseMatch, isNull);
  });

  test('车辆坐标延迟成批到达时，匹配同一时间窗口内的同行轨迹', () {
    final detector = RideDetector();
    Vehicle? match;
    for (int i = 0; i <= 5; i++) {
      final seconds = 10 * i;
      detector.add(RideFix(point(85.0 * i - 85), at(seconds), 7));
      detector.add(RideFix(point(85.0 * i), at(seconds + 4), 7));
      match = detector.observe(
        sample([bus(85.0 * i, lag: 5)]),
        at(seconds + 5),
      );
    }
    expect(match?.id, 'ride');
  });

  test('定位和车辆时间对齐，WGS 和 GCJ 混用也可识别', () {
    final d = RideDetector();
    Vehicle? result;
    for (int t = 0; t <= 45; t += 5) {
      final p = mapPoint(point((t - 10) * 8));
      result = tick(d, t, t * 8, [
        Vehicle(
          1,
          '',
          id: 'mixed',
          syncSeconds: 10,
          latitude: p.latitude,
          longitude: p.longitude,
          coordinateSystem: CoordinateSystem.gcj,
        ),
      ]);
    }
    expect(result?.id, 'mixed');
  });

  test('站台静止、步行、反向经过、无车辆 ID、差精度、过期或重放数据都不确认', () {
    for (final kind in [
      'wait',
      'walk',
      'opposite',
      'noId',
      'gps',
      'stale',
      'repeat',
      'jump',
      'switch',
    ]) {
      final d = RideDetector();
      for (int t = 0; t <= 50; t += 5) {
        final x = switch (kind) {
          'wait' => 0.0,
          'walk' => t * 1.2,
          'jump' => t < 20 ? 0.0 : 170.0,
          _ => t * 6.0,
        };
        final v = bus(
          kind == 'opposite' ? 300 - x : x,
          lag: kind == 'stale' ? 50 : 0,
          id: kind == 'noId'
              ? ''
              : kind == 'switch'
              ? 'id-$t'
              : 'ride',
          time: kind == 'repeat' ? '10:00:00' : '',
        );
        expect(
          tick(d, t, x, [v], accuracy: kind == 'gps' ? 95 : 5),
          isNull,
          reason: '$kind: $t',
        );
      }
    }
  });

  test('同向两车贴近不猜车，分离后锁定，换向重新识别', () {
    final d = RideDetector();
    for (int t = 0; t <= 35; t += 5) {
      expect(
        tick(d, t, t * 6, [bus(t * 6), bus(t * 6 + 10, id: 'adjacent')]),
        isNull,
      );
    }
    expect(d.ambiguous, isTrue);
    expect(tick(d, 40, 240, [bus(240), bus(560, id: 'adjacent')])?.id, 'ride');
    expect(tick(d, 45, 270, [bus(270)], line: b), isNull);
  });

  test('下车站只允许前方正常站，下一站未停靠时可以选择', () {
    expect(canAlight(bus(0, order: 2), stops[0]), isFalse);
    expect(canAlight(bus(0, order: 2), stops[1]), isTrue);
    expect(canAlight(bus(0, order: 2, stopped: true), stops[1]), isFalse);
    expect(
      canAlight(bus(0), const Stop('x', '绕行', order: 2, skipReason: '不停靠')),
      isFalse,
    );
  });

  test('只认所乘车的 ETA，后车先到也不换车，临近、到站和过站分别处理', () {
    final d = AlightTracker(a.key, 'ride', 3, '3', 1);
    final other = bus(
      0,
      id: 'foreign',
      order: 3,
      eta: 0,
      meters: 0,
      stopped: true,
    );
    final tracking = d.update(sample([other, bus(0, eta: 260, meters: 1450)]));
    expect(tracking['state'], 'tracking');
    expect(tracking['seconds'], 260);
    expect(tracking['meters'], 1450);
    expect(d.update(sample([other]))['state'], 'missing');
    final near = d.update(
      sample([other, bus(0, order: 2, eta: 90, meters: 460)]),
    );
    expect(near['state'], 'near');
    expect(near['progress'] as int, greaterThan(0));
    expect(
      d.update(sample([bus(0, order: 3, eta: 0, meters: 25)]))['state'],
      'near',
    );
    final done = d.update(sample([bus(0, order: 3, stopped: true)]));
    expect(done, {'state': 'arrived', 'progress': 100});
    expect(d.update(sample([bus(0, order: 4)]))['state'], 'passed');
  });

  test('换线或下车站变更停止，长时间丢车不误报到站', () {
    final d = AlightTracker(a.key, 'ride', 3, '3', 1);
    expect(d.update(sample([bus(0)], line: b))['state'], 'unavailable');
    expect(
      AlightTracker(a.key, 'ride', 3, 'x', 1).update(sample([]))['state'],
      'unavailable',
    );
    for (int i = 0; i < 9; i++) {
      expect(
        d.update(sample([bus(0, order: 3, stopped: true, lag: 90)]))['state'],
        'missing',
      );
    }
    expect(
      d.update(sample([bus(0, id: 'foreign', order: 3)]))['state'],
      'lost',
    );
  });

  testWidgets('拒绝定位后能重试，切后台清除轨迹，关闭后不再自动启动', (t) async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('cn.findabus/arrival');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'current');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final loc = _Location()..denied = true;
    addTearDown(loc.fixes.close);
    final prefs = await SharedPreferences.getInstance();
    var time = base;
    final session = RideSession(
      TransitModel(
        FakeApi(),
        prefs,
        cities,
        location: loc,
        rideNow: () => time,
      ),
      a,
    );
    addTearDown(session.dispose);
    await session.start(request: true);
    expect(session.problem, isNotNull);
    expect(session.scanning, isFalse);
    loc.denied = false;
    await session.start(request: true);
    expect(session.scanning, isTrue);
    expect(prefs.getBool('rideDetection'), isTrue);
    loc.fixes.add(RideFix(point(0), time, 5));
    session.report(sample([bus(0)]));
    expect(session.detector.hasFix, isTrue);
    session.visibility(false);
    expect(session.detector.hasFix, isFalse);
    expect(loc.fixes.hasListener, isFalse);
    session.visibility(true);
    await t.pump();
    await t.pumpAndSettle();
    expect(session.scanning, isTrue);
    session.disable();
    session.visibility(false);
    session.visibility(true);
    await t.pump();
    await t.pumpAndSettle();
    expect(session.scanning, isFalse);
    expect(prefs.getBool('rideDetection'), isFalse);
  });

  testWidgets('选站时一次网络失败保留匹配，持续失联淘汰旧位置', (t) async {
    SharedPreferences.setMockInitialValues({});
    final source = _Location();
    addTearDown(source.fixes.close);
    var time = base;
    final session = RideSession(
      TransitModel(
        FakeApi(),
        await SharedPreferences.getInstance(),
        cities,
        location: source,
        rideNow: () => time,
      ),
      a,
    );
    addTearDown(session.dispose);
    await session.start(request: true);
    for (int sec = 0; sec <= 36; sec += 6) {
      time = at(sec);
      source.fixes.add(RideFix(point(sec * 6), time, 6));
      session.report(sample([bus(sec * 6)]));
    }
    expect(session.current?.id, 'ride');
    time = at(44);
    session.failed();
    expect(session.interrupted, isTrue);
    expect(session.current?.id, 'ride');
    time = at(48);
    source.fixes.add(RideFix(point(288), time, 6));
    session.report(sample([bus(288)]));
    expect(session.interrupted, isFalse);
    expect(session.current?.id, 'ride');
    time = at(80);
    session.failed();
    expect(session.current, isNull);
    expect(session.aboard, isFalse);
  });

  test('提前一站和400米内提示，缺少估时不伪造倒计时', () {
    final ride = AlightTracker(a.key, 'ride', 3, '3', 1);
    final near = ride.update(sample([bus(0, order: 2, meters: 380)]));
    expect(near['state'], 'near');
    expect(near.containsKey('seconds'), isFalse);
    final next = ride.update(sample([bus(0, order: 3, meters: 700, eta: 152)]));
    expect(next['state'], 'near');
    expect(next['stops'], 1);
    expect(next['seconds'], 152);
    expect(
      ride.update(
        sample([bus(0, order: 3, stopped: true)], target: 1),
      )['state'],
      'missing',
    );
  });

  testWidgets('模拟乘车自动识别、选站、原车 ETA、重入恢复、更改站点和取消', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    const channel = MethodChannel('cn.findabus/arrival');
    final messenger = t.binding.defaultBinaryMessenger;
    String? active;
    Map? payload;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'current') return active;
      if (call.method == 'start') {
        active = call.arguments['id'];
        payload = jsonDecode(call.arguments['payload']);
        return 'started';
      }
      if (call.method == 'stop') {
        active = null;
        return null;
      }
      fail('unexpected ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final api = FakeApi();
    final source = _Location();
    addTearDown(source.fixes.close);
    var time = base;
    final model = TransitModel(
      api,
      await SharedPreferences.getInstance(),
      cities,
      location: source,
      rideNow: () => time,
    );
    await t.pumpWidget(TransitApp(model: model));
    await t.pumpAndSettle();
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    // Auto-identification starts silently when location permission is available.
    expect(source.fixes.hasListener, isTrue);
    await tap(t, find.text('识别乘车中'));
    for (int sec = 0; sec <= 36; sec += 6) {
      time = at(sec);
      source.fixes.add(RideFix(point(sec * 6), time, 6));
      api.extraVehicles = [bus(sec * 6, order: 2, eta: 291, meters: 1380)];
      await t.pump(const Duration(seconds: 5));
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(find.text('已识别乘车，请选择下车站'), findsOneWidget);
    final modal = find.byType(BottomSheet);
    expect(
      find.descendant(of: modal, matching: find.text('天慧路总站')),
      findsNothing,
    );
    await tap(t, find.descendant(of: modal, matching: find.text('天河北公交总站')));
    await tap(t, find.text('开启下车提醒'));
    expect(source.fixes.hasListener, isFalse);
    expect(payload!['rideVehicle'], 'ride');
    expect(payload!['order'], 3);
    expect(payload!.containsKey('lat'), isFalse);
    expect(find.text('天河北公交总站 下车'), findsOneWidget);
    expect(find.text('提醒中'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stop-reminder-3')),
        matching: find.text('下车'),
      ),
      findsOneWidget,
    );
    expect(find.text('1.38公里'), findsWidgets);
    expect(find.text('2站'), findsWidgets);
    await tap(t, find.byType(BackButton));
    await tap(t, find.text('78A路'));
    expect(find.text('天河北公交总站 下车'), findsOneWidget);
    await tap(t, find.text('提醒中'));
    await tap(t, find.descendant(of: modal, matching: find.text('天慧路北')));
    await tap(t, find.text('更改下车站'));
    expect(payload!['order'], 2);
    expect(payload!['rideVehicle'], 'ride');
    expect(find.text('天慧路北 下车'), findsOneWidget);
    expect(find.byKey(const ValueKey('stop-reminder-3')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('stop-reminder-2')),
        matching: find.text('下车'),
      ),
      findsOneWidget,
    );
    expect(find.text('下一站'), findsWidgets);
    expect(source.fixes.hasListener, isFalse);
    await tap(t, find.text('提醒中'));
    await tap(t, find.text('取消下车提醒'));
    expect(active, isNull);
    expect(find.byKey(const ValueKey('stop-reminder-2')), findsNothing);
    expect(find.text('提醒中'), findsNothing);
    await t.pumpWidget(const SizedBox());
    expect(source.fixes.hasListener, isFalse);
  });

  testWidgets('未识别时可手动选车并停止自动识别，站点图长按公交车也可设为当前乘车', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    const channel = MethodChannel('cn.findabus/arrival');
    final messenger = t.binding.defaultBinaryMessenger;
    String? active;
    Map? payload;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'current') return active;
      if (call.method == 'start') {
        active = call.arguments['id'];
        payload = jsonDecode(call.arguments['payload']);
        return 'started';
      }
      if (call.method == 'stop') {
        active = null;
        return null;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final api = FakeApi()
      ..extraVehicles = [
        bus(0, id: 'manual-bus', order: 2, eta: 180, meters: 800),
      ];
    final source = _Location();
    addTearDown(source.fixes.close);
    final model = TransitModel(
      api,
      await SharedPreferences.getInstance(),
      cities,
      location: source,
      rideNow: () => base,
    );
    await t.pumpWidget(TransitApp(model: model));
    await t.pumpAndSettle();
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(source.fixes.hasListener, isTrue);

    // 1. Long-press the bus painted on the left lane at stop 2 (天慧路北).
    final rowY = t.getCenter(find.text('天慧路北')).dy;
    final listLeft = t
        .getTopLeft(find.byKey(const ValueKey('station-scrollbar')))
        .dx;
    await t.longPressAt(Offset(listLeft + 44, rowY));
    await t.pumpAndSettle();
    expect(source.fixes.hasListener, isFalse);
    expect(find.text('已乘车'), findsOneWidget);

    // Tap upcoming stop 3 (天河北公交总站) and subscribe directly via bell button.
    await tap(t, find.text('天河北公交总站'));
    expect(find.text('天河北公交总站 下车'), findsOneWidget);
    await tap(t, find.byTooltip('开启下车提醒'));
    expect(payload!['rideVehicle'], 'manual-bus');
    expect(payload!['order'], 3);
    expect(find.text('提醒中'), findsOneWidget);

    // 2. Cancel reminder, clear manual selection, then pick manually inside sheet.
    await tap(t, find.text('提醒中'));
    await tap(t, find.text('取消下车提醒'));
    await tap(t, find.text('已乘车'));
    await tap(t, find.text('重新选车'));
    expect(find.text('手动选择当前乘坐车辆'), findsOneWidget);
    await tap(t, find.textContaining('驶向 天慧路北'));
    expect(source.fixes.hasListener, isFalse);
    expect(find.text('已选当前乘坐车辆，请选择下车站'), findsOneWidget);
  });
}
