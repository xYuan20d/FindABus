import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, DragStartBehavior;
import 'package:chelaile/chelaile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ViewportOffset;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassTabBar, GlassTab;
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'app_update.dart';
import 'location.dart';
import 'panel_motion.dart';
import 'map_settings.dart';
import 'vehicle_icon.dart';
import 'amap_route.dart';
import 'scene.dart';
import 'route_map.dart';
import 'metro_badges.dart';

part 'home.dart';
part 'transitions.dart';
part 'detail.dart';
part 'departures.dart';
part 'fleet.dart';
part 'bus_lane.dart';
part 'arrival.dart';
part 'ride.dart';
part 'ride_ui.dart';
part 'cities.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final cities = readCities(await rootBundle.loadString('assets/cities.json'));
  try {
    final api = ChelaileClient(
      signKey: const String.fromEnvironment('SIGN_KEY'),
      dataKey: const String.fromEnvironment('DATA_KEY'),
    );
    final model = TransitModel(
      api,
      prefs,
      cities,
      updater: defaultTargetPlatform == TargetPlatform.android
          ? AndroidUpdater()
          : null,
    );
    runApp(TransitApp(model: model));
  } on BusException catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(body: Center(child: Text(e.message))),
      ),
    );
  }
}

List<City> readCities(String source) =>
    (jsonDecode(source) as List).map((e) => City.fromJson(e)).toList();

class TransitModel extends ChangeNotifier {
  final BusApi api;
  final AppUpdater? updater;
  final SharedPreferences prefs;
  late final maps = MapSettings(prefs);
  List<City> cities;
  late City city;
  final LocationProvider location;
  final DateTime Function() rideNow;
  List<NearbyStop> nearby = const [];
  NearbyStop? selected;
  DateTime? locatedAt;
  GeoPoint? _position;
  Future<GeoPoint>? _locating;
  Future<GeoPoint> locate({required bool requestPermission}) =>
      _locating ??= location
          .locate(requestPermission: requestPermission)
          .whenComplete(() => _locating = null);

  bool get hasFreshLocation =>
      locatedAt != null &&
      DateTime.now().difference(locatedAt!) <= const Duration(minutes: 10);

  Future<void> refreshPosition() async {
    if (hasFreshLocation || prefs.getBool('autoLocate') != true) return;
    final originalCity = city.id;
    try {
      final point = await locate(requestPermission: false);
      if (city.id != originalCity || hasFreshLocation) return;
      _position = point;
      locatedAt = DateTime.now();
      // Don't mix old nearby distances with the new fix.
      _nearbyCurrent = false;
    } catch (_) {
      // A route remains usable without a GPS fix.
    }
  }

  bool _nearbyCurrent = false;

  TransitModel(
    this.api,
    this.prefs,
    this.cities, {
    this.location = const DeviceLocation(),
    this.updater,
    this.rideNow = DateTime.now,
  }) {
    final cached = prefs.getString('cities');
    if (cached != null) {
      try {
        final list = readCities(cached);
        if (list.isNotEmpty) cities = list;
      } catch (_) {
        /* The bundled list is still usable. */
      }
    }
    final id = prefs.getString('city') ?? '040';
    city = cities.where((c) => c.id == id).firstOrNull ?? cities.first;
  }
  Future<void> reloadCities() async {
    final result = await api.cities();
    cities = result;
    await prefs.setString('cities', jsonEncode(result));
    notifyListeners();
  }

  void select(City value, {List<NearbyStop>? localStops, GeoPoint? position}) {
    _position = position;
    _nearbyCurrent = localStops != null;
    nearby = localStops ?? const [];
    selected = nearby.firstOrNull;
    locatedAt = localStops == null ? null : DateTime.now();
    prefs.setBool('autoLocate', localStops != null);
    city = value;
    prefs.setString('city', value.id);
    notifyListeners();
  }

