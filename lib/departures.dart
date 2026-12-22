part of 'main.dart';

class _Departures extends StatefulWidget {
  final TransitModel model;
  final BusLine line;
  const _Departures(this.model, this.line);
  @override
  State<_Departures> createState() => _DeparturesState();
}

class _DeparturesState extends State<_Departures> {
  late Future<LineDetail> request = query();
  Future<LineDetail> query() =>
      widget.model.api.timetable(widget.model.city.id, widget.line);
  int selected = 0;

  String bandTitle(TimeBand band) {
    return switch (band.tag) {
      'morning_peak' => '早高峰',
      'evening_peak' => '晚高峰',
      _ => switch (int.tryParse(band.start.split(':').first) ?? 12) {
        < 6 => '清晨',
        >= 20 => '夜间',
        _ => '平峰',
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(title: const Text('发车时刻表')),
      body: PageWidth(
        SafeArea(
          child: FutureBuilder(
            future: request,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Message(
                    errorText(snap.error),
                    retry: () => setState(() => request = query()),
                  ),
                );
              }
              final d = snap.requireData;
              final line = d.line;
              final days = d.originHistory;
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  Text(
                    line.label,
                    style: context.fonts.headlineSmall!.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${line.start} → ${line.end}',
                    style: context.fonts.bodyLarge,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '首班 ${line.first.isEmpty ? '—' : line.first}     末班 ${line.last.isEmpty ? '—' : line.last}',
                    style: context.fonts.titleMedium!.copyWith(
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Divider(color: colors.outlineVariant),
                  if (days.isEmpty)
                    const Message('暂无始发站分时记录', icon: Icons.schedule_rounded)
                  else ...[
                    const SizedBox(height: 12),
                    Text(
                      '始发站历史记录',
                      style: context.fonts.titleMedium!.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '以下为始发站历史到站时间，仅供参考。当天发车以实际调度为准。',
                      style: context.fonts.bodyMedium!.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      children: [
                        for (final (i, day) in days.indexed)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(
                              '${day.date.substring(0, 4)}-${day.date.substring(4, 6)}-${day.date.substring(6)}',
                            ),
                            selected: i == selected,
                            onSelected: (_) => setState(() => selected = i),
                          ),
                      ],
                    ),
                    AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 210),
                      child: Column(
                        key: ValueKey(selected),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final band in days[selected].bands) ...[
                            const SizedBox(height: 20),
                            Wrap(
                              spacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  bandTitle(band),
                                  style: context.fonts.titleMedium!.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  band.start == band.end
                                      ? band.start
                                      : '${band.start} – ${band.end}',
                                  style: context.fonts.bodySmall!.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final t in band.times)
                                  Container(
                                    decoration: BoxDecoration(
                                      color: band.tag.endsWith('_peak')
                                          ? colors.primary.withValues(
                                              alpha: .08,
                                            )
                                          : colors.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      t,
                                      style: context.fonts.bodyMedium!.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: band.tag.endsWith('_peak')
                                            ? colors.primary
                                            : colors.onSurface,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
