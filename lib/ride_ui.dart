part of 'main.dart';

typedef RideDestination = ({String busId, String stopId, int order});

/// The service owns a confirmed trip. GPS is used only while the route is on
/// screen to identify the vehicle, and is stopped once the reminder starts.
class RideSession extends ChangeNotifier {
  RideSession(this.model, this.line);
  final TransitModel model;
  BusLine line;
  final detector = RideDetector();
  StreamSubscription<RideFix>? _gps;
  bool _disposed = false, _requesting = false, _visible = true;
  int _epoch = 0;
  bool sheetOpen = false;
  bool get enabled =>
      model.prefs.getBool('rideDetection') ??
      model.prefs.getBool('autoLocate') ??
      false;
  bool get scanning => _gps != null;
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  String? problem;
  bool settings = false;
  Vehicle? matched;
  DateTime? _lastVehicle;
  bool interrupted = false;
  LineDetail? detail;
  RideDestination? active;
  String? get busId => active?.busId ?? matched?.id;
  Vehicle? get current {
    final last = _lastVehicle;
    if (last == null ||
        model.rideNow().difference(last) > const Duration(seconds: 25)) {
      return null;
    }
    return detail?.vehicles
            .where((v) => v.id == busId && (v.syncSeconds ?? 0) <= 60)
            .firstOrNull ??
        matched;
  }

  bool get aboard => active != null || matched != null;

