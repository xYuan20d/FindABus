import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:amap_kit_map/amap_kit_map.dart' as amap;
import 'package:amap_kit_map_platform_interface/amap_kit_map_platform_interface.dart'
    show AMapPrivacyStatement;
import 'package:chelaile/chelaile.dart';
import 'package:coordtransform_dart/coordtransform_dart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'map_settings.dart';
import 'vehicle_icon.dart';

/// AMap expects GCJ-02. The transit API returns WGS route geometry and
/// separate WGS station fields. Only transform the WGS values.
amap.LatLng mapPoint(GeoPoint point) {
  if (point.system == CoordinateSystem.gcj) {
    return amap.LatLng(point.latitude, point.longitude);
  }
  final xy = CoordinateTransformUtil.wgs84ToGcj02(
    point.longitude,
    point.latitude,
  );
  return amap.LatLng(xy[1], xy[0]);
}

class MapFrame {
  final Size size;
  final int zoom;
  final Offset _center;
  MapFrame._(this.size, this.zoom, this._center);
  // World pixel coordinates at zoom 0, before scaling by 2^zoom.
  static Offset _world(amap.LatLng p) {
    final lat = p.latitude.clamp(-85.0, 85.0) * math.pi / 180;
    return Offset(
      (p.longitude + 180) * 256 / 360,
      128 * (1 - math.log(math.tan(math.pi / 4 + lat / 2)) / math.pi),
    );
  }

  amap.LatLng get center => _fromWorld(_center);
  static amap.LatLng _fromWorld(Offset point) {
    final n = math.pi * (1 - point.dy / 128);
    return amap.LatLng(
      math.atan((math.exp(n) - math.exp(-n)) * .5) * 180 / math.pi,
      point.dx * 360 / 256 - 180,
    );
  }

  factory MapFrame.fit(Iterable<amap.LatLng> points, Size size, double top) {
    final bounds = points
        .map(_world)
        .map((p) => Rect.fromPoints(p, p))
        .reduce((a, b) => a.expandToInclude(b));
    final scale = math.min(
      math.max(30, size.width - 86) / math.max(.0001, bounds.width),
      math.max(32, size.height - top - 96) / math.max(.0001, bounds.height),
    );
    final zoom = (math.log(scale) / math.ln2).floor().clamp(3, 17);
    final offset = Offset(0, (top - 32) / 2);
    return MapFrame._(
      size,
      zoom,
      bounds.center - offset / (1 << zoom).toDouble(),
    );
  }
  Offset pixel(amap.LatLng point) =>
      size.center(Offset.zero) +
      (_world(point) - _center) * (1 << zoom).toDouble();
  amap.CameraPosition get camera =>
      amap.CameraPosition(target: center, zoom: zoom.toDouble());
}

/// A pose is expressed at the centre of the uncovered rectangle, not at
/// the native view's centre. This avoids a jump when the sheet covers it.
class RoutePose {
  final Offset world;
  final double zoom;
  const RoutePose(this.world, this.zoom);

  RoutePose lerp(RoutePose end, double t) => RoutePose(
    Offset.lerp(world, end.world, t)!,
    zoom + (end.zoom - zoom) * t,
  );

  amap.LatLng get target => MapFrame._fromWorld(world);
}

class RouteViewport {
  final Rect bounds;
  final Size surface;
  final double top;
  final double tileScale;
  final double overlap;

  RouteViewport(
    this.bounds,
    this.surface,
    this.top, {
    this.tileScale = 1,
    this.overlap = 0,
  });

  static Rect boundsOf(Iterable<amap.LatLng> points) => points
      .map(MapFrame._world)
      .map((p) => Rect.fromPoints(p, p))
      .reduce((a, b) => a.expandToInclude(b));

  double _height(double visible) => visible.clamp(top + 92, surface.height);
  double _density(double zoom) => tileScale * math.pow(2.0, zoom).toDouble();

