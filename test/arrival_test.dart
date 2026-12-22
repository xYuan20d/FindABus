import 'package:chelaile/chelaile.dart';
import 'package:findabus/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'widget_test.dart' show launch, enter, tap, a, stops;

void main() {
  LineDetail report(List<Vehicle> fleet) =>
      LineDetail(a, stops, fleet, targetOrder: 2);
  const near = Vehicle(2, '', id: 'bus', seconds: 42, meters: 180);
  const other = Vehicle(1, '', id: 'later', seconds: 270, meters: 960);
  test('临近时距离缺失不跳到下一辆，不清空进度，恢复后原车到站', () {
    final tracker = ArrivalTracker(2, '2');
    final first = tracker.update(
      report([const Vehicle(1, '', id: 'bus', seconds: 150, meters: 600)]),
    );
    expect(first['progress'], 0);
    final approaching = tracker.update(report([other, near]));
    expect(approaching['progress'], 70);
    final missing = tracker.update(
      report([
        other,
        Vehicle.fromJson({
          'order': 2,
          'busId': 'bus',
          'distanceToWaitStn': -1,
        }, 2),
      ]),
    );
    expect(missing['state'], 'confirming');
    expect(missing['progress'], 70);
    expect(missing.containsKey('meters'), isFalse);
    expect(missing.containsKey('seconds'), isFalse);
    final done = tracker.update(
      report([other, const Vehicle(2, '', id: 'bus', seconds: 0)]),
    );
    expect(done['state'], 'arrived');
    expect(done['progress'], 100);
  });
  test('过站只认原车新数据，长时间丢失不能报已到站', () {
    final tracker = ArrivalTracker(2, '2');
    tracker.update(report([near]));
    expect(
      tracker.update(
        report([const Vehicle(3, '', id: 'bus', syncSeconds: 180)]),
      )['state'],
      'confirming',
    );
    expect(
      tracker.update(report([const Vehicle(3, '', id: 'bus'), other]))['state'],
      'passed',
    );
    final lost = ArrivalTracker(2, '2');
    lost.update(report([near]));
    for (var i = 0; i < 5; i++) {
      expect(lost.update(report([other]))['state'], 'confirming');
    }
    expect(lost.update(report([other]))['state'], 'lost');
  });
  test('无距离时可根据 ETA 更新，估时回跳不倒退，目标错位不报到站', () {
    final tracker = ArrivalTracker(2, '2');
    Map<String, Object> eta(int sec) =>
        tracker.update(report([Vehicle(2, '', id: 'bus', seconds: sec)]));
    expect(eta(120)['progress'], 0);
    expect(eta(60)['progress'], 50);
    expect(eta(75)['progress'], 50);
    expect(
      tracker.update(
        LineDetail(a, stops, [
          const Vehicle(3, '', id: 'bus', seconds: 0),
        ], targetOrder: 3),
      )['state'],
      'missing',
    );
    expect(eta(0)['state'], 'arrived');
  });

  test('只跟踪本方向、所选站的有效最近车辆，区分预警与到站', () {
    Map<String, Object> status(
      List<Vehicle> buses, {
      int? target = 2,
      String id = '2',
    }) => arrivalSnapshot(
      LineDetail(a, stops, buses, targetOrder: target),
      2,
      id,
    );
    expect(status([])['state'], 'waiting');
    expect(status([], id: 'skip')['state'], 'unavailable');
    const nearest = Vehicle(
      1,
      '',
      id: 'first',
      seconds: 59,
      stopsAway: 1,
      meters: 330,
    );
    expect(status([nearest], target: 1)['state'], 'waiting');
    final s = status([
      const Vehicle(3, '', seconds: 0),
      const Vehicle(1, '', seconds: 4, syncSeconds: 211),
      const Vehicle(1, '', seconds: 205),
      nearest,
    ]);
    expect(s['state'], 'near');
    expect(s['seconds'], 59);
    expect(s['stops'], 1);
    expect(s['meters'], 330);
    expect(
      status([const Vehicle(1, '', seconds: 100, meters: 110)])['state'],
      'near',
    );
    expect(
      status([const Vehicle(2, '', seconds: 0, meters: 0)])['state'],
      'arrived',
    );
    expect(status([const Vehicle(1, '', seconds: 129)])['state'], 'tracking');
    expect(status([const Vehicle(2, '', meters: 710)])['state'], 'tracking');
  });

  testWidgets('长按诊断区分系统允许和本条已提升，不取消现有提醒', (t) async {
    const channel = MethodChannel('cn.findabus/arrival');
    final messenger = t.binding.defaultBinaryMessenger;
    var allowed = false, promoted = false, unrestricted = false;
    var batteryCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'current') return null;
      if (call.method == 'battery') {
        batteryCalls++;
        unrestricted = true;
        return null;
      }
      if (call.method == 'diagnostics') {
        return {
          'model': 'OPPO 测试设备',
          'sdk': 36,
          'active': true,
          'notifications': true,
          'channel': 2,
          'requested': true,
          'eligible': true,
          'allowed': allowed,
          'promoted': promoted,
          'unrestricted': unrestricted,
        };
      }
      fail('unexpected: ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    await tap(t, find.text('天慧路北'));
    await t.longPress(find.byIcon(Icons.notifications_none_rounded));
    await t.pumpAndSettle();
    expect(find.textContaining('系统当前不允许提升'), findsOneWidget);
    expect(find.text('后台运行不受限'), findsOneWidget);
    expect(find.text('允许无限制后台运行'), findsOneWidget);
    await tap(t, find.text('允许无限制后台运行'));
    expect(batteryCalls, 1);
    allowed = true;
    await tap(t, find.byTooltip('刷新状态'));
    expect(find.textContaining('暂未提升'), findsOneWidget);
    expect(find.text('电池与后台设置'), findsOneWidget);
    promoted = true;
    await tap(t, find.byTooltip('刷新状态'));
    expect(find.textContaining('Android 已提升'), findsOneWidget);
  });
  testWidgets('铃铛在等车文字后，能开启、按站区分和取消提醒', (t) async {
    const channel = MethodChannel('cn.findabus/arrival');
    String? active;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'current') return active;
      if (call.method == 'stop') {
        active = null;
        return null;
      }
      if (call.method == 'start') {
        expect(call.arguments['station'], '天慧路北');
        expect(call.arguments['payload'], contains('"order":2'));
        active = call.arguments['id'] as String;
        return 'started';
      }
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await launch(t);
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    expect(find.byTooltip('开启到站提醒'), findsNothing);
    await tap(t, find.text('天慧路北'));
    final text = find.text('在 天慧路北 等车');
    final bell = find.byIcon(Icons.notifications_none_rounded);
    expect(t.getCenter(bell).dx, greaterThan(t.getTopRight(text).dx));
    await tap(t, bell);
    expect(active, isNotNull);
    expect(find.byTooltip('取消到站提醒'), findsOneWidget);
    final reminderBadge = find.byKey(const ValueKey('stop-reminder-2'));
    expect(reminderBadge, findsOneWidget);
    expect(
      find.descendant(of: reminderBadge, matching: find.text('等车')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: reminderBadge,
        matching: find.byIcon(Icons.notifications_active_rounded),
      ),
      findsOneWidget,
    );
    await tap(t, find.text('天慧路总站'));
    expect(find.byTooltip('开启到站提醒'), findsOneWidget);
    expect(reminderBadge, findsOneWidget);
    await tap(t, find.text('天慧路北'));
    await tap(t, find.byTooltip('取消到站提醒'));
    expect(active, isNull);
    expect(reminderBadge, findsNothing);
  });

  testWidgets('同站同时有离我最近与提醒铃铛时，铃铛排在离我最近后面且不重叠', (t) async {
    const channel = MethodChannel('cn.findabus/arrival');
    String? active;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'current') return active;
      if (call.method == 'stop') {
        active = null;
        return null;
      }
      if (call.method == 'start') {
        active = call.arguments['id'] as String;
        return 'started';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await launch(t);
    await tap(t, find.text('使用定位'));
    await enter(t, '78A');
    await tap(t, find.text('78A路'));
    await tap(t, find.byIcon(Icons.notifications_none_rounded));
    final nearestBadge = find.byKey(const ValueKey('stop-nearest-2'));
    final reminderBadge = find.byKey(const ValueKey('stop-reminder-2'));
    expect(nearestBadge, findsOneWidget);
    expect(reminderBadge, findsOneWidget);
    final nearestRect = t.getRect(nearestBadge);
    final reminderRect = t.getRect(reminderBadge);
    expect(nearestRect.overlaps(reminderRect), isFalse);
    expect(
      reminderRect.left >= nearestRect.right ||
          reminderRect.top >= nearestRect.bottom,
      isTrue,
    );
  });
}
