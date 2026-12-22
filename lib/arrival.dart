part of 'main.dart';

const _alerts = MethodChannel('cn.findabus/arrival');
const _worker = MethodChannel('cn.findabus/arrival-worker');
final _currentReminder = ValueNotifier<String?>(null);

typedef LineReminder = ({String stopId, int order, bool alight});

LineReminder? parseLineReminder(String cityId, String lineKey, String? raw) {
  if (raw == null) return null;
  try {
    final data = jsonDecode(raw);
    if (data is List &&
        (data.length == 4 || (data.length == 6 && data[4] == 'alight')) &&
        data[0] == cityId &&
        data[1] == lineKey &&
        data[2] is String &&
        data[3] is int) {
      return (
        stopId: data[2] as String,
        order: data[3] as int,
        alight: data.length == 6,
      );
    }
  } on FormatException {
    // Ignore malformed reminder IDs.
  }
  return null;
}

void showLiveStatus(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _LiveStatusSheet(),
  );
}

/// Only use a prediction for the same stop and direction. Do not infer
/// arrival by letting a stale countdown reach zero.
Map<String, Object> arrivalSnapshot(
  LineDetail d,
  int order,
  String stopId, {
  String watched = '',
}) {
  final target = d.stops
      .where((s) => s.order == order && s.id == stopId)
      .firstOrNull;
  if (target == null) return {'state': 'unavailable', 'text': '站序已变更或本站不停靠'};
  if (d.targetOrder != order) return {'state': 'waiting', 'text': '正在核对上车站'};
  final fresh = d.vehicles.where(
    (v) =>
        v.order > 0 &&
        (v.syncSeconds ?? 0) <= 120 &&
        (watched.isEmpty || v.id == watched),
  );
  if (watched.isNotEmpty && fresh.any((v) => v.order > order)) {
    return {'state': 'passed', 'text': '车辆已驶离本站'};
  }
  final approaching =
      fresh
          .where(
            (v) =>
                ((v.seconds ?? -1) >= 0 || (v.meters ?? -1) >= 0) &&
                v.order <= order,
          )
          .toList()
        ..sort((a, b) {
          // A confirmed stop takes priority over a later bus with an ETA.
          int rank(Vehicle v) =>
              v.order == order && (v.seconds == 0 || v.meters == 0) ? 0 : 1;
          if (rank(a) != rank(b)) return rank(a).compareTo(rank(b));
          final time = (a.seconds ?? 0x7fffffff).compareTo(
            b.seconds ?? 0x7fffffff,
          );
          if (time != 0) return time;
          return (a.meters ?? 0x7fffffff).compareTo(b.meters ?? 0x7fffffff);
        });
  if (approaching.isEmpty) {
    return {
      'state': 'waiting',
      'text': d.line.description.isEmpty ? '等待车辆上报' : d.line.description,
    };
  }
  final bus = approaching.first;
  final sec = (bus.seconds ?? -1) >= 0 ? bus.seconds : null;
  final meters = (bus.meters ?? -1) >= 0 ? bus.meters : null;
  final arrived = bus.order == order && (sec == 0 || meters == 0);
  final near = (sec != null && sec <= 60) || (meters != null && meters <= 200);
  return {
    'state': arrived
        ? 'arrived'
        : near
        ? 'near'
        : 'tracking',
    'seconds': ?sec,
    'meters': ?meters,
    if ((bus.stopsAway ?? -1) >= 0) 'stops': bus.stopsAway!,
    'order': bus.order,
    'vehicle': bus.id,
  };
}

/// Keep the same vehicle through missing reports at the stop. A bus
/// disappearing from the feed is not evidence that it has arrived.
class ArrivalTracker {
  ArrivalTracker(this.order, this.stopId);
  final int order;
  final String stopId;
  String _watched = '';
  bool _near = false;
  int _misses = 0;
  int? _progress;
  int? _initialMeters, _initialSeconds;
  int _start = 0;

