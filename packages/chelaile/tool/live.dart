import 'dart:convert';
import 'dart:io' show File;
import 'package:chelaile/chelaile.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main() async {
  final config = jsonDecode(File('../../secrets.json').readAsStringSync());
  final api = ChelaileClient(
    signKey: config['SIGN_KEY'],
    dataKey: config['DATA_KEY'],
  );
  try {
    final cities = await api.cities();
    check(cities.any((c) => c.id == '040' && c.name == '广州'), '城市编码异常');
    print(
      '城市列表 ${cities.length} 条，${cities.map((c) => c.province).toSet().length} 个省级分组',
    );
    for (final (id, key) in [
      ('040', '78A'),
      ('027', '1路'),
      ('006', '50路'),
      ('007', '1路'),
      ('034', '49路'),
    ]) {
      final city = cities.firstWhere((c) => c.id == id);
      final results = await api.search(id, key);
      final routes = results.lines
          .where((l) => l.label == key || l.name == key)
          .toList();
      check(routes.isNotEmpty, '${city.name} $key 无精确结果');
      check(uniqueRoutes(routes).length == 1, '${city.name} $key 搜索去重失败');
      final d = await api.detail(id, routes.first, targetOrder: 3);
      check(d.targetOrder == 3 && d.stops.length >= 3, '目标站不匹配');
      print(
        '${city.name} $key  ${routes.length} 个方向，${d.stops.length} 站，${d.vehicles.length} 辆，${d.arrivals.length} 条预测',
      );
      if (id == '040') {
        final back = await api.detail(
          id,
          d.alternatives.first,
          targetOrder: 12,
        );
        check(
          back.line.end == d.line.start && back.targetOrder == 12,
          '换向或目标站错误',
        );
        print('换向 ${back.line.end}  ${back.stops.length} 站');
      }
    }
    final tj = (await api.search('006', '663路区间')).lines;
    final route = tj.firstWhere((l) => l.start == '天山北路' && l.name == '663路区间');
    final detail = await api.detail('006', route);
    final first = detail.stops.first;
    check(
      first.metroLines.any((m) => m.number == '10号线' && m.rgb != null) &&
          first.metroLines.any((m) => m.number == '2号线' && m.rgb != null),
      '天津天山北路换乘信息缺失',
    );
    final platforms663 = await api.station('006', first.id);
    check(
      platforms663.any((p) => p.stop.metroLines.any((m) => m.number == '2号线')),
      '天津站台地铁数据缺失',
    );
    print(
      '天津 663路区间  ${first.name} ${first.metros.join("、")}，${platforms663.length} 个站台',
    );
    final special = (await api.search(
      '006',
      '519专线',
    )).lines.firstWhere((l) => l.name == '519路专线' && l.start == '北塘公交站');
    final path = await api.route('006', special.id);
    check(path.length > 2, '线路轨迹为空');
    print('天津 519路专线 道路轨迹 ${path.length} 个点，${path.first.system.name}');
    final board = await api.timetable('006', special);
    final fleet = await api.vehicles('006', special, targetOrder: 3);
    check(board.targetOrder == 1 && board.line.id == special.id, '发车方向或站序错误');
    print(
      '天津 519路专线  ${board.line.first}–${board.line.last}  ${board.originHistory.length} 天历史记录，${fleet.length} 辆车，跳过 ${board.itinerary.where((s) => s.skipped).map((s) => s.name).join("、")}',
    );
    final point = GeoPoint(23.186256, 113.418766);
    final local = await api.localCity(point);
    check(local.id == '040', '定位城市异常');
    final nearby = await api.nearby(local.id, point);
    check(
      nearby.first.stop.name == '天慧路总站' && nearby.first.meters < 50,
      '最近站点异常',
    );
    print(
      '坐标查询 ${local.name} ${nearby.first.stop.name} ${nearby.first.meters} 米，${nearby.length} 个站点',
    );
    final more = await api.moreLines('040', '1路');
    check(more.any((line) => line.name == '1') && more.length > 6, '分类搜索不完整');
    print('广州 1路分类搜索 ${more.length} 条方向记录');
    final stops = (await api.search('040', '天慧路总站')).stops;
    final platforms = await api.station('040', stops.first.id);
    check(
      platforms.any((p) => p.services.any((s) => s.line.name == '78A')) &&
          platforms.every((p) => p.services.isNotEmpty),
      '未找到完整站台途经线路',
    );
    print(
      '天慧路总站  ${platforms.length} 个站台，各 ${platforms.map((p) => p.services.length).join('/')} 条途经线路',
    );
    final tjStops = (await api.search('006', '易居庭苑')).stops;
    final tjAll = await api.station('006', tjStops.first.id);
    check(
      tjAll.length >= 2 && tjAll.every((p) => p.services.isNotEmpty),
      '天津易居庭苑双侧站台线路不完整',
    );
    final tjSecond = await api.station(
      '006',
      tjStops.first.id,
      platformId: tjAll.last.stop.platformId,
    );
    check(
      tjSecond.first.stop.platformId == tjAll.last.stop.platformId &&
          tjSecond.first.services.isNotEmpty,
      '天津易居庭苑指定站台查询失败',
    );
    print(
      '天津 易居庭苑  ${tjAll.length} 个站台，各 ${tjAll.map((p) => p.services.length).join('/')} 条途经线路',
    );
  } finally {
    api.close();
  }
}