  RoutePose overview(double visible) {
    final x = math.max(32, surface.width - 78) / math.max(.0001, bounds.width);
    final y =
        math.max(32, _height(visible) - top - 88) /
        math.max(.0001, bounds.height);
    final zoom = math.log(math.min(x, y) / tileScale) / math.ln2;
    return RoutePose(bounds.center, zoom.clamp(3.0, 15.0));
  }

  RoutePose station(amap.LatLng point) {
    // A neighbourhood, with adjacent stops still visible. Keep the zoom
    // unchanged when switching stops or moving the bottom sheet.
    final base = overview(surface.height * .38).zoom;
    final zoom = (base + 2.6).clamp(13.5, 15.0);
    return RoutePose(MapFrame._world(point), zoom);
  }

  double _anchorOffset(double visible) =>
      (surface.height - _height(visible) + top - 30) / 2 - overlap;

  amap.CameraPosition camera(RoutePose pose, double visible) {
    final centre =
        pose.world - Offset(0, _anchorOffset(visible) / _density(pose.zoom));
    return amap.CameraPosition(
      target: MapFrame._fromWorld(centre),
      zoom: pose.zoom,
    );
  }

  RoutePose fromCamera(amap.CameraPosition camera, double visible) => RoutePose(
    MapFrame._world(camera.target) +
        Offset(0, _anchorOffset(visible) / _density(camera.zoom)),
    camera.zoom,
  );
}

enum _Pin {
  stop,
  start,
  end,
  picked,
  bus,
  single,
  doubleDeck,
  ridingBus,
  ridingSingle,
  ridingDoubleDeck;

  bool get isBus =>
      this == bus ||
      this == single ||
      this == doubleDeck ||
      isRiding;
  bool get isRiding =>
      this == ridingBus || this == ridingSingle || this == ridingDoubleDeck;
  static _Pin forDeck(VehicleDeck deck, {bool riding = false}) => switch (deck) {
    VehicleDeck.doubleDeck => riding ? ridingDoubleDeck : doubleDeck,
    VehicleDeck.single => riding ? ridingSingle : single,
    VehicleDeck.unknown => riding ? ridingBus : bus,
  };
}

class _Symbol {
  final String id;
  final _Pin type;
  final amap.LatLng point;
  final String label;
  final int? order;
  final Vehicle? vehicle;
  const _Symbol(
    this.id,
    this.type,
    this.point,
    this.label, [
    this.order,
    this.vehicle,
  ]);
  double get size => type.isRiding
      ? 40
      : type.isBus
      ? 36
      : type == _Pin.stop
      ? 12
      : 30;
}

/// Key markers by the provider's bus ID, never by station/order. Never
/// substitute the coordinates of a stop for a missing vehicle location.
Map<String, amap.LatLng> vehicleLocations(List<Vehicle> fleet) {
  final positions = <String, amap.LatLng>{};
  for (final (i, bus) in fleet.indexed) {
    final point = bus.position;
    if (point == null || (bus.syncSeconds ?? 0) > 180) continue;
    positions[bus.id.isEmpty ? 'index-$i' : bus.id] = mapPoint(point);
  }
  return positions;
}

class _Overlay {
  final List<amap.LatLng> path;
  final List<_Symbol> symbols;
  _Overlay(this.path, this.symbols);
  factory _Overlay.build(
    LineDetail d,
    List<amap.LatLng> route,
    int? selected, {
    String? ridingBusId,
  }) {
    final stops = d.stops.where((s) => s.position != null).toList();
    final path = route.length > 1
        ? route
        : stops.map((s) => mapPoint(s.position!)).toList();
    final positions = vehicleLocations(d.vehicles);
    final byId = {
      for (final (i, b) in d.vehicles.indexed)
        b.id.isEmpty ? 'index-$i' : b.id: b,
    };
    final names = {for (final s in d.stops) s.order: s.name};
    String title(Vehicle v, bool riding) {
      final stop = names[v.order];
      final time = v.time.split(' ').last;
      return [
        if (riding) '当前乘坐',
        '${v.features.deck.label}公交车',
        ...v.features.labels.where((s) => s != v.features.deck.label),
        if (stop != null) '$stop 附近',
        if (time.isNotEmpty) '$time 上报',
      ].join('  ');
    }

    return _Overlay(path, [
      for (final s in stops)
        _Symbol(
          'stop-${s.order}',
          s.order == selected
              ? _Pin.picked
              : s == stops.first
              ? _Pin.start
              : s == stops.last
              ? _Pin.end
              : _Pin.stop,
          mapPoint(s.position!),
          s.name,
          s.order,
        ),
      for (final entry in positions.entries)
        () {
          final bus = byId[entry.key]!;
          final riding = ridingBusId != null && bus.id == ridingBusId;
          return _Symbol(
            'vehicle-${entry.key}',
            _Pin.forDeck(bus.features.deck, riding: riding),
            entry.value,
            title(bus, riding),
            null,
            bus,
          );
        }(),
    ]);
  }
}