  Map<String, Object> update(LineDetail d) {
    final data = arrivalSnapshot(d, order, stopId, watched: _watched);
    final state = data['state'];
    if (state == 'passed' || state == 'arrived') {
      return {...data, 'progress': 100};
    }
    if (state == 'unavailable') return data;
    if (state == 'waiting') {
      if (_progress == null) return data;
      _misses++;
      if (_near) {
        return {
          'state': _misses >= 6 ? 'lost' : 'confirming',
          'text': _misses >= 6 ? '车辆信号中断，请留意站台' : '正在确认到站，请留意来车',
          'progress': _progress!,
        };
      }
      // Away from the stop allow a replacement bus after three missed polls.
      if (_misses >= 3) {
        _watched = '';
        _initialMeters = _initialSeconds = _progress = null;
        _start = 0;
      }
      return {'state': 'missing', 'text': '正在更新车辆位置', 'progress': ?_progress};
    }
    _watched = data.remove('vehicle') as String;
    _near = state == 'near';
    _misses = 0;
    final next = data.remove('order') as int;
    final meters = data['meters'] as int?;
    final seconds = data['seconds'] as int?;
    // Completed legs provide a useful initial position even when the bell
    // was enabled halfway along the route. Interpolate the remainder.
    final legs = order <= 1
        ? 0
        : (100 * (next - 2) ~/ (order - 1)).clamp(0, 99);
    if (_progress == null) _start = legs;
    _initialMeters ??= meters;
    _initialSeconds ??= seconds;
    final useDistance = meters != null && (_initialMeters ?? 0) > 0;
    final initial = useDistance ? _initialMeters : _initialSeconds;
    final remaining = useDistance ? meters : seconds;
    var progress = legs;
    if (remaining != null && initial != null && initial > 0) {
      progress = (100 - (100 - _start) * remaining / initial).round().clamp(
        legs,
        99,
      );
    }
    _progress = progress.clamp(_progress ?? 0, 99);
    return {...data, 'progress': _progress!};
  }
}

/// The Android foreground service owns this engine, so navigating away or
/// pausing the activity does not pause the user's active arrival reminder.
@pragma('vm:entry-point')
Future<void> arrivalWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  final request = await _worker.invokeMethod<String>('ready');
  if (request == null) return;
  final args = jsonDecode(request) as Map<String, dynamic>;
  final city = args['city'] as String;
  final line = BusLine.fromJson(args['line']);
  final order = args['order'] as int;
  final stopId = args['stopId'] as String;
  final api = ChelaileClient(
    signKey: const String.fromEnvironment('SIGN_KEY'),
    dataKey: const String.fromEnvironment('DATA_KEY'),
    timeout: const Duration(seconds: 10),
  );
  final vehicle = args['rideVehicle'] as String?;
  final ride = vehicle == null
      ? null
      : AlightTracker(
          line.key,
          vehicle,
          order,
          stopId,
          args['originOrder'] as int,
        );
  final tracker = ArrivalTracker(order, stopId);
  try {
    while (true) {
      Map<String, Object> snapshot;
      try {
        final detail = await api.detail(city, line, targetOrder: order);
        snapshot = ride?.update(detail) ?? tracker.update(detail);
      } catch (_) {
        snapshot = {'state': 'offline', 'text': '网络暂不可用，正在重试'};
      }
      final keep = await _worker.invokeMethod<bool>('update', snapshot);
      if (keep != true) return;
      await Future<void>.delayed(
        Duration(
          seconds: switch (snapshot['state']) {
            'near' || 'confirming' => 4,
            'tracking' || 'missing' => 8,
            'offline' => 18,
            _ => 20,
          },
        ),
      );
    }
  } finally {
    api.close();
  }
}

class ArrivalBell extends StatefulWidget {
  const ArrivalBell({
    super.key,
    required this.model,
    required this.line,
    required this.stop,
  });
  final TransitModel model;
  final BusLine line;
  final Stop stop;
  @override
  State<ArrivalBell> createState() => _ArrivalBellState();
}

class _ArrivalBellState extends State<ArrivalBell> {
  bool busy = false;
  String get id => jsonEncode([
    widget.model.city.id,
    widget.line.key,
    widget.stop.id,
    widget.stop.order,
  ]);

