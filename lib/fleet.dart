part of 'main.dart';

String _eta(int seconds) {
  if (seconds <= 0) return '确认到站中';
  if (seconds < 60) return '$seconds秒';
  return '${seconds ~/ 60}分${(seconds % 60).toString().padLeft(2, '0')}秒';
}

List<String> _metrics(Vehicle bus, int elapsed, int? destination) {
  if (destination != null && bus.order == destination) {
    if (bus.atStop || bus.meters == 0) return const ['已到站'];
  } else if (destination == null &&
      bus.stopsAway == 0 &&
      (bus.seconds == 0 || bus.meters == 0)) {
    return const ['已到站'];
  }
  final distance = bus.meters;
  return [
    if (bus.seconds != null) _eta(bus.seconds! - elapsed),
    if (destination != null)
      bus.order > destination
          ? '已过站'
          : bus.order == destination
          ? '下一站'
          : '${rideStopsRemaining(bus, destination)}站'
    else if (bus.stopsAway != null)
      bus.stopsAway == 0 ? '本站附近' : '${bus.stopsAway}站',
    if (distance != null)
      distance < 1000
          ? '$distance米'
          : '${(distance / 1000).toStringAsFixed(2)}公里',
  ];
}

class _Arrival extends StatelessWidget {
  final Vehicle bus;
  final ValueNotifier<DateTime> clock;
  final DateTime updated;
  final bool compact;
  final int? destination;
  const _Arrival(
    this.bus,
    this.clock,
    this.updated, {
    this.compact = false,
    this.destination,
  });
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: clock,
    builder: (context, time, _) {
      final elapsed = time.difference(updated).inSeconds.clamp(0, 86400);
      final style =
          (compact ? context.fonts.labelMedium : context.fonts.bodyMedium)!
              .copyWith(
                color: context.colors.primary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              );
      return Wrap(
        spacing: compact ? 10 : 14,
        runSpacing: 2,
        children: [
          for (final metric in _metrics(bus, elapsed, destination))
            Text(metric, style: style),
        ],
      );
    },
  );
}

class _VehicleList extends StatefulWidget {
  final TransitModel model;
  final LineDetail detail;
  final int? order;
  final ValueNotifier<DateTime> clock;
  final String? ridingBusId;
  final ValueChanged<Vehicle>? onSelectRide;
  const _VehicleList(
    this.model,
    this.detail,
    this.order,
    this.clock, {
    this.ridingBusId,
    this.onSelectRide,
  });
  @override
  State<_VehicleList> createState() => _VehicleListState();
}

class _VehicleListState extends State<_VehicleList> {
  late Future<List<Vehicle>> request = fetch();
  DateTime? updated;
  Future<List<Vehicle>> fetch() async {
    final data = await widget.model.api.vehicles(
      widget.model.city.id,
      widget.detail.line,
      targetOrder: widget.order,
    );
    updated = DateTime.now();
    return data;
  }

  @override
  Widget build(BuildContext context) {
    final names = {for (final s in widget.detail.stops) s.order: s.name};
    return SafeArea(
      child: FutureBuilder(
        future: request,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.hasError) {
            return Message(
              errorText(snap.error),
              retry: () => setState(() => request = fetch()),
            );
          }
          final vehicles = snap.requireData.toList()
            ..sort((a, b) => a.order.compareTo(b.order));
          final target = names[widget.order];
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '全线车辆  ${vehicles.length} 辆',
                      style: context.fonts.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '更新车辆',
                    onPressed: () => setState(() => request = fetch()),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              Text(
                target == null ? '开往 ${widget.detail.line.end}' : '距 $target',
                style: TextStyle(color: context.colors.onSurfaceVariant),
              ),
              if (vehicles.isEmpty)
                const Message('暂无车辆位置', icon: Icons.directions_bus_outlined),
              for (final bus in vehicles)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: VehicleIcon(
                    bus.features.deck,
                    size: 38,
                    riding:
                        widget.ridingBusId != null &&
                        bus.id == widget.ridingBusId,
                  ),
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.ridingBusId != null &&
                                bus.id == widget.ridingBusId
                            ? '${names[bus.order] ?? "站序 ${bus.order}"}  · 当前乘坐'
                            : names[bus.order] ?? '站序 ${bus.order}',
                      ),
                      if (bus.features.labels.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5, bottom: 3),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              for (final label in bus.features.labels)
                                _VehicleTag(label),
                            ],
                          ),
                        ),
                    ],
                  ),
                  subtitle: target == null
                      ? null
                      : bus.seconds == null && bus.meters == null
                      ? Text(bus.order > widget.order! ? '已过站' : '暂无到站预测')
                      : _Arrival(bus, widget.clock, updated!),
                  onTap:
                      widget.onSelectRide != null && bus.id.isNotEmpty
                      ? () {
                          Navigator.pop(context);
                          widget.onSelectRide!(bus);
                        }
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _VehicleTag extends StatelessWidget {
  const _VehicleTag(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final dark = context.colors.brightness == Brightness.dark;
    final green = dark ? const Color(0xff80e5c1) : const Color(0xff00674f);
    final (icon, tint) = switch (label) {
      '双层' => (
        Icons.layers_rounded,
        dark ? const Color(0xffd4beff) : doubleDeckColor,
      ),
      '单层' => (Icons.directions_bus_rounded, context.colors.primary),
      '无障碍' => (Icons.accessible_rounded, context.colors.primary),
      '不拥挤' => (Icons.person_outline_rounded, green),
      '拥挤' || '很拥挤' || '非常拥挤' => (
        Icons.groups_rounded,
        dark ? const Color(0xffffbc85) : const Color(0xffa34300),
      ),
      '行李' || '行李架' => (Icons.luggage_rounded, context.colors.primary),
      'AED' => (Icons.monitor_heart_outlined, green),
      '空调' => (Icons.ac_unit_rounded, context.colors.primary),
      _ => (null, context.colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dark ? .19 : .09),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: tint),
              const SizedBox(width: 3),
            ],
            Flexible(
              child: Text(
                label,
                style: context.fonts.labelMedium!.copyWith(
                  color: tint,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