const _blue = Color(0xff2058dc);
Future<Uint8List> _makeIcon(_Pin type) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(3);
  final radius = type == _Pin.stop
      ? 6.0
      : type.isRiding
      ? 18.0
      : 15.0;
  final color = switch (type) {
    _Pin.start => const Color(0xff008969),
    _Pin.end => const Color(0xffda4847),
    _Pin.picked => const Color(0xff073589),
    _ => _blue,
  };
  final center = Offset(radius, radius);
  if (type.isBus) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(.92);
    paintVehicleBody(
      canvas,
      switch (type) {
        _Pin.doubleDeck || _Pin.ridingDoubleDeck => VehicleDeck.doubleDeck,
        _Pin.single || _Pin.ridingSingle => VehicleDeck.single,
        _ => VehicleDeck.unknown,
      },
      const Color(0xff10355c),
      Colors.white,
      riding: type.isRiding,
    );
    canvas.restore();
  } else {
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = type == _Pin.stop ? color : Colors.white,
    );
    canvas.drawCircle(
      center,
      radius - 2,
      Paint()..color = type == _Pin.stop ? Colors.white : color,
    );
    if (type != _Pin.stop) {
      final label = switch (type) {
        _Pin.start => '起',
        _Pin.end => '终',
        _Pin.picked => '上',
        _ => '',
      };
      final text = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 13,
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
      )..layout();
      text.paint(canvas, center - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (radius * 6).round(),
    (radius * 6).round(),
  );
  picture.dispose();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

final _images = Future.wait(_Pin.values.map(_makeIcon));
final _descriptors = _images.then(
  (list) => [
    for (final pin in _Pin.values)
      amap.BitmapDescriptor.bytes(
        list[pin.index],
        width: pin.isRiding
            ? 40
            : pin.isBus
            ? 36
            : pin == _Pin.stop
            ? 12
            : 30,
        height: pin.isRiding
            ? 40
            : pin.isBus
            ? 36
            : pin == _Pin.stop
            ? 12
            : 30,
      ),
  ],
);

/// The API key never passes through Image.network, cache keys, or error text.
Future<Uint8List> staticBaseMap(
  MapFrame frame,
  String key,
  http.Client client,
) async {
  final uri = Uri.https('restapi.amap.com', '/v3/staticmap', {
    'key': key,
    'location':
        '${frame.center.longitude.toStringAsFixed(6)},${frame.center.latitude.toStringAsFixed(6)}',
    'zoom': '${frame.zoom}',
    'size': '${frame.size.width.round()}*${frame.size.height.round()}',
    'scale': '2',
  });
  try {
    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 200 &&
        response.headers['content-type']?.startsWith('image/') == true &&
        response.bodyBytes.isNotEmpty) {
      return response.bodyBytes;
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final code = data['infocode']?.toString() ?? '';
    if (RegExp(r'^\d{5}$').hasMatch(code)) {
      throw BusException('高德静态地图未加载，请检查 Web 服务 Key 和权限', code);
    }
  } on BusException {
    rethrow;
  } catch (_) {}
  throw const BusException('高德静态地图暂时不可用，请检查网络或 Key');
}

