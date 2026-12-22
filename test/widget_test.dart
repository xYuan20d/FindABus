import 'dart:async';
import 'package:chelaile/chelaile.dart';
import 'package:findabus/main.dart';
import 'package:findabus/metro_badges.dart';
import 'package:findabus/vehicle_icon.dart';
import 'package:findabus/route_map.dart';
import 'package:findabus/location.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const a = BusLine(
  id: 'a',
  number: '00782',
  name: '78A',
  start: '天慧路总站',
  end: '天河北公交总站',
  first: '06:30',
  last: '22:00',
  price: '2元',
);
const b = BusLine(
  id: 'b',
  number: '00782',
  name: '78A',
  start: '天河北公交总站',
  end: '天慧路总站',
  first: '06:40',
  last: '22:00',
  price: '2元',
);
const cities = [
  City('040', '广州', '广东', pinyin: 'GuangZhou', hot: true),
  City('027', '北京', '北京', pinyin: 'BeiJing', hot: true),
];
const stops = [
  Stop(
    '1',
    '天慧路总站',
    order: 1,
    metroLines: [
      MetroLine('地铁10号线', number: '10号线', rgb: 0xb9cf0a),
      MetroLine('地铁2号线', number: '2号线', rgb: 0xece115),
    ],
  ),
  Stop('2', '天慧路北', order: 2),
  Stop('3', '天河北公交总站', order: 3),
];

class FakeApi implements BusApi {
  @override
  Future<List<GeoPoint>> route(String cityId, String lineId) async => const [];
  @override
  Future<List<Vehicle>> vehicles(
    String cityId,
    BusLine line, {
    int? targetOrder,
  }) async {
    fleetCalls++;
    return [
      const Vehicle(1, '12:00', seconds: 109, meters: 242, stopsAway: 1),
      ...extraVehicles,
    ];
  }

  int? requestedOrder;
  String? requestedPlatformId;
  List<NearbyStop>? customNearby;
  List<Platform> Function(String stationId, String? platformId)? customStation;
  List<Stop>? longLine;
  Completer<void>? detailGate;
  int detailCalls = 0;
  int fleetCalls = 0;
  List<Vehicle> extraVehicles = [];
  final pending = Completer<SearchResult>();
  bool fail = false;
  @override
  Future<City> localCity(GeoPoint point) async => _cities.first;
  @override
  Future<List<NearbyStop>> nearby(String cityId, GeoPoint point) async =>
      customNearby ??
      [NearbyStop(stops[1], 26), NearbyStop(stops[0], 120)];
  @override
  Future<List<City>> cities() async => [..._cities];
  @override
  Future<List<BusLine>> moreLines(String cityId, String keyword) async => [
    a,
    b,
  ];
  @override
  Future<SearchResult> search(String cityId, String keyword) async {
    if (fail) throw const BusException('网络异常');
    if (keyword == '慢') return pending.future;
    if (keyword == '无') return const SearchResult([], []);
    if (keyword == '天慧') return SearchResult([], [stops.first]);
    if (keyword == '1路') {
      return const SearchResult([
        BusLine(
          id: '1',
          number: '1',
          name: '1',
          start: '芳村花园南门总站',
          end: '东山（署前路）总站',
        ),
        BusLine(
          id: '2',
          number: '2',
          name: 'B1',
          start: 'BRT体育中心',
          end: '鹿鸣山总站',
        ),
        BusLine(
          id: '3',
          number: '3',
          name: '番1',
          start: '祈福新邨总站',
          end: '区公汽公司总站',
        ),
      ], []);
    }
    return const SearchResult([a, b], [], lineCount: 5);
  }

  @override
  Future<LineDetail> detail(
    String cityId,
    BusLine line, {
    int? targetOrder,
  }) async {
    detailCalls++;
    if (detailGate != null) await detailGate!.future;
    requestedOrder = targetOrder;
    if (longLine case final route?) {
      return LineDetail(
        line,
        route,
        extraVehicles,
        alternatives: [line == a ? b : a],
        itinerary: [
          ...route.take(6),
          const Stop('skip', '临时站', skipReason: '跳站'),
          ...route.skip(6),
        ],
        targetOrder: targetOrder ?? 1,
      );
    }
    return LineDetail(
      line,
      stops,
      [
        const Vehicle(1, '12:00', seconds: 109, meters: 242, stopsAway: 1),
        ...extraVehicles,
      ],
      itinerary: [
        stops.first,
        const Stop('skip', '临时站', skipReason: '暂停运营'),
        ...stops.skip(1),
      ],
      originHistory: targetOrder == 1
          ? const [
              TimetableDay('20261220', [
                TimeBand('morning_peak', '06:00', '10:00', ['06:51', '07:09']),
                TimeBand('evening_peak', '16:00', '20:00', ['18:08']),
              ]),
            ]
          : const [],
      targetOrder: targetOrder ?? 1,
      alternatives: [line == a ? b : a],
    );
  }