  void init() {
    if (!supported) return;
    _alerts.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        _currentReminder.value = call.arguments as String?;
      }
    });
    _currentReminder.addListener(_reminderChanged);
    _readActive();
    sync();
  }

  Future<void> sync() async {
    final before = _currentReminder.value;
    try {
      final result = await _alerts.invokeMethod<String>('current');
      if (!_disposed && before == _currentReminder.value) {
        _currentReminder.value = result;
      }
    } on MissingPluginException {
      // No Android bridge in widget tests.
    } on PlatformException {
      // Keep the last known service state until the next resume.
    }
    if (!_disposed && active == null && enabled) start();
  }

  void _readActive() {
    active = null;
    final raw = _currentReminder.value;
    if (raw == null) return;
    try {
      final data = jsonDecode(raw);
      if (data is List &&
          data.length == 6 &&
          data[0] == model.city.id &&
          data[1] == line.key &&
          data[4] == 'alight' &&
          data[5] is String &&
          data[2] is String &&
          data[3] is int) {
        active = (
          busId: data[5] as String,
          stopId: data[2] as String,
          order: data[3] as int,
        );
      }
    } on FormatException {
      // An older wait ID has no ride metadata.
    }
  }

  void _reminderChanged() {
    final previous = active;
    _readActive();
    if (active != null) {
      _stopGps();
    } else if (previous != null && enabled) {
      start();
    }
    notifyListeners();
  }

  void visibility(bool visible) {
    if (!supported) return;
    _visible = visible;
    if (visible) {
      sync();
    } else {
      _stopGps();
      notifyListeners();
    }
  }

  void _stopGps() {
    _epoch++;
    _gps?.cancel();
    _gps = null;
    detector.clear();
    _lastVehicle = null;
    interrupted = false;
    matched = null;
  }

  void disable() {
    model.prefs.setBool('rideDetection', false);
    _stopGps();
    problem = null;
    notifyListeners();
  }

  Future<void> start({bool request = false}) async {
    if (!supported ||
        !_visible ||
        _disposed ||
        _requesting ||
        scanning ||
        active != null) {
      return;
    }
    final source = model.location;
    if (source is! RideLocationProvider) return;
    _requesting = true;
    final epoch = _epoch;
    problem = null;
    settings = false;
    try {
      final stream = await (source as RideLocationProvider).watchRide(
        requestPermission: request,
      );
      if (_disposed || (!request && epoch != _epoch) || active != null) return;
      if (request) model.prefs.setBool('rideDetection', true);
      if (!_visible) return;
      final token = ++_epoch;
      void lost() {
        if (_disposed || token != _epoch) return;
        _stopGps();
        problem = '定位已中断，请检查定位服务后重试';
        settings = true;
        notifyListeners();
      }

      _gps = stream.listen(
        (fix) {
          if (token == _epoch && !_disposed) detector.add(fix);
        },
        onError: (Object _) => lost(),
        onDone: lost,
        cancelOnError: true,
      );
    } catch (e) {
      if (_disposed) return;
      problem = '请允许精确定位并开启系统定位服务';
      settings = e is LocationIssue && e.settings;
    } finally {
      _requesting = false;
      if (!_disposed) notifyListeners();
    }
  }

  void report(LineDetail next) {
    if (!supported || _disposed) return;
    if (line.key != next.line.key) {
      _stopGps();
      line = next.line;
      _readActive();
      if (active == null && enabled) start();
    }
    detail = next;
    final now = model.rideNow();
    if (scanning) matched = detector.observe(next, now);
    interrupted = false;
    if (busId != null &&
        next.vehicles.any((v) => v.id == busId && (v.syncSeconds ?? 0) <= 60)) {
      _lastVehicle = now;
    } else if (aboard) {
      interrupted = true;
    }
    notifyListeners();
  }

  void failed() {
    if (!supported || (!scanning && active == null)) return;
    // A failed refresh must not replace the stop picker under a user's finger.
    // Never transfer a confirmed journey to another vehicle.
    interrupted = true;
    if (current == null && matched != null) {
      matched = null;
      detector.clear();
    }
    notifyListeners();
  }

  Future<void> setDestination(Stop stop) async {
    final bus = current;
    if (bus == null ||
        !aboard ||
        !canAlight(bus, stop) ||
        detail?.stops.any(
              (s) => s.order == stop.order && s.id == stop.id && !s.skipped,
            ) !=
            true) {
      throw PlatformException(code: 'passed');
    }
    final key = jsonEncode([
      model.city.id,
      line.key,
      stop.id,
      stop.order,
      'alight',
      bus.id,
    ]);
    final result = await _alerts.invokeMethod<String>('start', {
      'id': key,
      'label': line.label,
      'destination': line.end,
      'station': stop.name,
      'payload': jsonEncode({
        'city': model.city.id,
        'line': line.toJson(),
        'order': stop.order,
        'stopId': stop.id,
        'rideVehicle': bus.id,
        'originOrder': bus.order,
      }),
    });
    if (result != 'started') throw PlatformException(code: 'disabled');
    _currentReminder.value = key;
  }

  Future<void> cancel() async {
    if (active == null) return;
    await _alerts.invokeMethod<void>('stop');
    _currentReminder.value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _currentReminder.removeListener(_reminderChanged);
    if (supported) _alerts.setMethodCallHandler(null);
    _stopGps();
    super.dispose();
  }
}

class _RideSheet extends StatefulWidget {
  const _RideSheet(this.ride, this.selected);
  final RideSession ride;
  final int? selected;
  @override
  State<_RideSheet> createState() => _RideSheetState();
}

class _RideSheetState extends State<_RideSheet> {
  RideSession get ride => widget.ride;
  late int? selection = ride.active?.order ?? widget.selected;
  bool busy = false;
  String? error;
  bool notifications = false;

