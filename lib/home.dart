part of 'main.dart';

class Home extends StatefulWidget {
  final TransitModel model;
  const Home({super.key, required this.model});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AppRelease? available;
  bool checking = false, presenting = false, background = false;
  static const _ignored = 'ignoredUpdateCode';
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) background = true;
    if (state == AppLifecycleState.resumed && background) {
      background = false;
      if (!presenting) checkUpdates();
    }
  }

  Future<void> checkUpdates() async {
    final updater = model.updater;
    if (updater == null || checking || presenting || !mounted) return;
    checking = true;
    try {
      final release = await updater.check();
      if (!mounted || release == null || presenting || background) return;
      setState(() => available = release);
      if (release.mandatory || model.prefs.getInt(_ignored) != release.code) {
        await showUpdate();
      }
    } on Exception {
      // Offline launches and an unavailable manifest must not block search.
    } finally {
      checking = false;
    }
  }

  Future<void> showUpdate() async {
    final release = available;
    if (release == null || presenting || !mounted) return;
    presenting = true;
    focus.unfocus();
    try {
      final choice = await showDialog<UpdateChoice>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UpdateDialog(release: release, updater: model.updater!),
      );
      if (!mounted) return;
      if (choice == UpdateChoice.ignore && !release.mandatory) {
        await model.prefs.setInt(_ignored, release.code);
      } else if (choice == UpdateChoice.exit) {
        await SystemNavigator.pop();
      }
    } finally {
      if (mounted) setState(() => presenting = false);
    }
  }

  late final entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1080),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      entrance.value = 1;
    }
  }

  TransitModel get model => widget.model;
  final input = TextEditingController();
  final focus = FocusNode();
  int tab = 0;
  Timer? debounce;
  int locationRequest = 0;
  bool locating = false;
  bool settings = false;
  String? locationMessage;
  Future<List<Platform>>? platforms;
  int batch = 0;
  final scroll = ScrollController();
  String get starter => [
    if (model.city.id == '006') '50路',
    if (model.city.id == '034') '49路',
    '1路',
    '2路',
    '10路',
    '8路',
  ][batch % 4];

  String query = '';
  int generation = 0;
  SearchResult? result;
  Object? error;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => checkUpdates());
    // Start the clock after layout, so cold-start work cannot consume the rise.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && entrance.isDismissed) entrance.forward();
    });

    if (model.prefs.getBool('autoLocate') == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) locate(automatic: true);
      });
    }
    search('', immediate: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debounce?.cancel();
    entrance.dispose();
    scroll.dispose();
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void search(String text, {bool immediate = false}) {
    if (scroll.hasClients && scroll.offset > 0) scroll.jumpTo(0);
    final q = text.trim();
    debounce?.cancel();
    final current = ++generation;
    setState(() {
      query = q;
      error = null;
      result = null;
      loading = true;
    });
    Future<void> run() async {
      try {
        final data = await model.api.search(
          model.city.id,
          q.isEmpty ? starter : q,
        );
        if (mounted && generation == current) {
          setState(() {
            result = data;
            loading = false;
          });
        }
      } catch (e) {
        if (mounted && generation == current) {
          setState(() {
            error = e;
            loading = false;
          });
        }
      }
    }

    if (immediate || q.isEmpty) {
      run();
    } else {
      debounce = Timer(const Duration(milliseconds: 420), run);
    }
  }

  Future<void> pickCity() async {
    focus.unfocus();
    final city = await Navigator.push<City>(
      context,
      MaterialPageRoute(builder: (_) => CityPicker(model: model)),
    );
    if (!mounted || city == null || city.id == model.city.id) return;
    locationRequest++;
    locating = false;
    locationMessage = null;
    platforms = null;
    batch = 0;
    model.select(city);
    search(input.text, immediate: true);
  }

  void choose(String q) {
    input.text = q;
    focus.unfocus();
    search(q, immediate: true);
  }

  Future<void> clearHistory() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('清空${model.city.name}的浏览记录？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (yes == true) model.clearRecent();
  }

  Future<void> locate({bool automatic = false}) async {
    final ticket = ++locationRequest;
    setState(() {
      locating = true;
      locationMessage = null;
      settings = false;
    });
    try {
      final point = await model.locate(requestPermission: !automatic);
      if (!mounted || ticket != locationRequest) return;
      final city = await model.api.localCity(point);
      if (!mounted || ticket != locationRequest) return;
      final stops = await model.api.nearby(city.id, point);
      if (!mounted || ticket != locationRequest) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (stops.isEmpty) throw const LocationIssue('附近暂无站点，请手动搜索');
      final changed = city.id != model.city.id;
      model.select(city, localStops: stops, position: point);
      fetchStation(stops.first);
      if (changed) {
        batch = 0;
        search(input.text, immediate: true);
      }
    } catch (e) {
      if (!mounted || ticket != locationRequest) return;
      setState(() {
        locationMessage = switch (e) {
          LocationIssue() => e.message,
          BusException() => e.toString(),
          _ => '暂时无法定位，请稍后重试',
        };
        settings = e is LocationIssue && e.settings;
      });
    } finally {
      if (mounted && ticket == locationRequest) {
        setState(() => locating = false);
      }
    }
  }

  void fetchStation(NearbyStop entry) {
    model.selectStop(entry);
    final future = model.api.station(
      model.city.id,
      entry.stop.id,
      platformId: entry.stop.platformId,
    );
    // A user may leave the tab before the FutureBuilder attaches.
    future.ignore();
    setState(() => platforms = future);
  }

  Future<void> chooseStop() async {
    final stop = await showModalBottomSheet<NearbyStop>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              child: Text('附近站点', style: context.fonts.titleLarge),
            ),
            for (final s in model.nearby)
              ListTile(
                selected: s == model.selected,
                leading: Icon(
                  s == model.selected
                      ? Icons.check_circle_rounded
                      : Icons.location_on_outlined,
                ),
                title: Text(s.stop.name),
                trailing: Text('${s.meters} 米'),
                onTap: () => Navigator.pop(context, s),
              ),
          ],
        ),
      ),
    );
    if (mounted && stop != null) fetchStation(stop);
  }

  Widget top() {
    final colors = context.colors;
    final isHome = tab == 0;
    final city = TextButton(
      onPressed: pickCity,
      style: TextButton.styleFrom(
        foregroundColor: colors.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(60, 48),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.location_on_rounded,
            color: colors.primary,
            size: isHome ? 25 : 19,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              model.city.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isHome ? 21 : 16,
                fontWeight: isHome ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
          Icon(Icons.keyboard_arrow_down_rounded, size: isHome ? 23 : 19),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(isHome ? 10 : 20, 8, 12, 8),
      child: isHome
          ? Row(
              children: [
                Flexible(
                  child: Align(alignment: Alignment.centerLeft, child: city),
                ),
                if (available != null && !presenting)
                  IconButton(
                    tooltip: '查看更新',
                    onPressed: showUpdate,
                    color: colors.primary,
                    icon: const Icon(Icons.download_rounded),
                  ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    tab == 1 ? '我的收藏' : '最近浏览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                      letterSpacing: .3,
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .42,
                  ),
                  child: city,
                ),
              ],
            ),
    );
  }

  Widget searchField() {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: TextField(
        controller: input,
        focusNode: focus,
        textInputAction: TextInputAction.search,
        onChanged: (text) => search(text),
        onSubmitted: choose,
        onTapOutside: (_) => focus.unfocus(),
        decoration: InputDecoration(
          filled: true,
          fillColor: colors.brightness == Brightness.dark
              ? colors.surfaceContainerHigh
              : const Color(0xfff1f4f9),
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 25,
            color: colors.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 52),
          hintText: '搜索公交线路或站点',
          hintStyle: TextStyle(color: colors.onSurfaceVariant),
          suffixIcon: input.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除搜索',
                  icon: const Icon(Icons.cancel_rounded, size: 20),
                  onPressed: () => choose(''),
                ),
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(17),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: colors.primary, width: 1.5),
            borderRadius: BorderRadius.circular(17),
          ),
        ),
      ),
    );
  }

  Widget heading(String text, {Widget? action}) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: context.fonts.titleLarge!.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );

  Widget nearbyPanel() {
    final picked = model.selected;
    if (picked != null && platforms != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 12, 0),
            child: Row(
              children: [
                Icon(
                  Icons.near_me_rounded,
                  size: 17,
                  color: context.colors.primary,
                ),
                const SizedBox(width: 6),
                Expanded(child: Text('附近站点  ${picked.meters} 米')),
                IconButton(
                  tooltip: '重新定位',
                  onPressed: locating ? null : locate,
                  icon: const Icon(Icons.my_location_outlined),
                ),
              ],
            ),
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            onTap: chooseStop,
            title: Text(
              picked.stop.name,
              style: context.fonts.titleLarge!.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            trailing: Text(
              '切换站点',
              style: TextStyle(
                color: context.colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (locating) const LinearProgressIndicator(),
          if (locationMessage != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(locationMessage!),
            ),
          FutureBuilder(
            future: platforms,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snap.hasError) {
                return Message(
                  errorText(snap.error),
                  retry: () => fetchStation(picked),
                );
              }
              final stops = snap.requireData;
              final platform =
                  stops
                      .where(
                        (p) =>
                            p.stop.platformId == picked.stop.platformId &&
                            p.services.isNotEmpty,
                      )
                      .firstOrNull ??
                  stops.where((p) => p.services.isNotEmpty).firstOrNull ??
                  stops.firstOrNull;
              if (platform == null || platform.services.isEmpty) {
                return Column(
                  children: [
                    const Message('本站台暂无线路'),
                    if (stops.length > 1)
                      TextButton.icon(
                        onPressed: () => openStation(picked.stop),
                        icon: const Icon(Icons.signpost_outlined),
                        label: const Text('查看全部站台和线路'),
                      ),
                  ],
                );
              }
              return Column(
                children: [
                  if (platform.stop.metroLines.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: MetroBadges(platform.stop),
                      ),
                    ),
                  for (final service in platform.services.take(5))
                    RouteRow(
                      model: model,
                      line: service.line,
                      order: service.order,
                    ),
                  TextButton.icon(
                    onPressed: () => openStation(picked.stop),
                    icon: const Icon(Icons.signpost_outlined),
                    label: const Text('查看全部站台和线路'),
                  ),
                ],
              );
            },
          ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Stack(
        children: [
          const Positioned.fill(child: RouteArtwork()),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 8, 24),
            child: FractionallySizedBox(
              widthFactor: .6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '附近站点',
                    style: context.fonts.headlineSmall!.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    locationMessage ?? '自动选择离你最近的站台',
                    style: TextStyle(
                      color: context.colors.onSurfaceVariant,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: locating
                        ? null
                        : () async {
                            if (settings) {
                              await openLocationSettings();
                              if (mounted) setState(() => settings = false);
                              return;
                            }
                            await locate();
                          },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      minimumSize: const Size(96, 44),
                    ),
                    icon: locating
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location_rounded, size: 18),
                    label: Text(
                      locating
                          ? '定位中'
                          : settings
                          ? '打开设置'
                          : locationMessage != null
                          ? '重新定位'
                          : '使用定位',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void openStation(Stop stop) {
    focus.unfocus();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StationPage(model: model, stop: stop),
      ),
    );
  }

  List<Widget> content() {
    if (tab != 0) {
      final saved = tab == 1;
      final list = model.routes(saved ? 'stars' : 'recent');
      return [
        if (list.isEmpty)
          Message(
            saved ? '点亮星标，收藏常坐的方向' : '查看过的线路会显示在这里',
            icon: saved ? Icons.star_outline_rounded : Icons.history_rounded,
          )
        else ...[
          if (!saved)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: clearHistory,
                icon: const Icon(Icons.delete_outline),
                label: const Text('清空记录'),
              ),
            ),
          for (final line in list) RouteRow(model: model, line: line),
        ],
      ];
    }
    final data = result;
    final lines = uniqueRoutes(data?.lines ?? []);
    final browsing = query.isEmpty;
    return [
      if (browsing) ...[
        nearbyPanel(),
        heading(
          '本市线路',
          action: TextButton.icon(
            onPressed: loading
                ? null
                : () {
                    batch++;
                    search('', immediate: true);
                  },
            icon: const Icon(Icons.autorenew_rounded, size: 18),
            label: const Text('换一批'),
          ),
        ),
      ],
      if (loading)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (error != null)
        Message(
          errorText(error),
          icon: Icons.cloud_off_outlined,
          retry: () => search(query, immediate: true),
        )
      else if (data != null) ...[
        if (lines.isEmpty && (browsing || data.stops.isEmpty))
          Message(
            browsing ? '换一批或搜索其他线路' : '${model.city.name}没有匹配的线路或站点',
            icon: Icons.search_off,
          ),
        if (!browsing && lines.isNotEmpty)
          heading(
            '线路  ${lines.length}',
            action: data.lineCount > lines.length
                ? TextButton(
                    onPressed: () {
                      focus.unfocus();
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MoreLines(model: model, query: query),
                        ),
                      );
                    },
                    child: const Text('更多线路'),
                  )
                : null,
          ),
        for (final line in lines)
          RouteRow(model: model, line: line, bidirectional: true),
        if (!browsing && data.stops.isNotEmpty) ...[
          heading('站点  ${data.stops.length}'),
          for (final stop in data.stops)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 5,
              ),
              leading: Icon(
                Icons.signpost_outlined,
                color: context.colors.primary,
              ),
              title: Text(stop.name),
              subtitle: stop.metroLines.isEmpty ? null : MetroBadges(stop),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openStation(stop),
            ),
        ],
      ],
    ];
  }

  Widget bottom() {
    final colors = context.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 356),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.25,
          child: GlassTabBar.bottom(
            tabs: const [
              GlassTab(
                icon: Icon(Icons.directions_bus_outlined),
                activeIcon: Icon(Icons.directions_bus_rounded),
                label: '查公交',
              ),
              GlassTab(
                icon: Icon(Icons.star_border_rounded),
                activeIcon: Icon(Icons.star_rounded),
                label: '收藏',
              ),
              GlassTab(icon: Icon(Icons.history_rounded), label: '最近'),
            ],
            selectedIndex: tab,
            onTabSelected: (index) {
              focus.unfocus();
              if (scroll.hasClients) scroll.jumpTo(0);
              setState(() => tab = index);
            },
            horizontalPadding: 20,
            verticalPadding: 14,
            barHeight: 64,
            barBorderRadius: 34,
            iconSize: 24,
            labelFontSize: 12,
            iconLabelSpacing: 2,
            selectedIconColor: colors.primary,
            selectedLabelColor: colors.primary,
            unselectedIconColor: colors.onSurface,
            unselectedLabelColor: colors.onSurface,
            indicatorColor: colors.primary.withValues(alpha: .13),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      final rows = [top(), if (tab == 0) searchField(), ...content()];
      return Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: PageWidth(
                SafeArea(
                  bottom: false,
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.only(
                      bottom: keyboard
                          ? 20
                          : 124 + MediaQuery.paddingOf(context).bottom,
                    ),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      for (var i = 0; i < rows.length; i++)
                        _Rise(entrance, i, rows[i]),
                    ],
                  ),
                ),
              ),
            ),
            if (!keyboard)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _Rise(
                  entrance,
                  -1,
                  SafeArea(top: false, child: bottom()),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class Star extends StatelessWidget {
  final TransitModel model;
  final BusLine line;
  const Star(this.model, this.line, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final saved = model.saved(line);
      return IconButton(
        tooltip: saved ? '取消收藏' : '收藏线路',
        onPressed: () => model.toggle(line),
        icon: Icon(
          saved ? Icons.star_rounded : Icons.star_border_rounded,
          size: 27,
          color: saved
              ? const Color(0xffe89d1e)
              : context.colors.onSurfaceVariant,
        ),
      );
    },
  );
}