class AmapRoute extends StatefulWidget {
  const AmapRoute({
    super.key,
    required this.detail,
    required this.api,
    required this.cityId,
    required this.order,
    required this.settings,
    required this.top,
    required this.visibleHeight,
    this.overlap = 0,
    required this.focusRequest,
    required this.onSelect,
    required this.onFailure,
    this.ridingBusId,
    this.onToggleRide,
  });
  final LineDetail detail;
  final String cityId;
  final BusApi api;
  final MapSettings settings;
  final int? order;
  final double top, visibleHeight, overlap;
  final int focusRequest;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onFailure;
  final String? ridingBusId;
  final ValueChanged<Vehicle>? onToggleRide;
  @override
  State<AmapRoute> createState() => _AmapRouteState();
}

class _AmapRouteState extends State<AmapRoute>
    with SingleTickerProviderStateMixin {
  // The native view is sized once. Only its bottom alignment and camera
  // change while dragging. Keep a single channel call in flight and coalesce
  // subsequent requests to the newest one.
  late final spring = AnimationController.unbounded(vsync: this)
    ..addListener(_tick);
  late Rect routeBounds;
  Size? surfaceSize;
  RoutePose? _pose, _start;
  amap.CameraPosition? _pending, _manual;
  bool _sending = false;
  bool _focus = false;
  bool _ready = false;
  double _tileScale = 1;
  Widget? _native;

  RouteViewport get viewport => RouteViewport(
    routeBounds,
    surfaceSize!,
    widget.top,
    tileScale: _tileScale,
    overlap: widget.overlap,
  );

  RoutePose destination() {
    final selected = _focus
        ? overlay!.symbols
              .where((s) => s.order == widget.order && s.order != null)
              .firstOrNull
        : null;
    return selected == null
        ? viewport.overview(widget.visibleHeight)
        : viewport.station(selected.point);
  }

  void _tick() {
    if (!mounted || !_ready || _start == null) return;
    drawPose(_start!.lerp(destination(), spring.value));
  }

  void drawPose(RoutePose pose) {
    _pose = pose;
    _pending = viewport.camera(pose, widget.visibleHeight);
    if (!_sending) unawaited(flushCamera());
  }

  Future<void> flushCamera() async {
    _sending = true;
    try {
      while (mounted && controller != null && _pending != null) {
        final current = _pending!;
        _pending = null;
        await controller!.moveCamera(
          amap.CameraUpdate.newCameraPosition(current),
        );
      }
    } on PlatformException {
      if (mounted) fail('地图视角更新失败，已切回示意图');
    } finally {
      _sending = false;
    }
  }

  Timer? intro;
  void startSpring({bool entering = false}) {
    intro?.cancel();
    if (!_ready || !mounted) return;
    spring.stop();
    final end = destination();
    _start = _manual == null
        ? _pose
        : viewport.fromCamera(_manual!, widget.visibleHeight);
    _manual = null;
    if (_start == null || MediaQuery.disableAnimationsOf(context)) {
      drawPose(end);
      return;
    }
    spring.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: entering ? 46 : 120,
          ratio: .94,
        ),
        0,
        1,
        0,
        snapToEnd: true,
        tolerance: const Tolerance(distance: .0005, velocity: .002),
      ),
    );
  }

  Future<void> created(amap.AmapMapController c) async {
    controller = c;
    // AMap devices use different native tile sizes. Measure the actual
    // longitude span at the initial zoom before fitting either dimension.
    try {
      final region = await c.getVisibleRegion();
      if (!mounted) return;
      final degrees = region.northeast.longitude - region.southwest.longitude;
      final factor =
          surfaceSize!.width * 360 / (256 * degrees * math.pow(2, _pose!.zoom));
      if (factor.isFinite && factor > .35 && factor < 3) _tileScale = factor;
    } catch (_) {
      /* The platform can report bounds only after its first frame. */
    }
    if (!mounted) return;
    _ready = true;
    if (_focus || MediaQuery.disableAnimationsOf(context)) {
      startSpring();
    } else if (_manual == null) {
      // Android's map-ready event can precede the first rendered tile frame.
      intro = Timer(
        const Duration(milliseconds: 400),
        () => startSpring(entering: true),
      );
    }
  }

  void handlePointer(PointerDownEvent event) {
    intro?.cancel();
    spring.stop();
    _pending = null;
    _manual = viewport.camera(_pose!, widget.visibleHeight);
  }

  void surfaceChanged(Size next) {
    if (surfaceSize == next) return;
    final first = surfaceSize == null;
    surfaceSize = next;
    if (first) {
      final fit = viewport.overview(widget.visibleHeight);
      _pose = RoutePose(fit.world, math.max(3, fit.zoom - 1.45));
    } else if (_ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) startSpring();
      });
    }
  }

  List<Uint8List>? images;
  List<amap.BitmapDescriptor>? descriptors;
  List<amap.LatLng> track = const [];
  _Overlay? overlay;
  MapFrame? frame;
  amap.AmapMapController? controller;
  Timer? resize;
  Size? size;
  final http.Client client = http.Client();
  Uint8List? raster;
  int generation = 0;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final line = widget.detail.line;
      try {
        track = (await widget.api.route(widget.cityId, line.id))
            .map(mapPoint)
            .toList(growable: false);
      } on BusException {
        track = const [];
      }
      if (!mounted) return;
      final icons = await _images;
      final bitmaps = await _descriptors;
      if (!mounted) return;
      descriptors = bitmaps;
      rebuildOverlay();
      if (overlay!.path.isEmpty) {
        fail('这条线路没有可用坐标，已显示示意图');
        return;
      }
      if (track.isEmpty) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('暂无道路轨迹，已用站点连线表示走向')));
      }
      routeBounds = RouteViewport.boundsOf(overlay!.path);
      setState(() => images = icons);
    } catch (_) {
      fail('高德地图初始化失败，已显示示意图');
    }
  }

  void rebuildOverlay() {
    overlay = _Overlay.build(
      widget.detail,
      track,
      widget.order,
      ridingBusId: widget.ridingBusId,
    );
    _native = null;
  }

  @override
  void didUpdateWidget(AmapRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (images != null &&
        (oldWidget.detail != widget.detail ||
            oldWidget.order != widget.order ||
            oldWidget.ridingBusId != widget.ridingBusId)) {
      rebuildOverlay();
    }
    if (widget.settings.desktop) return;
    if (widget.focusRequest != oldWidget.focusRequest) {
      _focus = true;
      startSpring();
    } else if (_ready && oldWidget.visibleHeight != widget.visibleHeight) {
      intro?.cancel();
      _manual = null;
      if (spring.isAnimating) {
        _tick();
      } else {
        drawPose(destination());
      }
    }
  }

  void fail(String message) {
    if (!mounted || failed) return;
    failed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFailure(message);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void scheduleFit(Size next) {
    if (size == next || next.height < widget.top + 65) return;
    size = next;
    final ticket = ++generation;
    resize?.cancel();
    resize = Timer(
      frame == null ? Duration.zero : const Duration(milliseconds: 240),
      () async {
        if (!mounted || overlay!.path.isEmpty) return;
        final actual = widget.settings.desktop
            ? Size(
                next.width.roundToDouble().clamp(1, 1024),
                next.height.roundToDouble().clamp(1, 1024),
              )
            : next;
        final fit = MapFrame.fit(overlay!.path, actual, widget.top);
        try {
          final bytes = await staticBaseMap(
            fit,
            widget.settings.credential!,
            client,
          );
          if (!mounted || ticket != generation) return;
          raster = bytes;
          if (mounted && ticket == generation) setState(() => frame = fit);
        } on BusException catch (e) {
          if (ticket == generation) fail(e.toString());
        } catch (_) {
          if (ticket == generation) fail('高德地图加载失败，已显示示意图');
        }
      },
    );
  }

  void tapMarker(_Symbol pin) {
    if (pin.order != null) {
      widget.onSelect(pin.order!);
      return;
    }
    final bus = pin.vehicle;
    final canRide =
        bus != null && bus.id.isNotEmpty && widget.onToggleRide != null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(pin.label),
          duration: const Duration(seconds: 4),
          action: canRide
              ? SnackBarAction(
                  label: pin.type.isRiding ? '取消乘车' : '设为乘车',
                  onPressed: () => widget.onToggleRide!(bus),
                )
              : null,
        ),
      );
  }

  @override
  void dispose() {
    intro?.cancel();
    resize?.cancel();
    spring.dispose();
    _pending = null;
    controller = null;
    client.close();
    // AmapMap disposes its own controller when the platform view unmounts.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (images != null) {
          if (widget.settings.desktop) {
            scheduleFit(box.biggest);
          } else {
            surfaceChanged(box.biggest);
          }
        }
        if (images == null || (widget.settings.desktop && frame == null)) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = overlay!;
        if (widget.settings.desktop) {
          final f = frame!;
          return InteractiveViewer(
            maxScale: 4,
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox.fromSize(
                size: f.size,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Image.memory(
                        raster!,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) {
                          fail('底图未能显示，请检查高德服务权限');
                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                    Positioned.fill(
                      child: CustomPaint(painter: _TrackPainter(f, data.path)),
                    ),
                    for (final pin in data.symbols)
                      Positioned(
                        left: f.pixel(pin.point).dx - pin.size / 2,
                        top: f.pixel(pin.point).dy - pin.size / 2,
                        child: Tooltip(
                          message: pin.label,
                          child: GestureDetector(
                            onTap: () => tapMarker(pin),
                            child: Image.memory(
                              images![pin.type.index],
                              width: pin.size,
                              height: pin.size,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }
        return _native ??= RepaintBoundary(
          child: Listener(
            onPointerDown: handlePointer,
            child: amap.AmapMap(
              mapId: widget.detail.line.key,
              apiKey: widget.settings.credential!,
              privacyStatement: const AMapPrivacyStatement(
                hasContains: true,
                hasShow: true,
                hasAgree: true,
              ),
              initialCameraPosition: viewport.camera(
                _pose!,
                widget.visibleHeight,
              ),
              buildingsEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              compassEnabled: false,
              scaleControlsEnabled: false,
              onMapCreated: created,
              onCameraMove: (position) {
                if (_manual != null) _manual = position;
              },
              onCameraMoveEnd: (position) {
                if (_manual != null) _manual = position;
              },
              onError: (_) => fail('高德地图加载失败，请检查平台 Key 和应用绑定'),
              polylines: {
                if (data.path.length > 1)
                  amap.Polyline(
                    polylineId: const amap.PolylineId('route'),
                    points: data.path,
                    color: _blue,
                    width: 6,
                  ),
              },
              markers: {
                for (final pin in data.symbols)
                  amap.Marker(
                    markerId: amap.MarkerId(pin.id),
                    position: pin.point,
                    title: pin.label,
                    zIndex: pin.type.isRiding
                        ? 8
                        : pin.type.isBus
                        ? 6
                        : pin.type == _Pin.stop
                        ? 1
                        : 4,
                    anchor: const Offset(.5, .5),
                    icon: descriptors![pin.type.index],
                    consumeTapEvents: true,
                    onTap: () => tapMarker(pin),
                  ),
              },
            ),
          ),
        );
      },
    );
  }
}

class _TrackPainter extends CustomPainter {
  final MapFrame frame;
  final List<amap.LatLng> points;
  const _TrackPainter(this.frame, this.points);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final path = Path()..addPolygon(points.map(frame.pixel).toList(), false);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      path,
      paint
        ..color = Colors.white
        ..strokeWidth = 8,
    );
    canvas.drawPath(
      path,
      paint
        ..color = _blue
        ..strokeWidth = 5,
    );
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.frame != frame || old.points != points;
}
