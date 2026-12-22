# chelaile

独立纯 Dart 查询客户端，可在 Dart CLI、服务端和 Flutter 工程中使用。业务参数和返回值按车来了 7.7.1 文档与实测结果整理。

在应用根目录的 pubspec 中声明本地依赖，路径相对于该 pubspec。

```yaml
dependencies:
  chelaile:
    path: packages/chelaile
```

## 示例

在项目根目录运行时可从本机配置文件读取参数。下面的代码不依赖 Flutter。

```dart
import 'dart:convert';
import 'dart:io' show File;
import 'package:chelaile/chelaile.dart';

Future<void> main() async {
  final config = jsonDecode(await File('secrets.json').readAsString());
  final api = ChelaileClient(
    signKey: config['SIGN_KEY'],
    dataKey: config['DATA_KEY'],
  );
  try {
    final city = (await api.cities()).firstWhere((c) => c.name == '广州');
    final results = await api.search(city.id, '78A');
    for (final route in results.lines) {
      print('${route.label}  ${route.start} → ${route.end}');
    }
    if (results.lines.isEmpty) return;
    final detail = await api.detail(city.id, results.lines.first, targetOrder: 3);
    print('沿途站点 ${detail.stops.map((s) => s.name).join(" → ")}');
    print('预计到站秒数 ${detail.arrivals}');
  } on BusException catch (error) {
    print(error);
  } finally {
    api.close();
  }
}
```

| 方法 | GET 路径 | 返回 |
| --- | --- | --- |
| cities | /goocity/city/moreCities | 城市编码、名称、省份、拼音、热门标记 |
| localCity | /goocity/city/localCity | 根据坐标查询城市 |
| nearby | /bus/stop!encryptedNearPhysicalStns.action | 按距离排序，保留同一站点最近站台 |
| search | /bus/query!encryptedNSearch.action | 匹配线路及站点 |
| moreLines | /bus/query!encryptedSearchMore.action | 分类搜索的方向列表 |
| station | /bus/stop!encryptedPhyStnDetail.action | 站台、途经线路与上车站序；可指定站台编号或补全全部站台 |
| route | /bus/line!lineRoute.action | 当前方向道路轨迹及坐标系 |
| vehicles | /bus/line!busList.action | 含已过站车辆的全线位置及可用预测 |
| detail | /bus/line!encNLineDetail.action | 方向、站序、首末班、票价、车辆、预测 |

GeoPoint 默认使用 WGS 坐标。接入高德等返回 GCJ-02 的定位源时，使用 `GeoPoint(lat, lng, system: CoordinateSystem.gcj)`。nearby 保留服务端距离和实际站台编号。系统权限和定位来源由调用方控制。

`uniqueRoutes(results.lines)` 与 `uniqueRoutes(await api.moreLines(city.id, keyword))` 按编号加线路名称合并方向，客户端底层保留服务端返回的方向列表。城市编码和线路编号是字符串，保留前导零。将搜索结果中的 BusLine 直接传给 detail。换向时使用 alternatives 中的线路，重新选择站点。targetOrder 使用 Stop.order，不能直接用列表下标。LineDetail.stops 只含可上车站点。LineDetail.itinerary 还包含标记为不停靠的特殊站，保留原位置并提供 skipReason。

### 车型与车辆标签

`detail` 和 `vehicles` 返回的每辆车都提供 `Vehicle.features`。`deck` 区分 `VehicleDeck.single`、`VehicleDeck.doubleDeck` 和 `VehicleDeck.unknown`。只有明确的文字标签才判定层数，冲突或缺失时为 unknown。`labels` 是合并去重后的乘客可读标签。

深圳 M191 的一辆车在 `busDescList` 中返回“双层、无障碍、AED”，同时在 `busTagList[].title` 中给出“不拥挤”。解析器也兼容 `busDesc`、`busDescOnLine`，并为可选文字字段 `busType`、`busModel` 留出支持。实测未获得厂商型号。原始数字编码 `capacity`、`airStatus`、`acBus`、`busDescIcon`（对应 `descriptionIcon`）保留在 features，未按数值猜测车型。

### 车辆站间位置

`Vehicle.order` 为接口所报站序。使用 `bus.segmentProgress(segmentMeters: stop.segmentMeters)` 获取朝该站行驶的区间进度，范围为 0 到 1。数据不足时返回 null。接口提供 `distToBeforeStopForTimePredict` 和 `distanceToSc` 时，分别对应 `fromPreviousMeters` 和 `toNextMeters`。只有单侧距离时使用对应站点的 `distanceToSp` 补充。车辆停站时返回 1。`Vehicle.meters` 仍表示距乘客指定站的距离，保留原语义。

### 地铁换乘字段

线路详情读取 `modules[type=1].data.stations[].metros`，站台详情读取 `stationList[].metros`。通过 `Stop.metroLines` 可遍历每个换乘标识。MetroLine 的 id、number、fullName、rgb 分别来自 lineId、lineNo、fullName、color。rgb 为 24 位整数，缺失或无效时为 null。label 为适合显示的短名称。原有 `Stop.metros` 仍返回名称列表。

例如，天津 663 路区间往东丽湖公交站，天山北路站的两个颜色分别为 10 号线 `0xB9CF0A` 和 2 号线 `0xECE115`。不同方向和站台独立处理，不根据站名推断地铁线路。综合搜索有时只返回站点基本信息，可通过 station 获取对应站台的换乘数据。

timetable 固定查询起点，originHistory 取当前方向 historyArrivalTime 的分时记录，保留日期和时段标签。车辆列表本身没有逐班计划时刻。

车辆位置从 Vehicle.position 获取。线路轨迹按返回的 gpstype 解析，站点优先使用 wgsLat 与 wgsLng。车辆未指定坐标系时按 WGS 处理，已用北京夜 1 路和上海 316 路对照道路轨迹。地图图层统一转为 GCJ-02。arrivals 仅包含匹配目标站的非负预计秒数，缺少预测时返回空列表。计数可能与实际列表数量不同，尤其上下行分别返回时。

客户端单次请求默认超时 15 秒，外层 JSON 解析失败时延迟 350 毫秒重试一次，校验 HTTPS 证书和响应认证标签。错误以 BusException 返回，不记录完整 URL 或密钥。调用 close 会释放 HTTP 客户端，包括构造时注入的客户端。运行单元测试使用 dart test，在线核验使用 dart run tool/live.dart。
