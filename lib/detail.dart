part of 'main.dart';

class StationPage extends StatefulWidget {
  final TransitModel model;
  final Stop stop;
  const StationPage({super.key, required this.model, required this.stop});
  @override
  State<StationPage> createState() => _StationPageState();
}

class _StationPageState extends State<StationPage> {
  late Future<List<Platform>> fetch = load();
  Future<List<Platform>> load() =>
      widget.model.api.station(widget.model.city.id, widget.stop.id);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.stop.name)),
    body: PageWidth(
      FutureBuilder(
        future: fetch,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Message(
              errorText(snapshot.error),
              retry: () => setState(() => fetch = load()),
            );
          }
          final platforms = snapshot.requireData
              .where((p) => p.services.isNotEmpty)
              .toList();
          if (widget.stop.platformId.isNotEmpty) {
            final index = platforms.indexWhere(
              (p) => p.stop.platformId == widget.stop.platformId,
            );
            if (index > 0) platforms.insert(0, platforms.removeAt(index));
          }
          if (platforms.isEmpty) return const Message('暂无途经线路');
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            children: [
              for (final (i, p) in platforms.indexed) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('站台 ${i + 1}', style: context.fonts.titleMedium),
                      MetroBadges(p.stop),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                for (final s in p.services)
                  RouteRow(model: widget.model, line: s.line, order: s.order),
                const SizedBox(height: 16),
              ],
            ],
          );
        },
      ),
    ),
  );
}

class LinePage extends StatefulWidget {
  final TransitModel model;
  final BusLine line;
  final int? order;
  const LinePage({
    super.key,
    required this.model,
    required this.line,
    this.order,
  });
  @override
  State<LinePage> createState() => _LinePageState();
}