  void selectStop(NearbyStop stop) {
    selected = stop;
    notifyListeners();
  }

  int? nearestOrder(List<Stop> stops) {
    if (!hasFreshLocation) return null;
    final point = _position;
    final here = point == null ? null : mapPoint(point);
    var minimum = double.infinity;
    int? result;
    for (final stop in stops) {
      if (stop.skipped || stop.order == null) continue;
      double? distance;
      if (here != null && stop.position != null) {
        final there = mapPoint(stop.position!);
        distance = Geolocator.distanceBetween(
          here.latitude,
          here.longitude,
          there.latitude,
          there.longitude,
        );
      } else if (_nearbyCurrent) {
        for (final n in nearby) {
          if (n.meters < 0) continue;
          final same =
              stop.platformId.isNotEmpty && n.stop.platformId.isNotEmpty
              ? stop.platformId == n.stop.platformId
              : stop.id.isNotEmpty && n.stop.id == stop.id;
          if (same && n.meters < (distance ?? double.infinity)) {
            distance = n.meters.toDouble();
          }
        }
      }
      if (distance != null && distance <= 1500 && distance < minimum) {
        minimum = distance;
        result = stop.order;
      }
    }
    return result;
  }

  List<BusLine> routes(String type) =>
      (prefs.getStringList('$type.${city.id}') ?? [])
          .map((s) => BusLine.fromJson(jsonDecode(s)))
          .toList();
  bool saved(BusLine line) => routes('stars').any((e) => e.key == line.key);
  void _write(String type, List<BusLine> routes) {
    prefs.setStringList(
      '$type.${city.id}',
      routes.map((e) => jsonEncode(e)).toList(),
    );
    notifyListeners();
  }

  void toggle(BusLine line) {
    final list = routes('stars');
    if (saved(line)) {
      list.removeWhere((e) => e.key == line.key);
    } else {
      list.insert(0, line);
    }
    _write('stars', list);
  }

  void record(BusLine line) {
    final list = routes('recent')
      ..removeWhere((e) => e.key == line.key)
      ..insert(0, line);
    _write('recent', list.take(30).toList());
  }

  void clearRecent() => _write('recent', []);
}

class TransitApp extends StatelessWidget {
  final TransitModel model;
  const TransitApp({super.key, required this.model});
  ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff225dee),
      brightness: brightness,
      primary: dark ? const Color(0xffa8c7ff) : const Color(0xff2058dc),
      onPrimary: dark ? const Color(0xff092957) : Colors.white,
      surface: dark ? const Color(0xff111722) : Colors.white,
      onSurface: dark ? const Color(0xffeef4ff) : const Color(0xff152037),
      onSurfaceVariant: dark
          ? const Color(0xffb3bfd4)
          : const Color(0xff59687f),
      outlineVariant: dark ? const Color(0xff313b4b) : const Color(0xffe6ebf2),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      dividerColor: colors.outlineVariant,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        titleTextStyle: ThemeData.light().textTheme.titleLarge!.copyWith(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          color: colors.onSurface,
        ),
        backgroundColor: colors.surface,
        scrolledUnderElevation: 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '随行公交',
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    home: Home(model: model),
  );
}

extension Styles on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get fonts => Theme.of(this).textTheme;
}

class Message extends StatelessWidget {
  final String title;
  final IconData icon;
  final VoidCallback? retry;
  const Message(
    this.title, {
    super.key,
    this.icon = Icons.info_outline,
    this.retry,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 42, color: context.colors.primary),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: context.fonts.bodyLarge,
        ),
        if (retry != null)
          TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh),
            label: const Text('重新加载'),
          ),
      ],
    ),
  );
}

String errorText(Object? e) => e is BusException ? e.toString() : '加载失败，请稍后再试';

class PageWidth extends StatelessWidget {
  final Widget child;
  const PageWidth(this.child, {super.key});
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: child,
    ),
  );
}