class RouteRow extends StatelessWidget {
  final TransitModel model;
  final BusLine line;
  final int? order;
  final bool bidirectional;
  const RouteRow({
    super.key,
    required this.model,
    required this.line,
    this.order,
    this.bidirectional = false,
  });
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.brightness == Brightness.dark;
    final tint = dark
        ? colors.primary
        : [
            colors.primary,
            const Color(0xff058477),
            const Color(0xff7657ba),
          ][line.number.codeUnits.fold(0, (a, b) => a + b) % 3];
    return InkWell(
      onTap: () {
        FocusScope.of(context).unfocus();
        Navigator.push(
          context,
          _lineRoute(
            context,
            this,
            LinePage(model: model, line: line, order: order),
          ),
        );
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 15, 10, 15),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .09),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.directions_bus_rounded,
                    color: tint,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line.label,
                        style: context.fonts.titleMedium!.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text.rich(
                        TextSpan(
                          children: bidirectional
                              ? [
                                  TextSpan(text: line.start),
                                  const WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      child: Icon(
                                        Icons.swap_horiz_rounded,
                                        size: 17,
                                        semanticLabel: '往返',
                                      ),
                                    ),
                                  ),
                                  TextSpan(text: line.end),
                                ]
                              : [TextSpan(text: '开往 ${line.end}')],
                        ),
                        style: context.fonts.bodyMedium!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (line.description.isNotEmpty)
                        Text(line.description, style: context.fonts.bodySmall),
                    ],
                  ),
                ),
                Star(model, line),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: .7,
            indent: 78,
            endIndent: 20,
            color: colors.outlineVariant,
          ),
        ],
      ),
    );
  }
}

class MoreLines extends StatefulWidget {
  final TransitModel model;
  final String query;
  const MoreLines({super.key, required this.model, required this.query});
  @override
  State<MoreLines> createState() => _MoreLinesState();
}

class _MoreLinesState extends State<MoreLines> {
  late Future<List<BusLine>> fetch = load();
  Future<List<BusLine>> load() =>
      widget.model.api.moreLines(widget.model.city.id, widget.query);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('“${widget.query}”相关线路')),
    body: PageWidth(
      SafeArea(
        child: FutureBuilder(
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
            final lines = uniqueRoutes(snapshot.requireData);
            if (lines.isEmpty) return const Message('没有更多线路');
            return ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: lines.length,
              itemBuilder: (_, i) => RouteRow(
                model: widget.model,
                line: lines[i],
                bidirectional: true,
              ),
            );
          },
        ),
      ),
    ),
  );
}