  @override
  Future<List<Platform>> station(
    String cityId,
    String stationId, {
    String? platformId,
  }) async {
    requestedPlatformId = platformId;
    if (customStation case final fn?) return fn(stationId, platformId);
    return [
      Platform(stops.first, [(line: a, order: 1)]),
    ];
  }
}

const _cities = cities;

class TestLocation implements LocationProvider {
  final bool denied;
  const TestLocation({this.denied = false});
  @override
  Future<GeoPoint> locate({required bool requestPermission}) async {
    if (denied) throw const LocationIssue('未获定位权限，可手动搜索站点');
    return GeoPoint(23.186256, 113.418766);
  }
}

Future<TransitModel> launch(
  WidgetTester t, {
  Size size = const Size(375, 812),
  double scale = 1,
  LocationProvider location = const TestLocation(),
  Brightness brightness = Brightness.light,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  t.platformDispatcher.platformBrightnessTestValue = brightness;
  t.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(() {
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });
  SharedPreferences.setMockInitialValues({});
  final model = TransitModel(
    FakeApi(),
    await SharedPreferences.getInstance(),
    cities,
    location: location,
  );
  await t.pumpWidget(TransitApp(model: model));
  await t.pumpAndSettle();
  return model;
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

Future<void> enter(WidgetTester t, String q) async {
  await t.enterText(find.byType(TextField).first, q);
  await t.pump(const Duration(milliseconds: 480));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('最近站按方向和距离，排除远处、过期、跳站、另一侧站台', (t) async {
    final m = await launch(t);
    m.select(
      cities.first,
      localStops: [
        NearbyStop(stops.first, 120),
        NearbyStop(stops[1], 26),
        const NearbyStop(Stop('p', '右侧', platformId: 'r'), 1),
      ],
    );
    expect(m.nearestOrder(stops), 2);
    expect(
      m.nearestOrder(const [Stop('p', '左侧', order: 1, platformId: 'l')]),
      isNull,
    );
    m.select(cities.first, localStops: [], position: GeoPoint(23.186, 113.418));
    final local = [
      Stop(
        's',
        '不停靠',
        order: 4,
        position: GeoPoint(23.186, 113.418),
        skipReason: '跳站',
      ),
      Stop('1', '远处', order: 1, position: GeoPoint(23.22, 113.418)),
      Stop('2', '最近', order: 2, position: GeoPoint(23.187, 113.418)),
    ];
    expect(m.nearestOrder(local.take(2).toList()), isNull);
    expect(m.nearestOrder(local), 2);
    m.locatedAt = DateTime.now().subtract(const Duration(minutes: 11));
    expect(m.nearestOrder(local), isNull);
    await t.pumpAndSettle();
  });

  testWidgets('弱网先呈现线路方向和底图，恢复前台立即刷新所选站', (t) async {
    final model = await launch(t);
    final api = model.api as FakeApi;
    final gate = Completer<void>();
    api.detailGate = gate;
    await enter(t, '78A');
    await t.tap(find.text('78A路'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(RouteBackdrop), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('开往 天河北公交总站'), findsOneWidget);
    gate.complete();
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tap(t, find.text('天慧路北'));
    final before = api.detailCalls;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 5));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(api.detailCalls, before + 1);
    expect(api.requestedOrder, 2);
  });

  testWidgets('站台指定的上车站优先，最近标记仍在另一站，减少动效时跳过展开', (t) async {
    final model = await launch(t);
    model.select(cities.first, localStops: [NearbyStop(stops[1], 40)]);
    await enter(t, '天慧');
    await tap(t, find.text('天慧路总站'));
    await tap(t, find.text('78A路'));
    expect(find.text('在 天慧路总站 等车'), findsOneWidget);
    expect(find.text('离我最近'), findsOneWidget);
    expect(find.byKey(const ValueKey('line-reveal')), findsNothing);
  });

  testWidgets('启动上移只播一次，线路由行展开再收回，返回后保留搜索', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final model = TransitModel(
      FakeApi(),
      await SharedPreferences.getInstance(),
      cities,
    );
    await t.pumpWidget(TransitApp(model: model));
    await t.pump();
    final start = t.getCenter(find.text('广州')).dy;
    await t.pump(const Duration(milliseconds: 170));
    final mid = t.getCenter(find.text('广州')).dy;
    await t.pumpAndSettle();
    final rest = t.getCenter(find.text('广州')).dy;
    expect(start - rest, greaterThan(500));
    expect(mid, inExclusiveRange(rest + (start - rest) * .65, start));
    await enter(t, '78A');
    final source = t.getRect(find.byType(RouteRow));
    await t.tap(find.text('78A路'));
    await t.pump();
    await t.pump();
    final reveal = find.byKey(const ValueKey('line-reveal'));
    final face = find.descendant(of: reveal, matching: find.byType(RouteRow));
    expect(t.getRect(reveal), source);
    expect(face, findsOneWidget);
    await t.pump(const Duration(milliseconds: 90));
    double height() => t.getSize(reveal).height;
    expect(height(), inExclusiveRange(120, 844));
    await t.pumpAndSettle();
    expect(height(), 844);
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 210));
    expect(height(), inExclusiveRange(85, 844));
    await t.pump(const Duration(milliseconds: 167));
    expect(face, findsOneWidget);
    expect(height(), closeTo(source.height, 20));
    expect(t.getCenter(reveal).dy, closeTo(source.center.dy, 5));
    await t.pumpAndSettle();
    expect(find.byType(LinePage), findsNothing);
    expect(find.text('78A路'), findsOneWidget);
    expect(t.getCenter(find.text('广州')).dy, rest);
  });

  test('同一区间分开显示，跨站临近合并，分离后恢复单车', () {
    final positions = vehicleLanePositions(
      LineDetail(a, stops, const [
        Vehicle(2, '', id: 'bus1', fromPreviousMeters: 160, toNextMeters: 640),
        Vehicle(2, '', id: 'bus2', fromPreviousMeters: 760, toNextMeters: 40),
        Vehicle(3, '', id: 'bus3', fromPreviousMeters: 40, toNextMeters: 760),
        Vehicle(3, '', id: 'stale', syncSeconds: 181),
        Vehicle(12, '', id: 'outside'),
      ]),
    );
    expect(positions, {'id:bus1': .2, 'id:bus2': .95, 'id:bus3': 1.05});
    expect(groupLaneMarkers(positions.values.map((e) => e * 72)), [
      (center: 14.4, count: 1),
      (center: 72.0, count: 2),
    ]);
    expect(groupLaneMarkers([14, 68, 109]).length, 3);
  });
  test('跳站占用真实行高，车辆停靠到正确站序，缺里程时回退坐标', () {
    final route = [
      Stop(
        '1',
        '甲',
        order: 1,
        position: GeoPoint(39, 117, system: CoordinateSystem.gcj),
      ),
      Stop(
        '2',
        '乙',
        order: 2,
        position: GeoPoint(39.01, 117, system: CoordinateSystem.gcj),
      ),
    ];
    final positions = vehicleLanePositions(
      LineDetail(
        a,
        route,
        const [
          Vehicle(
            2,
            '',
            id: 'A',
            latitude: 39.0025,
            longitude: 117,
            coordinateSystem: CoordinateSystem.gcj,
          ),
          Vehicle(2, '', id: 'B', atStop: true),
        ],
        itinerary: [
          route.first,
          const Stop('skipped', '跳站', skipReason: '跳站'),
          route.last,
        ],
      ),
    );
    expect(positions['id:A'], closeTo(.5, .01));
    expect(positions['id:B'], 2);
  });
  test('车标聚合只在车型一致时显示具体车型', () {
    expect(
      sharedDeck([VehicleDeck.single, VehicleDeck.doubleDeck]),
      VehicleDeck.unknown,
    );
    expect(
      sharedDeck([VehicleDeck.unknown, VehicleDeck.doubleDeck]),
      VehicleDeck.unknown,
    );
    expect(
      sharedDeck([VehicleDeck.doubleDeck, VehicleDeck.doubleDeck]),
      VehicleDeck.doubleDeck,
    );
  });
  testWidgets('双层和单层图标、无障碍及拥挤标签同时显示，小屏大字自动折行', (t) async {
    final model = await launch(
      t,
      size: const Size(340, 680),
      scale: 1.2,
      brightness: Brightness.dark,
    );
    (model.api as FakeApi).extraVehicles = [
      Vehicle.fromJson({
        'busId': 'double',
        'order': 2,
        'busDesc': '双层',
        'busDescList': ['双层', '无障碍', 'AED'],
        'busTagList': [
          {'title': '不拥挤'},
        ],
      }, null),
      Vehicle.fromJson({
        'busId': 'single',
        'order': 3,
        'busDesc': '单层',
        'busTagList': [
          {'title': '行李'},
        ],
      }, null),
    ];
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(find.bySemanticsLabel(RegExp('双层公交车')), findsWidgets);
    await tap(t, find.text('全线车辆 3'));
    for (final label in ['单层', '双层', '无障碍', 'AED', '不拥挤', '行李']) {
      expect(find.text(label), findsOneWidget);
    }
    final icons = t.widgetList<VehicleIcon>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(VehicleIcon),
      ),
    );
    expect(icons.map((v) => v.deck), [
      VehicleDeck.unknown,
      VehicleDeck.doubleDeck,
      VehicleDeck.single,
    ]);
    expect(t.takeException(), isNull);
  });

  testWidgets('同站多车显示数量，逐车保留距离和到站预测', (t) async {
    final model = await launch(t);
    (model.api as FakeApi).extraVehicles = [
      const Vehicle(1, '12:00', seconds: 160, meters: 437, stopsAway: 1),
      const Vehicle(3, '12:00'),
    ];
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    await tap(t, find.text('天慧路北'));
    expect(find.text('全线车辆 3'), findsOneWidget);
    expect(find.textContaining('437米'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('2 辆公交车')), findsWidgets);
  });

  testWidgets('车标、米数和秒级到站时间按上车站显示，跳站不可选', (t) async {
    final model = await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(find.text('此站不停靠'), findsOneWidget);
    await tap(t, find.text('临时站'));
    expect((model.api as FakeApi).requestedOrder, isNull);
    await tap(t, find.text('天慧路北'));
    expect(find.textContaining('·'), findsNothing);
    expect(find.text('1站'), findsNWidgets(2));
    expect(find.text('242米'), findsNWidgets(2));
    expect(
      t.getTopLeft(find.text('242米').first).dx -
          t.getTopRight(find.text('1站').first).dx,
      greaterThanOrEqualTo(10),
    );
    expect(
      t.getTopLeft(find.byKey(const ValueKey('station-scrollbar'))).dy,
      greaterThan(t.getBottomLeft(find.text('发车时刻表')).dy),
    );
    await tap(t, find.text('全线车辆 1'));
    expect((model.api as FakeApi).fleetCalls, 1);
    expect(find.text('距 天慧路北'), findsOneWidget);
  });
  testWidgets('发车时刻表独立请求始发站，不改变当前等车站', (t) async {
    final model = await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    await tap(t, find.text('天慧路北'));
    expect((model.api as FakeApi).requestedOrder, 2);
    await tap(t, find.text('发车时刻表'));
    expect((model.api as FakeApi).requestedOrder, 1);
    expect(find.text('早高峰'), findsOneWidget);
    expect(find.text('晚高峰'), findsOneWidget);
    expect(find.text('06:51'), findsOneWidget);
    await tap(t, find.byType(BackButton));
    expect(find.text('在 天慧路北 等车'), findsOneWidget);
  });
  const panelKey = ValueKey('line-sheet');
  final sheet = find.byKey(panelKey);
  final list = find.byKey(const ValueKey('station-scrollbar'));
  ScrollController controller(WidgetTester t) =>
      t.widget<RawScrollbar>(list).controller!;
  Future<FakeApi> longRoute(
    WidgetTester t, {
    Size size = const Size(390, 844),
    bool motion = false,
    double scale = 1,
    int? nearest,
  }) async {
    final model = await launch(t, size: size, scale: scale);
    if (motion) {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await t.pumpAndSettle();
    }
    final api = model.api as FakeApi;
    api.longLine = [
      for (var i = 1; i <= 40; i++)
        Stop(
          's$i',
          '公交站$i',
          order: i,
          metros: i % 3 == 0 ? const ['地铁2号线'] : const [],
        ),
    ];
    if (nearest != null) {
      model.select(
        cities.first,
        localStops: [NearbyStop(api.longLine![nearest - 1], 20)],
      );
    }
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    return api;
  }

  testWidgets('末站继续上拉时车标与站点在同一拉伸层，松开后同步复位', (t) async {
    final api = await longRoute(t, motion: true);
    api.extraVehicles = [
      const Vehicle(38, '', id: 'stopped1', atStop: true),
      const Vehicle(38, '', id: 'stopped2', atStop: true),
      const Vehicle(
        40,
        '',
        id: 'approaching',
        fromPreviousMeters: 500,
        toNextMeters: 500,
      ),
    ];
    await tap(t, find.byTooltip('刷新'));
    await tap(t, find.byKey(const ValueKey('line-handle')));
    for (var i = 0; i < 4; i++) {
      controller(t).jumpTo(controller(t).position.maxScrollExtent);
      await t.pumpAndSettle();
    }
    final stretch = find.descendant(
      of: list,
      matching: find.byType(StretchEffect),
    );
    final row = find.text('39');
    final finger = await t.startGesture(t.getCenter(row));
    await finger.moveBy(const Offset(0, -95));
    await t.pump();
    await finger.moveBy(const Offset(0, -85));
    await t.pump(const Duration(milliseconds: 32));
    expect(
      t.widget<StretchEffect>(stretch).stretchStrength.abs(),
      greaterThan(0),
    );
    final paint = find.descendant(
      of: stretch,
      matching: find.byWidgetPredicate(
        (w) =>
            w is CustomPaint &&
            w.foregroundPainter != null &&
            w.child is RepaintBoundary,
      ),
    );
    expect(paint, findsOneWidget);
    expect(find.descendant(of: paint, matching: row), findsOneWidget);
    void aligned() {
      final box = t.renderObject<RenderBox>(paint);
      double center(String label) {
        final node = t.renderObject<RenderBox>(find.text(label));
        return node
            .localToGlobal(node.size.center(Offset.zero), ancestor: box)
            .dy;
      }

      final y = center('38'), between = (center('39') + center('40')) / 2;
      final painter = t.widget<CustomPaint>(paint).foregroundPainter!;
      expect(
        (Canvas c) => painter.paint(c, box.size),
        paints
          ..translate(x: 44, y: y)
          ..translate(x: 44, y: between),
      );
    }

    aligned();
    await finger.up();
    await t.pumpAndSettle();
    expect(t.widget<StretchEffect>(stretch).stretchStrength, closeTo(0, .001));
    aligned();
  });

  testWidgets('车标沿真实行中心移动，半程、到站与滚动后保持同一轴线', (t) async {
    final api = await longRoute(t, motion: true);
    final lane = find
        .ancestor(
          of: find.descendant(of: list, matching: find.byType(Viewport)),
          matching: find.byType(CustomPaint),
        )
        .first;
    final origin = t.getTopLeft(list);
    double y(int index) =>
        t
            .getCenter(
              find.descendant(of: sheet, matching: find.text('$index')),
            )
            .dy -
        origin.dy;
    void at(double target) {
      final painter = t.widget<CustomPaint>(lane).foregroundPainter!;
      expect(
        (Canvas canvas) => painter.paint(canvas, t.getSize(lane)),
        paints..something(
          (method, args) =>
              method == #translate &&
              args.first == 44.0 &&
              ((args[1] as double) - target).abs() < .8,
        ),
      );
    }

    api.extraVehicles = [
      const Vehicle(
        3,
        '',
        id: 'moving',
        fromPreviousMeters: 100,
        toNextMeters: 300,
      ),
    ];
    await tap(t, find.byTooltip('刷新'));
    final first = y(2) * .75 + y(3) * .25;
    at(first);
    api.extraVehicles = [const Vehicle(3, '', id: 'moving', atStop: true)];
    await t.tap(find.byTooltip('刷新'));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    at((first + y(3)) / 2);
    await t.pump(const Duration(milliseconds: 1300));
    at(y(3));
    controller(t).jumpTo(60);
    await t.pump();
    at(y(3));
  });

  testWidgets('中档慢推浏览站点，快推展开，拖把手收回保留列表位置', (t) async {
    await longRoute(t, motion: true);
    final initial = t.getSize(sheet).height;
    final start = t.getCenter(list);
    await t.timedDragFrom(
      start,
      const Offset(0, -152),
      const Duration(milliseconds: 610),
    );
    await t.pumpAndSettle();
    expect(t.getSize(sheet).height, closeTo(initial, 1));
    final scrolled = controller(t).offset;
    expect(scrolled, greaterThan(110));
    await t.timedDragFrom(
      start,
      const Offset(0, -196),
      const Duration(milliseconds: 110),
    );
    await t.pumpAndSettle();
    expect(t.getSize(sheet).height, greaterThan(755));
    expect(controller(t).offset, closeTo(scrolled, 2));
    await t.tap(find.byKey(const ValueKey('line-handle')));
    await t.pumpAndSettle();
    expect(t.getSize(sheet).height, closeTo(initial, 1));
    expect(controller(t).offset, closeTo(scrolled, 2));
  });

  for (final size in [const Size(390, 844), const Size(340, 618)]) {
    testWidgets('展开点末站，收回后末站和上车标记在可视区域 $size', (t) async {
      await longRoute(t, size: size, motion: true);
      final initial = t.getSize(sheet).height;
      await tap(t, find.byKey(const ValueKey('line-handle')));
      for (var i = 0; i < 4; i++) {
        controller(t).jumpTo(controller(t).position.maxScrollExtent);
        await t.pumpAndSettle();
      }
      final station = find.text('公交站40');
      expect(station.hitTestable(), findsOneWidget);
      await t.tap(station);
      await t.pumpAndSettle();
      expect(t.getSize(sheet).height, closeTo(initial, 1));
      expect(station.hitTestable(), findsOneWidget);
      final mark = find.descendant(
        of: sheet,
        matching: find.byIcon(Icons.my_location_rounded),
      );
      expect(mark, findsOneWidget);
      expect(t.widget<Icon>(mark).semanticLabel, '上车站');
      expect(t.getCenter(mark).dy, closeTo(t.getCenter(station).dy, 1));
      expect(controller(t).offset, greaterThan(1200));
      expect(t.getBottomLeft(station).dy, lessThan(t.getBottomLeft(sheet).dy));
    });
  }
  for (final (size, scale) in [
    (const Size(407, 904), 1.3),
    (const Size(360, 804), 1.0),
    (const Size(340, 618), 1.0),
  ]) {
    testWidgets('线路摘要固定，滚到后段和选择站点时仍可见 $size 字号 $scale', (t) async {
      await longRoute(t, size: size, scale: scale);
      final heading = find.text('开往 天河北公交总站');
      final schedule = find.text('发车时刻表');
      final original = t.getTopLeft(heading).dy;
      for (var i = 0; i < 4; i++) {
        controller(t).jumpTo(controller(t).position.maxScrollExtent);
        await t.pumpAndSettle();
      }
      final station = find.text('公交站39');
      expect(station.hitTestable(), findsOneWidget);
      expect(heading.hitTestable(), findsOneWidget);
      expect(schedule.hitTestable(), findsOneWidget);
      expect(t.getTopLeft(heading).dy, closeTo(original, 1));
      expect(
        t.getBottomLeft(schedule).dy,
        lessThanOrEqualTo(t.getTopLeft(list).dy),
      );
      await t.tap(station);
      await t.pumpAndSettle();
      expect(station.hitTestable(), findsOneWidget);
      expect(find.text('在 公交站39 等车').hitTestable(), findsOneWidget);
      expect(heading.hitTestable(), findsOneWidget);
      expect(find.byTooltip('换向'), findsOneWidget);
      expect(controller(t).offset, greaterThan(1000));
      await tap(t, find.byTooltip('刷新'));
      expect(heading.hitTestable(), findsOneWidget);
      expect(station.hitTestable(), findsOneWidget);
      await t.tap(find.byTooltip('换向'));
      await t.pumpAndSettle();
      expect(find.text('开往 天慧路总站').hitTestable(), findsOneWidget);
    });
  }

  testWidgets('大字号短屏保留站点视口，摘要超高时可以单独查看', (t) async {
    await longRoute(t, size: const Size(320, 650), scale: 2, nearest: 39);
    final header = find.byKey(const ValueKey('route-summary'));
    final heading = find.text('开往 天河北公交总站');
    final station = find.text('公交站39');
    expect(heading.hitTestable(), findsOneWidget);
    expect(station.hitTestable(), findsOneWidget);
    expect(t.getSize(list).height, greaterThan(85));
    expect(
      t.getBottomLeft(header).dy,
      lessThanOrEqualTo(t.getTopLeft(list).dy),
    );
    final offset = controller(t).offset;
    await t.drag(header, const Offset(0, -360));
    await t.pumpAndSettle();
    expect(find.text('全线车辆 0').hitTestable(), findsOneWidget);
    expect(controller(t).offset, closeTo(offset, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('自动选末段未构建站点，手动查看其他站点后刷新不抢滚动位置', (t) async {
    await longRoute(t, nearest: 36);
    expect(find.text('公交站36').hitTestable(), findsOneWidget);
    controller(t).jumpTo(150);
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('刷新'));
    expect(controller(t).offset, closeTo(150, 1));
  });

  testWidgets('拖动一比一，松手弹簧吸附可被下一次拖动中断', (t) async {
    await launch(t);
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    final sheet = find.byKey(const ValueKey('line-sheet'));
    final handle = find.byKey(const ValueKey('line-handle'));
    double top() => t.getTopLeft(sheet).dy;
    final initial = top();
    final touch = await t.startGesture(t.getCenter(handle));
    await touch.moveBy(const Offset(0, -60));
    await t.pump();
    expect(top(), closeTo(initial - 60, 1));
    await touch.moveBy(const Offset(0, -90));
    await t.pump();
    expect(top(), closeTo(initial - 150, 1));
    await touch.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 65));
    expect(top(), inExclusiveRange(64, initial - 150));
    final touch2 = await t.startGesture(t.getCenter(handle));
    await touch2.moveBy(const Offset(0, 115));
    await t.pump();
    await touch2.up();
    await t.pumpAndSettle();
    expect(top(), closeTo(initial, 1));
  });
  testWidgets('首页只保留左侧城市入口', (t) async {
    await launch(t);
    expect(find.text('随行公交'), findsNothing);
    expect(t.getTopLeft(find.text('广州')).dx, lessThan(55));
    await tap(t, find.text('广州'));
    await tap(t, find.text('北京').last);
    expect(find.text('北京'), findsOneWidget);
  });

  testWidgets('线路面板可拖动到三档，地图和刷新不丢失选站', (t) async {
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    final panel = find.byKey(const ValueKey('line-sheet'));
    final handle = find.byKey(const ValueKey('line-handle'));
    double height() => t.getSize(panel).height;
    final initial = height();
    expect(initial, closeTo(812 * .62, 1));
    await t.drag(handle, const Offset(0, 340));
    await t.pumpAndSettle();
    expect(height(), lessThan(140));
    await tap(t, handle);
    expect(height(), closeTo(initial, 1));
    await t.drag(find.text('天慧路北'), const Offset(0, -265));
    await t.pumpAndSettle();
    expect(height(), greaterThan(710));
    await t.drag(handle, const Offset(0, 240));
    await t.pumpAndSettle();
    expect(height(), closeTo(initial, 1));
    await t.drag(handle, const Offset(0, 350));
    await t.pumpAndSettle();
    expect(height(), lessThan(140));
    final map = find.byType(RouteMap);
    final size = t.getSize(map);
    final points = projectStops(
      stops,
      Rect.fromLTRB(
        size.width * .115,
        104,
        size.width * .885,
        size.height - 106,
      ),
    );
    await t.tapAt(t.getTopLeft(map) + points[1]);
    await t.pumpAndSettle();
    expect(find.text('在 天慧路北 等车'), findsOneWidget);
    expect(height(), closeTo(initial, 1));
    await tap(t, find.byTooltip('刷新'));
    expect(find.text('在 天慧路北 等车'), findsOneWidget);
    await tap(t, handle);
    await tap(t, find.text('天慧路北'));
    expect(height(), closeTo(initial, 1));
    await tap(t, handle);
    await tap(t, find.byTooltip('换向'));
    expect(height(), greaterThan(710));
    expect(find.text('开往 天慧路总站'), findsOneWidget);
  });

  testWidgets('滚轮先展开面板，反向滚回地图', (t) async {
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    final panel = find.byKey(const ValueKey('line-sheet'));
    Future<void> wheel(double delta) async {
      await t.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: t.getCenter(find.text('开往 天河北公交总站')),
          scrollDelta: Offset(0, delta),
        ),
      );
      await t.pump(const Duration(milliseconds: 200));
      await t.pumpAndSettle();
    }

    await wheel(190);
    expect(t.getSize(panel).height, greaterThan(700));
    await wheel(-205);
    expect(t.getSize(panel).height, closeTo(812 * .62, 1));
  });
  test('示意图保留站点顺序，坐标缺失时仍可绘制', () {
    const box = Rect.fromLTWH(12, 18, 200, 140);
    final route = [
      Stop('1', '甲', position: GeoPoint(39, 117)),
      Stop('2', '乙', position: GeoPoint(40, 118)),
    ];
    final projected = projectStops(route, box);
    expect(projected.first.dx, lessThan(projected.last.dx));
    expect(projected.first.dy, greaterThan(projected.last.dy));
    expect(
      projectStops(route.reversed.toList(), box),
      projected.reversed.toList(),
    );
    expect(
      projectStops([route.first, stops.last], box).every((p) => p.isFinite),
      isTrue,
    );
    expect(projectStops([stops.first], box).single.isFinite, isTrue);
  });

  testWidgets('地铁换乘标识跟随接口颜色，点击仍选择公交站', (t) async {
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(find.byIcon(Icons.subway_rounded), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp('可换乘地铁10号线')), findsOneWidget);
    expect(t.widget<Text>(find.text('10号线')).style!.color, Colors.black);
    await tap(t, find.text('2号线'));
    expect(find.text('在 天慧路总站 等车'), findsOneWidget);
  });
  testWidgets('深色模式多条换乘线自动换行，未标颜色和长名称可读', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 130,
            child: MetroBadges(
              Stop(
                '1',
                '站',
                metroLines: [
                  MetroLine('地铁3号线', rgb: 0x113466),
                  MetroLine('市域机场快线'),
                  MetroLine('地铁2号线', rgb: 0xece115),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(t.widget<Text>(find.text('3号线')).style!.color, Colors.white);
    expect(
      t.getTopLeft(find.text('市域机场快线')).dy,
      greaterThan(t.getTopLeft(find.text('3号线')).dy),
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('首次手动授权后选择最近站，线路页匹配站序', (t) async {
    final model = await launch(t);
    expect(model.selected, isNull);
    await tap(t, find.text('使用定位'));
    expect(model.selected?.stop.name, '天慧路北');
    expect(model.prefs.getBool('autoLocate'), isTrue);
    await enter(t, '78A');
    expect(find.text('78A路'), findsOneWidget);
    await tap(t, find.text('78A路'));
    expect(find.text('在 天慧路北 等车'), findsOneWidget);
    expect(find.text('离我最近'), findsOneWidget);
    await tap(t, find.text('天慧路总站'));
    expect(find.text('在 天慧路总站 等车'), findsOneWidget);
    expect(
      t.getCenter(find.text('离我最近')).dy,
      closeTo(t.getCenter(find.text('天慧路北')).dy, 3),
    );
  });
  testWidgets('附近非默认站台按 platformId 查询线路，全站台页展示双侧并优先当前站台', (t) async {
    final model = await launch(t);
    final api = model.api as FakeApi;
    const p1 = Stop('022-2333', '易居庭苑', platformId: 'p1');
    const p2 = Stop('022-2333', '易居庭苑', platformId: 'p2');
    api.customNearby = const [NearbyStop(p2, 917)];
    api.customStation = (stationId, platformId) {
      if (platformId == 'p2') {
        return [
          Platform(p2, [(line: b, order: 8)]),
          const Platform(p1, []),
        ];
      }
      return [
        Platform(p1, [(line: a, order: 1)]),
        Platform(p2, [(line: b, order: 8)]),
      ];
    };
    await tap(t, find.text('使用定位'));
    expect(api.requestedPlatformId, 'p2');
    expect(find.text('易居庭苑'), findsOneWidget);
    expect(find.text('本站台暂无线路'), findsNothing);
    expect(find.textContaining('开往 天慧路总站'), findsOneWidget);
    await tap(t, find.text('查看全部站台和线路'));
    expect(api.requestedPlatformId, isNull);
    expect(find.text('站台 1'), findsOneWidget);
    expect(find.text('站台 2'), findsOneWidget);
    expect(
      t.getTopLeft(find.textContaining('开往 天慧路总站')).dy,
      lessThan(t.getTopLeft(find.textContaining('开往 天河北公交总站')).dy),
    );
  });
  testWidgets('单侧站台确实无线路时保留查看全部站台入口', (t) async {
    final model = await launch(t);
    final api = model.api as FakeApi;
    const p1 = Stop('022-2333', '易居庭苑', platformId: 'p1');
    const p2 = Stop('022-2333', '易居庭苑', platformId: 'p2');
    api.customNearby = const [NearbyStop(p2, 120)];
    api.customStation = (stationId, platformId) {
      if (platformId == 'p2') {
        return const [Platform(p2, []), Platform(p1, [])];
      }
      return [
        Platform(p1, [(line: a, order: 1)]),
        const Platform(p2, []),
      ];
    };
    await tap(t, find.text('使用定位'));
    expect(find.text('本站台暂无线路'), findsOneWidget);
    expect(find.text('查看全部站台和线路'), findsOneWidget);
    await tap(t, find.text('查看全部站台和线路'));
    expect(find.text('站台 1'), findsOneWidget);
    expect(find.textContaining('开往 天河北公交总站'), findsOneWidget);
  });
  testWidgets('拒绝定位仍可搜索', (t) async {
    final model = await launch(t, location: const TestLocation(denied: true));
    await tap(t, find.text('使用定位'));
    expect(find.textContaining('未获定位权限'), findsOneWidget);
    expect(model.selected, isNull);
    await enter(t, '78A');
    expect(find.text('78A路'), findsOneWidget);
  });

  testWidgets('更多线路可以进入详情', (t) async {
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('更多线路'));
    expect(find.text('78A路'), findsOneWidget);
    await tap(t, find.text('78A路'));
    expect(find.text('开往 天河北公交总站'), findsOneWidget);
  });
  testWidgets('重启后保留选中城市与收藏，历史按城市隔离', (t) async {
    final model = await launch(t);
    model.select(cities.last);
    model.toggle(a);
    model.record(b);
    final reloaded = TransitModel(FakeApi(), model.prefs, cities);
    expect(reloaded.city.id, '027');
    expect(reloaded.saved(a), isTrue);
    expect(reloaded.routes('recent').first.end, b.end);
    model.select(cities.first);
    expect(model.routes('recent'), isEmpty);
    await t.pumpAndSettle();
  });
  testWidgets('查线、点击站点、收藏、换向、历史与切换城市', (t) async {
    final model = await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(find.text('开往 天河北公交总站'), findsOneWidget);
    await tap(t, find.text('天慧路北'));
    expect(find.text('在 天慧路北 等车'), findsOneWidget);
    expect(find.textContaining('1分49秒'), findsNWidgets(2));
    await tap(t, find.byTooltip('收藏线路'));
    expect(model.saved(a), isTrue);
    await tap(t, find.byTooltip('换向'));
    expect(find.text('开往 天慧路总站'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await tap(t, find.text('最近'));
    expect(model.routes('recent'), hasLength(2));
    await tap(t, find.text('收藏'));
    expect(find.text('78A路'), findsOneWidget);
    await tap(t, find.text('广州'));
    await enter(t, 'bj');
    await tap(t, find.text('北京'));
    expect(model.city.id, '027');
    expect(model.saved(a), isFalse);
    model.select(cities.first);
    expect(model.saved(a), isTrue);
  });
  testWidgets('输入防抖、慢请求不覆盖新结果、站点反查', (t) async {
    final model = await launch(t);
    await t.enterText(find.byType(TextField).first, '慢');
    await t.pump(const Duration(milliseconds: 500));
    await enter(t, '天慧');
    (model.api as FakeApi).pending.complete(const SearchResult([], []));
    await t.pumpAndSettle();
    await tap(t, find.text('天慧路总站'));
    expect(find.text('78A路'), findsOneWidget);
    await tap(t, find.text('78A路'));
    expect(find.text('在 天慧路总站 等车'), findsOneWidget);
  });
  testWidgets('空结果、网络错误和重试', (t) async {
    final model = await launch(t);
    await enter(t, '无');
    expect(find.textContaining('没有匹配'), findsOneWidget);
    (model.api as FakeApi).fail = true;
    await enter(t, '78A');
    expect(find.text('网络异常'), findsOneWidget);
    (model.api as FakeApi).fail = false;
    await tap(t, find.text('重新加载'));
    expect(find.text('78A路'), findsOneWidget);
  });
  for (final size in [
    const Size(320, 650),
    const Size(812, 375),
    const Size(768, 1024),
  ]) {
    testWidgets('深色、大字及减少动态效果 $size', (t) async {
      await launch(t, size: size, scale: 2, brightness: Brightness.dark);
      expect(t.takeException(), isNull);
      await enter(t, '78A');
      await tap(t, find.text('78A路'));
      expect(t.takeException(), isNull);
    });
  }
}