  Future<void> run(
    Future<void> Function() action, {
    bool dismiss = false,
    int? stop,
  }) async {
    setState(() {
      busy = true;
      error = null;
      notifications = false;
    });
    try {
      await action();
      if (mounted && dismiss) Navigator.pop(context, stop);
    } on PlatformException catch (e) {
      notifications = e.code == 'disabled';
      error = notifications
          ? '请先允许应用通知'
          : e.code == 'passed'
          ? '车辆或站点已变化，请重新选择'
          : '暂时无法设置提醒，请重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ride,
    builder: (context, _) {
      final bus = ride.current;
      final active = ride.active;
      final stops = ride.detail?.stops ?? const <Stop>[];
      final upcoming = bus == null
          ? <Stop>[]
          : stops.where((s) => canAlight(bus, s)).toList();
      final chosen = upcoming.where((s) => s.order == selection).firstOrNull;
      final target = stops
          .where((s) => s.order == active?.order && s.id == active?.stopId)
          .firstOrNull;
      final status =
          ride.problem ??
          (ride.interrupted
              ? '车辆信息暂时不可用，正在重试'
              : ride.detector.ambiguous
              ? '附近有多辆车同行，正在继续确认'
              : !ride.detector.hasFix
              ? '正在获取精确位置'
              : ride.detector.nearby
              ? '正在比对移动轨迹'
              : '正在查找同方向的车辆');
      final canPick = ride.aboard && bus != null;
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '下车提醒',
                style: context.fonts.titleLarge!.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${ride.line.label}  开往 ${ride.line.end}',
                style: context.fonts.bodyMedium!.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              if (!ride.aboard) ...[
                if (ride.scanning || ride.problem != null)
                  Text(
                    status,
                    style: context.fonts.titleSmall!.copyWith(
                      color: context.colors.primary,
                    ),
                  ),
                const SizedBox(height: 6),
                const Flexible(
                  child: SingleChildScrollView(
                    child: Text(
                      '在此页或线路页停留，车辆开动后会自动识别。通常需要同行至少 30 秒、移动 120 米。识别后可选择下车站。\n\n仅在查看这条线路时使用精确定位，轨迹只在本机短暂比对。设好提醒后停止定位，切到后台也能查看到站进度。',
                      style: TextStyle(height: 1.55),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                if (ride.scanning)
                  FilledButton.tonal(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('返回线路，继续识别'),
                  )
                else if (ride.settings)
                  FilledButton(
                    onPressed: openLocationSettings,
                    child: const Text('打开定位设置'),
                  )
                else
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => run(() => ride.start(request: true)),
                    child: Text(ride.problem == null ? '开启自动识别' : '重新定位'),
                  ),
              ] else ...[
                Text(
                  active != null
                      ? '下车站  ${target?.name ?? "站点已变更"}'
                      : '已识别乘车，请选择下车站',
                  style: context.fonts.titleMedium!.copyWith(
                    color: context.colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                if (ride.interrupted && canPick)
                  const Text('正在重新获取车辆位置，已保留所选站点'),
                if (!canPick)
                  const Text('正在等待所乘车辆更新，请留意站名')
                else if (upcoming.isEmpty)
                  const Text('当前方向已无后续停靠站')
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: upcoming.length,
                      itemBuilder: (context, i) {
                        final stop = upcoming[i];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Text('${stop.order}'),
                          title: Text(stop.name),
                          selected: chosen == stop,
                          trailing: chosen == stop
                              ? Icon(
                                  Icons.check_circle_rounded,
                                  color: context.colors.primary,
                                )
                              : null,
                          onTap: busy
                              ? null
                              : () => setState(() => selection = stop.order),
                        );
                      },
                    ),
                  ),
                if (active == null && _currentReminder.value != null)
                  const Text('开启后会替换当前的到站提醒。'),
                if (error != null)
                  Text(error!, style: TextStyle(color: context.colors.error)),
                if (notifications)
                  TextButton(
                    onPressed: () => _alerts.invokeMethod<void>('settings'),
                    child: const Text('通知设置'),
                  ),
                if (canPick && upcoming.isNotEmpty)
                  FilledButton.icon(
                    icon: const Icon(Icons.notifications_active_outlined),
                    onPressed:
                        busy || chosen == null || chosen.order == active?.order
                        ? null
                        : () => run(
                            () => ride.setDestination(chosen),
                            dismiss: true,
                            stop: chosen.order,
                          ),
                    label: Text(active == null ? '开启下车提醒' : '更改下车站'),
                  ),
                if (active != null)
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(ride.cancel, dismiss: true),
                    child: const Text('取消下车提醒'),
                  ),
              ],
              if (active == null && ride.enabled)
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          ride.disable();
                          Navigator.pop(context);
                        },
                  child: const Text('关闭自动识别'),
                ),
            ],
          ),
        ),
      );
    },
  );
}
