import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:chelaile/chelaile.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

const key = '0123456789abcdef0123456789abcdef';
const line = {
  'lineNo': '00782',
  'lineId': 'line-0',
  'name': '78A',
  'direction': 0,
  'startSn': '甲',
  'endSn': '乙',
};
const stop = {'sId': '001', 'sn': '甲', 'order': 1};
ChelaileClient fake(
  Future<http.Response> Function(http.Request) fn, {
  int timeout = 2000,
}) => ChelaileClient(
  signKey: key.substring(0, 24),
  dataKey: key,
  client: MockClient(fn),
  timeout: Duration(milliseconds: timeout),
);
http.Response reply(Object data, {String status = '00'}) => http.Response.bytes(
  utf8.encode(
    '**YGKJ${jsonEncode({
      'jsonr': {'status': status, 'data': data},
    })}YGKJ##',
  ),
  200,
);
String sealed(Object data, {bool damage = false}) {
  final nonce = Uint8List(12);
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      true,
      AEADParameters(KeyParameter(utf8.encode(key)), 128, nonce, Uint8List(0)),
    );
  final bytes = cipher.process(utf8.encode(jsonEncode(data)));
  if (damage) bytes.last ^= 1;
  return base64Encode([...nonce, ...bytes]);
}

void main() {
  test('深圳 M191 车辆标签、拥挤度及双层信息去重，不使用图标代码猜车型', () {
    final bus = Vehicle.fromJson({
      'order': 3,
      'busDesc': '双层',
      'busDescIcon': -1,
      'busDescList': ['双层', '无障碍', 'AED'],
      'busDescOnLine': '双层',
      'busTagList': [
        {'title': '不拥挤', 'imageUrlKey': '拥挤度_1', 'sort': 5},
        {'title': '无障碍', 'imageUrlKey': '无障碍'},
        {'title': '双层', 'imageUrlKey': '双层'},
        {'title': 'AED', 'imageUrlKey': 'AED'},
      ],
      'capacity': 1,
      'airStatus': '0',
      'acBus': 0,
    }, 2);
    expect(bus.features.deck, VehicleDeck.doubleDeck);
    expect(bus.features.labels, ['双层', '无障碍', 'AED', '不拥挤']);
    expect(bus.features.capacity, 1);
    expect(bus.features.descriptionIcon, -1);
  });
  test('单层、车款和其他服务标签保留；缺失和矛盾数据不推断层数', () {
    final v = VehicleFeatures.fromJson({
      'busDescOnLine': '单层车',
      'busTagList': [
        {'title': '行李'},
        '空调',
      ],
      'busModel': '示例型号',
    });
    expect(v.deck, VehicleDeck.single);
    expect(v.labels, ['单层', '行李', '空调', '示例型号']);
    expect(
      VehicleFeatures.fromJson({
        'busDescList': ['单层', '双层'],
      }).deck,
      VehicleDeck.unknown,
    );
    expect(
      VehicleFeatures.fromJson({
        'busTagList': [
          {'imageUrlKey': '双层'},
        ],
      }).deck,
      VehicleDeck.doubleDeck,
    );
    final unknown = VehicleFeatures.fromJson({
      'capacity': 1,
      'busDescIcon': 2,
      'busDescList': [],
      'busTagList': [
        null,
        {},
        4,
        {'title': '不拥挤'},
      ],
    });
    expect(unknown.deck, VehicleDeck.unknown);
    expect(unknown.labels, ['不拥挤']);
    expect(Vehicle.fromJson({'order': 2}, 1).features.labels, isEmpty);
  });

  test('上海区间进度独立于乘客所选站的距离，车辆列表也可计算', () {
    final target = Stop.fromJson({...stop, 'distanceToSp': 1550});
    expect(target.segmentMeters, 1550);
    for (final meters in [-1, 5792]) {
      final bus = Vehicle.fromJson({
        'order': 2,
        'state': 0,
        'distanceToWaitStn': meters,
        'distanceToSc': 789,
        'distToBeforeStopForTimePredict': 760.92545,
      }, 7);
      expect(bus.segmentProgress(), closeTo(.491, .001));
      expect(bus.meters, meters < 0 ? null : meters);
    }
  });
  test('区间缺失字段、停车和非法距离', () {
    Vehicle read(Map<String, dynamic> fields) =>
        Vehicle.fromJson({'order': 7, ...fields}, null);
    expect(read({'state': 1, 'distanceToSc': 3}).segmentProgress(), 1);
    expect(
      read({'distanceToSc': '240'}).segmentProgress(segmentMeters: 374),
      closeTo(.358, .001),
    );
    expect(
      read({
        'distToBeforeStopForTimePredict': 150,
      }).segmentProgress(segmentMeters: 600),
      .25,
    );
    expect(
      read({
        'distToBeforeStopForTimePredict': 'NaN',
        'distanceToSc': -1,
      }).segmentProgress(segmentMeters: 600),
      isNull,
    );
    expect(
      read({'distanceToSc': 1234}).segmentProgress(segmentMeters: 100),
      isNull,
    );
    expect(read({}).segmentProgress(), isNull);
  });

  test('线路道路轨迹保留 WGS 顺序和坐标，拒绝错向', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/line!lineRoute.action');
      return reply({
        'line': {'lineId': 'tj'},
        'gpstype': 'wgs',
        'route': [
          {'lng': 117.713582, 'lat': 39.103199},
          {'lng': 0, 'lat': 0},
          {'lng': 117.674147, 'lat': 38.99328},
        ],
      });
    });
    final points = await api.route('006', 'tj');
    expect(points, hasLength(2));
    expect(points.first.system, CoordinateSystem.wgs);
    expect(points.last.latitude, 38.99328);
    await expectLater(api.route('006', 'wrong'), throwsA(isA<BusException>()));
    api.close();
  });

  test('选择当前方向的首站，保留日期与高峰标签，过滤空日期、非首站记录', () async {
    final api = fake((r) async {
      expect(r.url.queryParameters['lineId'], 'line-0');
      expect(r.url.queryParameters['timetableType'], '0');
      final order = int.parse(r.url.queryParameters['targetOrder']!);
      return reply({
        'modules': [
          {
            'type': 1,
            'data': {
              'line': line,
              'targetOrder': order,
              'stations': [
                stop,
                {...stop, 'order': 2, 'sn': '乙'},
              ],
            },
          },
          {
            'type': 20,
            'layout': 'historyArrivalTime',
            'data': {
              'stationName': '甲',
              'days': [
                {'date': '20261221', 'segments': []},
                {
                  'date': '20261220',
                  'segments': [
                    {
                      'tag': 'morning_peak',
                      'fTime': '06:00',
                      'eTime': '10:00',
                      'times': ['07:00', '08:02', 'bad'],
                    },
                    {
                      'tag': 'evening_peak',
                      'times': ['16:20', '17:45'],
                    },
                  ],
                },
              ],
            },
          },
        ],
      });
    });
    final d = await api.timetable('006', BusLine.fromJson(line));
    expect(d.originHistory.single.date, '20261220');
    expect(d.originHistory.single.bands.first.times, ['07:00', '08:02']);
    expect(d.originHistory.single.bands.last.tag, 'evening_peak');
    expect(
      (await api.detail(
        '006',
        BusLine.fromJson(line),
        targetOrder: 2,
      )).originHistory,
      isEmpty,
    );
    api.close();
  });
  test('不停靠站保留在沿途列表，不成为可选上车站或改变正常站序', () {
    final d = LineDetail.fromJson({
      'modules': [
        {
          'type': 1,
          'data': {
            'line': line,
            'stations': [
              stop,
              {
                'sId': 'skip',
                'sn': '天润公寓',
                'order': 999,
                'specialLabel': '该站不停靠',
                'specialType': 2,
                'fakeDesc': '车辆暂不停靠',
              },
              {...stop, 'sn': '约翰迪尔', 'order': 2},
            ],
          },
        },
      ],
    });
    expect(d.stops.map((s) => s.order), [1, 2]);
    expect(d.itinerary[1].skipped, isTrue);
    expect(d.itinerary[1].skipReason, '车辆暂不停靠');
    expect(d.itinerary[1].order, isNull);
  });
  test('车辆列表保留全部可见车辆，目标站匹配后才返回米数和秒数', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/line!busList.action');
      expect(r.url.queryParameters['needPassedBus'], '1');
      return reply({
        'targetOrder': 12,
        'line': line,
        'buses': [
          {
            'order': 7,
            'distanceToWaitStn': 4734,
            'travels': [
              {'order': 12, 'travelTime': 605},
            ],
          },
          {
            'order': 7,
            'distanceToWaitStn': 4850,
            'travels': [
              {'order': 12, 'travelTime': 615},
            ],
          },
          {'order': 17, 'distanceToWaitStn': -1, 'travels': []},
        ],
      });
    });
    final fleet = await api.vehicles(
      '006',
      BusLine.fromJson(line),
      targetOrder: 12,
    );
    expect(fleet, hasLength(3));
    expect(fleet.first.seconds, 605);
    expect(fleet.first.meters, 4734);
    expect(fleet.first.stopsAway, 5);
    expect(fleet.last.meters, isNull);
    expect(fleet.last.seconds, isNull);
    expect(
      (await api.vehicles(
        '006',
        BusLine.fromJson(line),
        targetOrder: 2,
      )).first.meters,
      isNull,
    );
    api.close();
  });
  test('专线简称无结果时补全路字', () async {
    final api = fake(
      (r) async => reply({
        'result': {
          'lines': [if (r.url.queryParameters['key'] == '519路专线') line],
        },
      }),
    );
    expect((await api.search('006', '519专线')).lines, hasLength(1));
    api.close();
  });
  test('站点解析优先采用 WGS 坐标，忽略空值和异常坐标', () {
    final point = Stop.fromJson({
      ...stop,
      'wgsLat': 39.15,
      'wgsLng': '117.28',
      'lat': 39.11,
      'lng': 117.31,
    }).position!;
    expect(point.system, CoordinateSystem.wgs);
    expect(point.latitude, 39.15);
    expect(point.longitude, 117.28);
    expect(
      Stop.fromJson({...stop, 'lat': 39.11, 'lng': 117.31}).position?.system,
      CoordinateSystem.gcj,
    );
    for (final lat in [null, 'NaN', 100, 0]) {
      expect(Stop.fromJson({...stop, 'lat': lat, 'lng': 0}).position, isNull);
    }
  });
  test('天津 663 路区间站序和站台保留线路编号、全称与颜色', () async {
    final start = {
      ...stop,
      'sn': '天山北路',
      'metros': [
        {
          'lineId': '1360',
          'lineNo': '10号线',
          'fullName': '地铁10号线',
          'color': '185,207,10',
        },
        {
          'lineId': '1034',
          'lineNo': '2号线',
          'fullName': '地铁2号线',
          'color': '236,225,21',
        },
      ],
    };
    final api = fake(
      (r) async => r.url.path.contains('stop!')
          ? reply({
              'stationList': [start],
            })
          : reply({
              'modules': [
                {
                  'type': 1,
                  'data': {
                    'line': line,
                    'stations': [
                      start,
                      {...stop, 'sn': '天津八中', 'order': 2, 'metros': []},
                    ],
                  },
                },
              ],
            }),
    );
    final detail = await api.detail('006', BusLine.fromJson(line));
    final platform = (await api.station('006', '001')).single;
    for (final s in [detail.stops.first, platform.stop]) {
      expect(s.metros, ['地铁10号线', '地铁2号线']);
      expect(s.metroLines.first.id, '1360');
      expect(s.metroLines.first.label, '10号线');
      expect(s.metroLines.map((m) => m.rgb), [0xb9cf0a, 0xece115]);
    }
    expect(detail.stops.last.metroLines, isEmpty);
    api.close();
  });
  test('缺少颜色和格式异常时仍保留换乘名称，同一线路不重复', () {
    final s = Stop.fromJson({
      ...stop,
      'metros': [
        {'fullName': '地铁2号线', 'color': '-1,200,300'},
        {'lineNo': '2号线'},
        {'lineNo': '机场线', 'color': '#0C5599'},
        {'color': '1,2,3'},
        null,
      ],
    });
    expect(s.metroLines.map((m) => m.label), ['2号线', '机场线']);
    expect(s.metroLines.map((m) => m.rgb), [null, 0x0c5599]);
    expect(
      const Stop('a', '站', metros: ['地铁3号线']).metroLines.single.label,
      '3号线',
    );
  });
  test('临时非 JSON 响应重试一次，业务错误和认证失败不重试', () async {
    var calls = 0;
    final api = fake((r) async {
      calls++;
      return switch (calls) {
        1 => http.Response('', 200),
        2 => reply({
          'result': {
            'lines': [line],
          },
        }),
        3 => reply({}, status: '08'),
        _ => reply({'encryptResult': sealed({}, damage: true)}),
      };
    });
    expect((await api.search('040', '78A')).lines, hasLength(1));
    expect(calls, 2);
    await expectLater(api.cities(), throwsA(isA<BusException>()));
    expect(calls, 3);
    await expectLater(api.cities(), throwsA(isA<BusException>()));
    expect(calls, 4);
  });
  test('上下行合并，线路同名但编号不同的支线不合并', () {
    final rows = [
      BusLine.fromJson(line),
      BusLine.fromJson({...line, 'direction': 1, 'lineId': 'line-1'}),
      BusLine.fromJson({...line, 'lineNo': '00783'}),
    ];
    expect(uniqueRoutes(rows).map((l) => l.number), ['00782', '00783']);
  });
  test('定位城市使用 WGS，保留城市编号', () async {
    final api = fake((r) async {
      expect(r.url.path, '/goocity/city/localCity');
      expect(r.url.queryParameters['gpstype'], 'wgs');
      expect(r.url.queryParameters['lat'], '23.186256');
      return reply({
        'localCity': {'cityId': '040', 'cityName': '广州', 'cityProvince': '广东'},
      });
    });
    expect((await api.localCity(GeoPoint(23.186256, 113.418766))).id, '040');
    expect(() => GeoPoint(100, 0), throwsArgumentError);
  });
  test('高德坐标透传 GCJ，附近站去重且保留最近站台', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/stop!encryptedNearPhysicalStns.action');
      expect(r.url.queryParameters['mapGpsType'], 'gcj');
      expect(r.url.queryParameters['gpstype'], 'gcj');
      return reply({
        'nearStations': [
          {...stop, 'distance': -1},
          {...stop, 'distance': 42, 'physicalStId': 'far'},
          {...stop, 'sId': '002', 'distance': 14},
          {...stop, 'distance': 0, 'physicalStId': 'near'},
        ],
      });
    });
    final results = await api.nearby(
      '040',
      GeoPoint(23, 113, system: CoordinateSystem.gcj),
    );
    expect(results.map((e) => e.meters), [0, 14]);
    expect(results.first.stop.platformId, 'near');
  });

  test('分类搜索即使返回计数为 0 也解析实际线路', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/query!encryptedSearchMore.action');
      expect(r.url.queryParameters['key'], '1路');
      return reply({
        'result': {
          'lineCount': 0,
          'lines': [line],
        },
      });
    });
    expect((await api.moreLines('040', '1路')).single.number, '00782');
  });
  test('城市保留前导零和省份，按拼音查找', () async {
    final api = fake((r) async {
      expect(r.url.path, '/goocity/city/moreCities');
      expect(r.url.scheme, 'https');
      expect(r.url.queryParameters['userId'], 'unknown');
      expect(base64Decode(r.url.queryParameters['sign']!), hasLength(16));
      return reply({
        'cities': [
          {
            'cityId': '007',
            'cityName': '成都',
            'pinyin': 'ChengDu',
            'cityProvince': '四川省',
          },
        ],
      });
    });
    final city = (await api.cities()).single;
    expect(city.id, '007');
    expect(city.province, '四川');
    expect(city.matches('cd'), isTrue);
  });
  test('加密搜索、中文参数、站点与空输入', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/query!encryptedNSearch.action');
      expect(r.url.queryParameters['key'], '天慧路 + 1');
      expect(r.url.queryParameters['cityId'], '040');
      return reply({
        'encryptResult': sealed({
          'result': {
            'lines': [line],
            'stations': [stop],
          },
        }),
      });
    });
    expect((await api.search('040', ' ')).lines, isEmpty);
    final data = await api.search('040', ' 天慧路 + 1 ');
    expect(data.lines.single.number, '00782');
    expect(data.stops.single.id, '001');
  });
  test('站点详情保留方向和上车站序', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/stop!encryptedPhyStnDetail.action');
      expect(r.url.queryParameters['stationId'], '001');
      return reply({
        'stationList': [
          {
            ...stop,
            'lines': [
              {'line': line, 'targetStation': stop},
            ],
          },
        ],
      });
    });
    final service = (await api.station('040', '001')).single.services.single;
    expect(service.order, 1);
    expect(service.line.direction, 0);
  });
  test('指定站台传递 physicalStId，失效时回退站点查询；全站台自动补全占位线路', () async {
    final other = {
      ...line,
      'lineId': 'line-1',
      'direction': 1,
      'startSn': '乙',
      'endSn': '甲',
    };
    final stub = {'lineId': '', 'lineNo': '', 'name': '78A'};
    final seen = <String?>[];
    final api = fake((r) async {
      expect(r.url.path, '/bus/stop!encryptedPhyStnDetail.action');
      final pid = r.url.queryParameters['physicalStId'];
      seen.add(pid);
      if (pid == 'stale') return reply({}, status: '10003');
      if (pid == 'broken') return reply({}, status: '10003');
      if (pid == 'p2') {
        return reply({
          'stationList': [
            {
              ...stop,
              'physicalStId': 'p2',
              'lines': [
                {
                  'line': other,
                  'targetStation': {...stop, 'order': 8},
                },
              ],
            },
            {
              ...stop,
              'physicalStId': 'p1',
              'lines': [
                {'line': stub},
              ],
            },
          ],
        });
      }
      return reply({
        'stationList': [
          {
            ...stop,
            'physicalStId': 'p1',
            'lines': [
              {'line': line, 'targetStation': stop},
            ],
          },
          {
            ...stop,
            'physicalStId': 'p2',
            'lines': [
              {'line': stub},
            ],
          },
          {
            ...stop,
            'physicalStId': 'broken',
            'lines': [
              {'line': stub},
            ],
          },
        ],
      });
    });
    final targeted = await api.station('006', '001', platformId: 'p2');
    expect(seen, ['p2']);
    expect(targeted.first.stop.platformId, 'p2');
    expect(targeted.first.services.single.line.id, 'line-1');
    expect(targeted.first.services.single.order, 8);

    seen.clear();
    final fallback = await api.station('006', '001', platformId: 'stale');
    expect(seen, ['stale', null]);
    expect(fallback.first.services.single.line.id, 'line-0');

    seen.clear();
    final all = await api.station('006', '001');
    expect(seen, [null, 'p2', 'broken']);
    expect(all[0].services.single.line.id, 'line-0');
    expect(all[1].services.single.line.id, 'line-1');
    expect(all[2].services, isEmpty);
    api.close();

    var httpCalls = 0;
    final failing = fake((r) async {
      httpCalls++;
      return http.Response('', 500);
    });
    await expectLater(
      failing.station('006', '001', platformId: 'p2'),
      throwsA(isA<BusException>()),
    );
    expect(httpCalls, 1);
    failing.close();
  });
  test('详情只取线路模块，过滤特殊站、隐藏车与其他站预测', () async {
    final api = fake((r) async {
      expect(r.url.path, '/bus/line!encNLineDetail.action');
      expect(r.url.queryParameters['targetOrder'], '1');
      expect(r.url.queryParameters['lineId'], 'line-0');
      return reply({
        'modules': [
          {'type': 3},
          {
            'type': 1,
            'data': {
              'line': line,
              'otherlines': [
                {'lineId': 'line-1', 'endSn': '甲'},
              ],
              'stations': [
                stop,
                {...stop, 'order': 999},
              ],
              'targetOrder': 1,
              'buses': [
                {
                  'order': 1,
                  'travels': [
                    {'order': 2, 'travelTime': 2},
                    {'order': 1, 'travelTime': 87},
                  ],
                },
                {'order': 1, 'render': false},
              ],
            },
          },
        ],
      });
    });
    final d = await api.detail('040', BusLine.fromJson(line), targetOrder: 1);
    expect(d.stops, hasLength(1));
    expect(d.vehicles, hasLength(1));
    expect(d.arrivals, [87]);
    expect(d.alternatives.single.id, 'line-1');
  });
  test('不显示服务端返回的相反方向', () async {
    final api = fake(
      (r) async => reply({
        'modules': [
          {
            'type': 1,
            'data': {
              'line': line,
              'stations': [stop],
            },
          },
        ],
      }),
    );
    await expectLater(
      api.detail('040', BusLine.fromJson({...line, 'direction': 1})),
      throwsA(isA<BusException>()),
    );
  });
  test('业务失败、异常格式、损坏的认证标签、超时和重定向', () async {
    for (final response in [
      reply({}, status: '08'),
      reply({}),
      reply({'encryptResult': sealed({}, damage: true)}),
      http.Response('not-json', 200),
      http.Response('', 302),
    ]) {
      await expectLater(
        fake((r) async => response).cities(),
        throwsA(isA<BusException>()),
      );
    }
    await expectLater(
      fake((r) => Completer<http.Response>().future, timeout: 10).cities(),
      throwsA(isA<BusException>()),
    );
  });
}