  Future<void> toggle() async {
    final key = id;
    final stop = widget.stop;
    final line = widget.line;
    final enabled = _currentReminder.value == key;
    final replacing = !enabled && _currentReminder.value != null;
    setState(() => busy = true);
    try {
      if (enabled) {
        await _alerts.invokeMethod<void>('stop');
        _currentReminder.value = null;
      } else {
        final result = await _alerts.invokeMethod<String>('start', {
          'id': key,
          'label': line.label,
          'destination': line.end,
          'station': stop.name,
          'payload': jsonEncode({
            'city': widget.model.city.id,
            'line': line.toJson(),
            'order': stop.order,
            'stopId': stop.id,
          }),
        });
        if (result != 'started') {
          throw PlatformException(code: 'disabled');
        }
        _currentReminder.value = key;
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                persist: false,
                duration: const Duration(seconds: 5),
                content: Text(
                  '${replacing ? "已切换到" : "已开启"}${stop.name}提醒，临近到站时会通知你',
                ),
                action: SnackBarAction(label: '查看状态', onPressed: showStatus),
              ),
            );
        }
      }
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            persist: false,
            content: Text(
              e.code == 'disabled' ? '请先允许通知，再开启到站提醒' : '提醒启动失败，请重试',
            ),
            action: SnackBarAction(
              label: '通知设置',
              onPressed: () => _alerts.invokeMethod<void>('settings'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void showStatus() {
    if (!mounted) return;
    showLiveStatus(context);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: _currentReminder,
    builder: (context, current, _) {
      final enabled = current == id;
      return Tooltip(
        message: enabled ? '取消到站提醒' : '开启到站提醒',
        triggerMode: TooltipTriggerMode.manual,
        child: GestureDetector(
          onLongPress: showStatus,
          child: IconButton(
            icon: Icon(
              enabled
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_none_rounded,
              size: 20,
            ),
            color: enabled
                ? context.colors.primary
                : context.colors.onSurfaceVariant,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: busy ? null : toggle,
          ),
        ),
      );
    },
  );
}

class _LiveStatusSheet extends StatefulWidget {
  const _LiveStatusSheet();
  @override
  State<_LiveStatusSheet> createState() => _LiveStatusState();
}

class _LiveStatusState extends State<_LiveStatusSheet>
    with WidgetsBindingObserver {
  Map<String, dynamic>? data;
  bool failed = false;
  int serial = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    final id = ++serial;
    try {
      final next = await _alerts.invokeMapMethod<String, dynamic>(
        'diagnostics',
      );
      if (mounted && id == serial) {
        setState(() {
          data = next;
          failed = next == null;
        });
      }
    } on PlatformException {
      if (mounted && id == serial) setState(() => failed = true);
    }
  }

  String explanation(Map<String, dynamic> d) {
    final base = _notificationExplanation(d);
    if (d['unrestricted'] == false) {
      return '$base\n当前应用受系统后台省电限制，锁屏或切后台久了可能被杀进程，建议点击下方按钮开启无限制后台运行。';
    }
    return base;
  }

  String _notificationExplanation(Map<String, dynamic> d) {
    if (d['notifications'] != true || d['channel'] == 0) {
      return '先在应用通知设置中允许通知，并打开“实时等车”。';
    }
    if ((d['sdk'] as int) < 36) return '当前系统未提供 Android 16 实时更新接口，可使用普通通知。';
    if (d['channel'] == 1) return '“实时等车”通知类别的重要性过低，请在应用通知设置中调整。';
    if (d['promoted'] == true) {
      return 'Android 已提升这条通知。请切到桌面或其他应用查看状态栏。若仍无胶囊，请在系统设置中搜索“流体云”并检查应用开关。';
    }
    if (d['active'] != true) return '当前没有正在显示的等车通知。请选好站点后轻点铃铛，再长按铃铛查看。';
    if (d['requested'] != true || d['eligible'] != true) {
      return '当前系统未确认通知格式。请等车辆信息更新后点刷新，并检查系统是否允许提升。';
    }
    if (d['allowed'] != true) {
      return '系统当前不允许提升。请检查“实时更新”权限及系统设置中的“流体云”。如果找不到开关，当前系统版本可能没有开放此功能。';
    }
    return '系统允许实时更新，但暂未提升这条通知。等车辆信息更新后再刷新，或检查系统的流体云开关。';
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final theme = Theme.of(context);
    Widget item(String name, dynamic value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: Text(name)),
          Text(
            value == null
                ? '—'
                : value == true
                ? '是'
                : '否',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: value == true
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    return SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(22, 0, 18, 18),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('实时通知诊断', style: theme.textTheme.titleLarge),
              ),
              IconButton(
                tooltip: '刷新状态',
                icon: const Icon(Icons.refresh),
                onPressed: refresh,
              ),
            ],
          ),
          if (failed)
            const Text('未能读取通知状态，请重试。')
          else if (d == null)
            const LinearProgressIndicator()
          else ...[
            Text(
              '${d['model']}  API ${d['sdk']}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            item('应用允许通知', d['notifications']),
            item('正在显示等车通知', d['active']),
            if (d['legacyFormat'] == true) const Text('已匹配 Android 16 早期通知格式'),
            item('已提交提升请求', d['requested']),
            item('通知格式符合要求', d['eligible']),
            item('系统允许提升', d['allowed']),
            item('本条通知已提升', d['promoted']),
            item('后台运行不受限', d['unrestricted']),
            const Divider(height: 24),
            Text(
              explanation(d),
              style: theme.textTheme.bodyMedium!.copyWith(height: 1.55),
            ),
            const SizedBox(height: 14),
            FilledButton.tonal(
              onPressed: () => _alerts.invokeMethod<void>('battery'),
              child: Text(
                d['unrestricted'] == true ? '电池与后台设置' : '允许无限制后台运行',
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: () => _alerts.invokeMethod<void>('settings'),
              child: const Text('实时更新设置'),
            ),
            TextButton(
              onPressed: () => _alerts.invokeMethod<void>('appSettings'),
              child: const Text('应用通知设置'),
            ),
          ],
        ],
      ),
    );
  }
}