class _LinePageState extends State<LinePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const double sheetRadius = 28;
  static const double handleHeight = 30;
  late BusLine line = widget.line;
  late final ride = RideSession(widget.model, widget.line);
  int? restored;
  void rideChanged() {
    if (!mounted) return;
    final active = ride.active;
    setState(() {});
    if (active == null) {
      restored = null;
    } else if (active.order != restored &&
        !busy &&
        detail != null &&
        !ride.sheetOpen) {
      restored = active.order;
      if (order != active.order &&
          detail!.stops.any(
            (s) => s.id == active.stopId && s.order == active.order,
          )) {
        load(select: active.order);
      }
    }
  }

  Future<void> showRide() async {
    if (ride.sheetOpen) return;
    ride.sheetOpen = true;
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .79,
      ),
      builder: (_) => _RideSheet(ride, order),
    );
    ride.sheetOpen = false;
    if (mounted && selected != null) {
      restored = selected;
      load(select: selected);
    }
  }

  void toggleRideVehicle(Vehicle bus) {
    if (!ride.supported || bus.id.isEmpty) return;
    if (ride.active != null && ride.active!.busId == bus.id) {
      showRide();
      return;
    }
    if (ride.busId == bus.id) {
      ride.clearManual();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            persist: false,
            duration: Duration(seconds: 3),
            content: Text('已取消当前乘坐车辆'),
          ),
        );
      return;
    }
    ride.selectManual(bus);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 4),
          content: const Text('已设为当前乘坐车辆，点前方站点即可开启下车提醒'),
          action: SnackBarAction(
            label: '取消',
            onPressed: ride.clearManual,
          ),
        ),
      );
  }

  Future<void> pickLongPressedVehicles(List<Vehicle> buses) async {
    if (!ride.supported || buses.isEmpty) return;
    if (buses.length == 1) {
      toggleRideVehicle(buses.single);
      return;
    }
    final names = {
      for (final s in detail?.stops ?? const <Stop>[]) s.order: s.name,
    };
    final chosen = await showModalBottomSheet<Vehicle>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('选择当前乘坐的公交车', style: context.fonts.titleLarge),
            const SizedBox(height: 8),
            for (final bus in buses)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: VehicleIcon(
                  bus.features.deck,
                  size: 30,
                  riding: bus.id == ride.busId,
                ),
                title: Text(
                  bus.features.labels.isEmpty
                      ? '${bus.features.deck.label}公交车'
                      : bus.features.labels.join(' · '),
                ),
                subtitle: Text(
                  [
                    names[bus.order] == null
                        ? '第 ${bus.order} 站附近'
                        : bus.atStop
                        ? '已到达 ${names[bus.order]}'
                        : '驶向 ${names[bus.order]}',
                    if (bus.time.split(' ').last.isNotEmpty)
                      '${bus.time.split(' ').last} 上报',
                  ].join('  '),
                ),
                trailing: bus.id == ride.busId
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: ridingBusColor,
                      )
                    : null,
                onTap: () => Navigator.pop(context, bus),
              ),
          ],
        ),
      ),
    );
    if (mounted && chosen != null) toggleRideVehicle(chosen);
  }

  Future<void> quickSubscribeAlight(Stop stop) async {
    if (!ride.supported) return;
    final currentActive = ride.active;
    try {
      if (currentActive != null &&
          currentActive.order == stop.order &&
          currentActive.stopId == stop.id) {
        await ride.cancel();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              persist: false,
              duration: Duration(seconds: 3),
              content: Text('已取消下车提醒'),
            ),
          );
        return;
      }
      await ride.setDestination(stop);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            duration: const Duration(seconds: 4),
            content: Text('已开启 ${stop.name} 下车提醒'),
          ),
        );
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (e.code == 'disabled') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            persist: false,
            content: const Text('请先允许通知，再开启下车提醒'),
            action: SnackBarAction(
              label: '通知设置',
              onPressed: () => _alerts.invokeMethod<void>('settings'),
            ),
          ),
        );
      } else {
        showRide();
      }
    }
  }

  LineDetail? detail;
  Object? error;
  bool busy = false;
  late int? order = widget.order;
  int serial = 0;
  int focusRequest = 0;
  bool mapFailed = false;
  DateTime? updated;
  Timer? timer;
  late final panel = PanelMotion(this);
  final now = ValueNotifier(DateTime.now());
  Timer? ticker;
  void revealStop(LineDetail d, int selected) {
    final index = d.itinerary.indexWhere(
      (s) => !s.skipped && s.order == selected,
    );
    panel.revealStation(
      index,
      d.itinerary.length,
      MediaQuery.paddingOf(context).bottom,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ride.addListener(rideChanged);
    ride.init();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || widget.model.maps.active) return;
      await widget.model.maps.requestConsent(context);
      if (mounted && widget.model.maps.active) scheduleRefresh();
    });
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        now.value = DateTime.now();
      }
    });
    load();
    // A cold-start search can finish before the home location request.
    // Never delay rendering the route or replace an explicit choice.
    if (!widget.model.hasFreshLocation) {
      widget.model.refreshPosition().then((_) {
        if (!mounted || !widget.model.hasFreshLocation || detail == null) {
          return;
        }
        final nearest = widget.model.nearestOrder(detail!.stops);
        if (nearest != null && order == null && !busy) {
          load(select: nearest);
        } else {
          setState(() {});
        }
      });
    }
  }

  // Only one request per direction can publish a result. A station tap, manual
  // refresh or reversal invalidates any in-flight background response.
  void scheduleRefresh() {
    timer?.cancel();
    final d = detail;
    if (d == null) return;
    final seconds = d.vehicles.isEmpty ? 8 : 4;
    timer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      if (busy ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          (!ride.sheetOpen && ModalRoute.of(context)?.isCurrent != true)) {
        scheduleRefresh();
      } else {
        refreshFleet();
      }
    });
  }

  Future<void> refreshFleet() async {
    final ticket = serial;
    final previous = detail!;
    final target = order;
    try {
      // busList returns raw positions but often reports -1 for target distance.
      // Request the target-aware endpoint when a passenger selects a stop.
      final api = widget.model.api;
      final city = widget.model.city.id;
      final next = target == null
          ? previous.withFleet(await api.vehicles(city, previous.line))
          : await api.detail(city, previous.line, targetOrder: target);
      if (!mounted || ticket != serial) return;
      setState(() {
        detail = next;
        line = next.line;
        error = null;
        updated = DateTime.now();
        now.value = updated!;
      });
      ride.report(next);
    } on BusException catch (e) {
      if (!mounted || ticket != serial) return;
      ride.failed();
      // Drop old dots on failure instead of silently presenting frozen positions.
      setState(() {
        error = e;
        detail = previous.withFleet(const [], target: target);
      });
    } finally {
      if (mounted && ticket == serial) scheduleRefresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.resumed) {
      ride.visibility(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed &&
        !busy &&
        detail != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      timer?.cancel();
      refreshFleet();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ride.dispose();
    timer?.cancel();
    ticker?.cancel();
    now.dispose();
    panel.dispose();
    super.dispose();
  }

  Future<void> load({BusLine? change, int? select}) async {
    timer?.cancel();
    final touch = panel.interaction;
    if (select != null) {
      panel.moveTo(panel.mid);
      focusRequest++;
      if (detail != null) revealStop(detail!, select);
    }
    final ticket = ++serial;
    var nextOrder = change == null ? (select ?? order) : null;
    setState(() {
      error = null;
      busy = true;
      if (change != null) {
        panel.resetList();
      }
      if (select != null) {
        order = select;
      }
    });
    try {
      var d = await widget.model.api.detail(
        widget.model.city.id,
        change ?? line,
        targetOrder: nextOrder,
      );
      if (!mounted || serial != ticket) return;
      final first = detail == null || change != null;
      if (first) {
        final active = ride.line.key == d.line.key ? ride.active : null;
        final nearest =
            active?.order ?? nextOrder ?? widget.model.nearestOrder(d.stops);
        if (nearest != null) {
          nextOrder = nearest;
          if (d.targetOrder != nearest) {
            try {
              d = await widget.model.api.detail(
                widget.model.city.id,
                d.line,
                targetOrder: nearest,
              );
            } on BusException {
              // Keep the stop list usable if the second, station-specific query fails.
            }
            if (!mounted || serial != ticket) return;
          }
        }
      }
      setState(() {
        busy = false;
        line = d.line;
        order = nextOrder;
        detail = d;
        updated = DateTime.now();
        now.value = updated!;
      });
      ride.report(d);
      if (first) widget.model.record(d.line);
      if (nextOrder != null &&
          (first || select != null) &&
          panel.interaction == touch) {
        revealStop(d, nextOrder);
      }
    } catch (e) {
      if (mounted && serial == ticket) {
        ride.failed();
        setState(() {
          busy = false;
          error = e;
        });
      }
    } finally {
      if (mounted && ticket == serial) scheduleRefresh();
    }
  }

  Future<void> switchDirection(LineDetail d) async {
    final other = d.alternatives.length == 1
        ? d.alternatives.first
        : await showModalBottomSheet<BusLine>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final next in d.alternatives)
                    ListTile(
                      title: Text('开往 ${next.end}'),
                      onTap: () => Navigator.pop(context, next),
                    ),
                ],
              ),
            ),
          );
    if (mounted && other != null) await load(change: other);
  }

  void showSchedule() {
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        reverseTransitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) => _Departures(widget.model, line),
        transitionsBuilder: (_, animation, _, child) {
          final curve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
          return FadeTransition(
            opacity: curve,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, .07),
                end: Offset.zero,
              ).animate(curve),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Widget summary(LineDetail d) {
    final colors = context.colors;
    final stop = d.stops.where((s) => s.order == order).firstOrNull;
    final active = ride.active;
    final aboard = ride.aboard;
    final destination = active != null
        ? d.stops
              .where((s) => s.order == active.order && s.id == active.stopId)
              .firstOrNull
        : stop != null && ride.current != null && canAlight(ride.current!, stop)
        ? stop
        : null;
    final showEta = aboard
        ? destination != null && destination.order == order
        : stop != null;
    final approaching = d.targetOrder == order && showEta
        ? (d.vehicles
              .where(
                (v) => (!aboard || v.id == ride.busId) && v.seconds != null,
              )
              .toList()
            ..sort((a, b) => a.seconds!.compareTo(b.seconds!)))
        : <Vehicle>[];
    final info = [
      if (line.first.isNotEmpty) '首班 ${line.first}',
      if (line.last.isNotEmpty) '末班 ${line.last}',
      if (line.price.isNotEmpty) line.price,
    ];
    final skipped = d.itinerary.length - d.stops.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '开往 ${line.end}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.fonts.titleLarge!.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (info.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        info.join('   '),
                        style: context.fonts.bodyMedium!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (d.alternatives.isNotEmpty)
                IconButton(
                  tooltip: '换向',
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: Colors.transparent,
                    foregroundColor: colors.onSurfaceVariant,
                    shadowColor: Colors.transparent,
                    elevation: 0,
                  ),
                  onPressed: busy ? null : () => switchDirection(d),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 23),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        aboard
                            ? destination == null
                                  ? ride.isManual
                                        ? '已选乘车，请选下车站'
                                        : '已识别乘车，请选下车站'
                                  : '${destination.name} 下车'
                            : stop == null
                            ? '停靠 ${d.stops.length} 站${skipped == 0 ? '' : '  跳过 $skipped 站'}'
                            : '在 ${stop.name} 等车',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.fonts.titleSmall!.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!aboard &&
                        stop != null &&
                        defaultTargetPlatform == TargetPlatform.android)
                      ArrivalBell(model: widget.model, line: line, stop: stop)
                    else if (aboard &&
                        destination != null &&
                        defaultTargetPlatform == TargetPlatform.android)
                      Tooltip(
                        message:
                            active != null &&
                                active.order == destination.order &&
                                active.stopId == destination.id
                            ? '取消下车提醒'
                            : '开启下车提醒',
                        triggerMode: TooltipTriggerMode.manual,
                        child: GestureDetector(
                          onLongPress: () => showLiveStatus(context),
                          child: IconButton(
                            icon: Icon(
                              active != null &&
                                      active.order == destination.order &&
                                      active.stopId == destination.id
                                  ? Icons.notifications_active_rounded
                                  : Icons.notifications_none_rounded,
                              size: 20,
                            ),
                            color:
                                active != null &&
                                    active.order == destination.order &&
                                    active.stopId == destination.id
                                ? ridingBusColor
                                : colors.onSurfaceVariant,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            onPressed: () => quickSubscribeAlight(destination),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              TextButton(
                onPressed: showSchedule,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.only(left: 8),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('发车时刻表'),
                    Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ),
          if (showEta || error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: !busy && error == null && approaching.isNotEmpty
                  ? _Arrival(
                      approaching.first,
                      now,
                      updated!,
                      destination: aboard ? order : null,
                    )
                  : Text(
                      busy
                          ? '正在更新…'
                          : error != null
                          ? '位置更新失败，点右上角刷新'
                          : aboard
                          ? '正在确认所乘车辆的到站时间'
                          : line.description.isNotEmpty &&
                                d.targetOrder == order
                          ? line.description
                          : '暂无到站预测',
                      style: context.fonts.bodyMedium!.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
            ),
          InkWell(
            onTap: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              builder: (_) => _VehicleList(
                widget.model,
                d,
                order,
                now,
                ridingBusId: ride.busId,
                onSelectRide: ride.supported ? toggleRideVehicle : null,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(top: 7, bottom: 15),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.directions_bus_rounded,
                              size: 15,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '全线车辆 ${d.vehicles.length}',
                                style: context.fonts.bodySmall!.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 15,
                              color: colors.onSurfaceVariant,
                            ),
                          ],
                        ),
                        Text(
                          '${TimeOfDay.fromDateTime(updated!).format(context)} 更新',
                          style: context.fonts.bodySmall!.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ride.supported)
                    TextButton.icon(
                      onPressed: showRide,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: aboard
                            ? ridingBusColor
                            : colors.onSurfaceVariant,
                        textStyle: context.fonts.labelMedium,
                      ),
                      icon: Icon(
                        active != null
                            ? Icons.notifications_active_rounded
                            : aboard
                            ? Icons.directions_bus_filled_rounded
                            : Icons.bus_alert_outlined,
                        size: 17,
                      ),
                      label: Text(
                        active != null
                            ? '提醒中'
                            : aboard
                            ? '已乘车'
                            : ride.scanning
                            ? '识别乘车中'
                            : '下车提醒',
                      ),
                    ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
        ],
      ),
    );
  }

  Widget stationRow(
    LineDetail d,
    int index,
    int? nearest,
    LineReminder? reminder,
  ) {
    final stops = d.itinerary;
    final stop = stops[index];
    final selected = !stop.skipped && order == stop.order;
    final stopReminder =
        !stop.skipped &&
            reminder != null &&
            reminder.order == stop.order &&
            reminder.stopId == stop.id
        ? reminder
        : null;
    final buses = d.vehicles.where((v) => v.order == stop.order).toList();
    final colors = context.colors;
    final endpoint = stop == d.stops.first || stop == d.stops.last;
    final leg = stop.skipped ? colors.outlineVariant : colors.primary;
    return Material(
      color: selected ? colors.primary.withValues(alpha: .065) : colors.surface,
      child: InkWell(
        onTap: stop.skipped ? null : () => load(select: stop.order),
        child: Semantics(
          selected: selected,
          label: buses.isEmpty
              ? null
              : '${buses.length} 辆${sharedDeck(buses.map((b) => b.features.deck)).label}公交车，本站或驶向本站',
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Positioned(
                top: 0,
                bottom: 0,
                left: _laneCenter - 7,
                width: 14,
                child: Column(
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: index == 0 ? Colors.transparent : leg,
                        child: const SizedBox(width: 3),
                      ),
                    ),
                    if (stop.skipped)
                      Icon(
                        Icons.remove_circle_outline_rounded,
                        color: colors.outline,
                        size: 14,
                      )
                    else
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: endpoint ? colors.primary : colors.surface,
                          border: Border.all(color: colors.primary, width: 3),
                        ),
                      ),
                    Expanded(
                      child: ColoredBox(
                        color: index == stops.length - 1
                            ? Colors.transparent
                            : leg,
                        child: const SizedBox(width: 3),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 14, 17, 14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 26,
                      child: Text(
                        stop.skipped ? '–' : '${stop.order}',
                        textAlign: TextAlign.center,
                        style: context.fonts.labelMedium!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 39),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                stop.name,
                                style: context.fonts.bodyLarge!.copyWith(
                                  fontWeight: selected || endpoint
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  color: stop.skipped
                                      ? colors.onSurfaceVariant
                                      : colors.onSurface,
                                  decoration: stop.skipped
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              if (!stop.skipped &&
                                  nearest != null &&
                                  stop.order == nearest)
                                DecoratedBox(
                                  key: ValueKey('stop-nearest-${stop.order}'),
                                  decoration: BoxDecoration(
                                    color: colors.primary.withValues(
                                      alpha: .11,
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.near_me_rounded,
                                          size: 12,
                                          color: colors.primary,
                                        ),
                                        const SizedBox(width: 3),
                                        Flexible(
                                          child: Text(
                                            '离我最近',
                                            style: context.fonts.labelSmall!
                                                .copyWith(
                                                  color: colors.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (stopReminder != null)
                                DecoratedBox(
                                  key: ValueKey('stop-reminder-${stop.order}'),
                                  decoration: BoxDecoration(
                                    color:
                                        (stopReminder.alight
                                                ? ridingBusColor
                                                : colors.primary)
                                            .withValues(alpha: .12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.notifications_active_rounded,
                                          size: 12,
                                          color: stopReminder.alight
                                              ? ridingBusColor
                                              : colors.primary,
                                        ),
                                        const SizedBox(width: 3),
                                        Flexible(
                                          child: Text(
                                            stopReminder.alight ? '下车' : '等车',
                                            style: context.fonts.labelSmall!
                                                .copyWith(
                                                  color: stopReminder.alight
                                                      ? ridingBusColor
                                                      : colors.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (stop.skipped)
                            Tooltip(
                              message: stop.skipReason!,
                              child: Text(
                                '此站不停靠',
                                style: context.fonts.labelMedium!.copyWith(
                                  color: colors.error,
                                ),
                              ),
                            )
                          else ...[
                            MetroBadges(stop),
                            if (order != null && d.targetOrder == order)
                              for (final b in buses)
                                if (b.seconds != null || b.meters != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: _Arrival(
                                      b,
                                      now,
                                      updated!,
                                      compact: true,
                                      destination: b.id == ride.busId
                                          ? order
                                          : null,
                                    ),
                                  ),
                          ],
                        ],
                      ),
                    ),
                    if (selected)
                      Icon(
                        Icons.my_location_rounded,
                        size: 19,
                        color: colors.primary,
                        semanticLabel: ride.aboard ? '下车站' : '上车站',
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget panelBody(LineDetail d, double bottom) {
    final header = summary(d);
    final nearest = widget.model.nearestOrder(d.stops);
    final list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: {
          ...ScrollConfiguration.of(context).dragDevices,
          PointerDeviceKind.mouse,
        },
      ),
      child: RawScrollbar(
        key: const ValueKey('station-scrollbar'),
        controller: panel.scroll,
        thickness: 3,
        radius: const Radius.circular(4),
        crossAxisMargin: 4,
        mainAxisMargin: 6,
        thumbColor: context.colors.onSurfaceVariant.withValues(alpha: .32),
        child: panel.listGestures(
          ValueListenableBuilder<String?>(
            valueListenable: _currentReminder,
            builder: (_, raw, _) {
              final reminder = parseLineReminder(
                widget.model.city.id,
                d.line.key,
                raw,
              );
              return _StationList(
                panel: panel,
                detail: d,
                ridingBusId: ride.busId,
                onLongPressVehicles: ride.supported
                    ? pickLongPressedVehicles
                    : null,
                slivers: [
                  SliverList.builder(
                    itemCount: d.itinerary.length,
                    itemBuilder: (_, i) => KeyedSubtree(
                      key: panel.rowKey(i),
                      child: panel.wheelRegion(
                        stationRow(d, i, nearest, reminder),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: bottom + 20)),
                ],
              );
            },
          ),
        ),
      ),
    );
    return Material(
      key: const ValueKey('line-sheet'),
      color: context.colors.surface,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(sheetRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        bottom: false,
        child: PageWidth(
          LayoutBuilder(
            builder: (context, box) {
              // Folding to the map clips the sheet from below. Keep the
              // layout stable so it never displaces the header or the list.
              final height = box.maxHeight.clamp(panel.mid, double.infinity);
              final listSpace = (height * .30).clamp(64.0, 136.0) + bottom;
              final headerLimit = (height - handleHeight - listSpace).clamp(
                0.0,
                height,
              );
              return OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: height,
                maxHeight: height,
                child: Column(
                  children: [
                    panel.draggable(
                      Column(
                        children: [
                          dragHandle(),
                          // The station scroll offset must never include the
                          // route summary. Only an oversized summary scrolls
                          // independently, preserving system font scaling.
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: headerLimit),
                            child: SingleChildScrollView(
                              key: const ValueKey('route-summary'),
                              primary: false,
                              physics: const ClampingScrollPhysics(),
                              child: header,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: list),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget dragHandle() => Semantics(
    label: '调整线路面板',
    button: true,
    onIncrease: () => panel.moveTo(
      panel.height.value < panel.mid - 1 ? panel.mid : panel.max,
    ),
    onDecrease: () => panel.moveTo(
      panel.height.value > panel.mid + 1 ? panel.mid : panel.min,
    ),
    child: GestureDetector(
      key: const ValueKey('line-handle'),
      behavior: HitTestBehavior.opaque,
      onTap: () => panel.moveTo(
        (panel.height.value - panel.mid).abs() < 1 ? panel.max : panel.mid,
      ),
      child: SizedBox(
        height: handleHeight,
        width: double.infinity,
        child: Center(
          child: Container(
            width: 42,
            height: 5,
            decoration: BoxDecoration(
              color: context.colors.onSurfaceVariant.withValues(alpha: .32),
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
      ),
    ),
  );

  Widget floatingSurface(Widget child) => DecoratedBox(
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      shadows: [
        BoxShadow(
          color: Color(0x240d2d61),
          offset: Offset(0, 3),
          blurRadius: 12,
        ),
      ],
    ),
    child: Material(
      color: context.colors.surface.withValues(alpha: .97),

      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );

  Widget toolbar() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        floatingSurface(const BackButton()),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: floatingSurface(
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.directions_bus_rounded,
                      color: context.colors.primary,
                      size: 21,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        line.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.fonts.titleMedium!.copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        floatingSurface(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '刷新',
                onPressed: busy ? null : () => load(),
                icon: const Icon(Icons.refresh),
              ),
              Star(widget.model, line),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = detail;
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top + 64;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          panel.layout(
            (box.maxHeight - top).clamp(10.0, double.infinity),
            padding.bottom,
            MediaQuery.disableAnimationsOf(context),
          );
          return Stack(
            children: [
              Positioned.fill(
                child: d == null
                    ? const RouteBackdrop()
                    : ColoredBox(color: context.colors.surfaceContainer),
              ),
              if (d != null)
                ListenableBuilder(
                  listenable: Listenable.merge([
                    panel.height,
                    widget.model.maps,
                  ]),
                  builder: (context, _) {
                    final extent = panel.height.value.clamp(
                      panel.min,
                      panel.max,
                    );
                    final visible = box.maxHeight - extent;
                    final compact = extent < panel.mid - 20;
                    final real = widget.model.maps.active && !mapFailed;
                    final mapHeight = real
                        ? visible
                        : visible.clamp(top + 125, box.maxHeight + 150) + 28;
                    void selectFromMap(int value) {
                      load(select: value);
                    }

                    return Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: real && !widget.model.maps.desktop
                              ? extent - sheetRadius
                              : null,
                          top: real && !widget.model.maps.desktop ? null : 0,
                          height: real && !widget.model.maps.desktop
                              ? box.maxHeight + sheetRadius
                              : mapHeight,
                          child: real
                              ? AmapRoute(
                                  key: ValueKey(d.line.key),
                                  api: widget.model.api,
                                  detail: d,
                                  cityId: widget.model.city.id,
                                  order: order,
                                  settings: widget.model.maps,
                                  top: top,
                                  visibleHeight: visible,
                                  overlap: sheetRadius,
                                  focusRequest: focusRequest,
                                  ridingBusId: ride.busId,
                                  onToggleRide: ride.supported
                                      ? toggleRideVehicle
                                      : null,
                                  onSelect: selectFromMap,
                                  onFailure: (message) {
                                    if (!mounted) return;
                                    setState(() => mapFailed = true);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(message),
                                        action: SnackBarAction(
                                          label: '重试',
                                          onPressed: () {
                                            if (mounted) {
                                              setState(() => mapFailed = false);
                                            }
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : RouteMap(
                                  detail: d,
                                  order: order,
                                  topInset: top,
                                  expanded: compact,
                                  showRoute: visible > top + 62,
                                  ridingBusId: ride.busId,
                                  onSelect: selectFromMap,
                                ),
                        ),
                        if (!real && visible > top + 64)
                          Positioned(
                            left: padding.left + 16,
                            bottom: extent + 14,
                            child: Material(
                              color: context.colors.surface.withValues(
                                alpha: .88,
                              ),
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                onTap:
                                    widget.model.maps.configured &&
                                        !widget.model.maps.active
                                    ? () => widget.model.maps.requestConsent(
                                        context,
                                        retry: true,
                                      )
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    widget.model.maps.configured &&
                                            !widget.model.maps.active
                                        ? '示意图  使用高德'
                                        : '线路示意图',
                                    style: context.fonts.labelSmall!.copyWith(
                                      color: context.colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              Positioned(
                top: padding.top + 8,
                left: padding.left + 14,
                right: padding.right + 14,
                child: toolbar(),
              ),
              AnimatedBuilder(
                animation: panel.height,
                child: d != null
                    ? panelBody(d, padding.bottom)
                    : Material(
                        color: context.colors.surface,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(sheetRadius),
                        ),
                        child: busy
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  30,
                                  20,
                                  0,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '开往 ${line.end}',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.fonts.titleLarge!
                                            .copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    const LinearProgressIndicator(minHeight: 2),
                                  ],
                                ),
                              )
                            : Center(
                                child: Message(
                                  errorText(error),
                                  retry: () => load(),
                                ),
                              ),
                      ),
                builder: (context, child) => Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: panel.height.value.clamp(panel.min, panel.max),
                  child: child!,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
