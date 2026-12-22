import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

/// Extents are in logical pixels. The drag never passes through an animation.
/// Only the release uses the spring, including the release velocity.
class PanelMotion {
  PanelMotion(TickerProvider vsync)
    : height = AnimationController.unbounded(vsync: vsync) {
    scroll = _PanelScrollController(this);
  }
  final AnimationController height;
  late final ScrollController scroll;
  double min = 0, mid = 0, max = 0;
  bool reduced = false;
  Timer? _wheelTimer;

  // Capture the real down timestamp. Flutter's drag start arrives only after
  // touch slop and can have the same timestamp as the first drag update.
  Duration? _downTime;
  int interaction = 0;
  Widget listGestures(Widget child) => Listener(
    onPointerDown: (e) {
      interaction++;
      _downTime = e.timeStamp;
    },
    onPointerPanZoomStart: (_) {
      interaction++;
      _downTime = null;
    },
    onPointerSignal: (_) => interaction++,
    child: child,
  );

  void layout(double available, double bottom, bool disableAnimations) {
    reduced = disableAnimations;
    final minimum = (100 + bottom).clamp(1.0, available * .42);
    if (available == max && min == minimum) return;
    final open = max > 0 && height.value >= max - 1;
    final closed = max > 0 && height.value <= min + 1;
    max = available;
    min = minimum;
    mid = ((available + 64) * .62).clamp(min + 1, available * .8);
    height.value = open
        ? max
        : closed
        ? min
        : mid;
  }

  final _rows = <int, GlobalKey>{};
  GlobalKey rowKey(int index) => _rows.putIfAbsent(index, () => GlobalKey());

  double? rowCenter(int index, RenderBox viewport) {
    final row = _rows[index]?.currentContext?.findRenderObject() as RenderBox?;
    if (row == null || !row.attached || !row.hasSize) return null;
    return row
        .localToGlobal(Offset(0, row.size.height / 2), ancestor: viewport)
        .dy;
  }

  int _reveal = 0;
  // A tap may target an unbuilt station (map / nearest) or a row that will
  // leave the viewport as the sheet settles. Use real row geometry, including
  // transfer badges, skipped stops, live predictions and large text.
  void revealStation(int index, int count, double bottom) {
    if (index < 0) return;
    final request = ++_reveal;
    final touch = interaction;
    // When folding from full height the destination can be beyond the
    // current scroll limit. Follow the sheet's spring after each layout,
    // using that frame's actual limits rather than starting a second fling.
    void follow(double origin, double target, double extent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (request != _reveal || touch != interaction || !scroll.hasClients) {
          return;
        }
        final active = height.isAnimating;
        final t = active
            ? (1 - (height.value - mid) / extent).clamp(0.0, 1.0)
            : 1.0;
        final offset = (origin + (target - origin) * t).clamp(
          0.0,
          scroll.position.maxScrollExtent,
        );
        if ((scroll.offset - offset).abs() > .2) scroll.jumpTo(offset);
        if (active) follow(origin, target, extent);
      });
    }

    void align(int attempt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (request != _reveal || touch != interaction || !scroll.hasClients) {
          return;
        }
        final p = scroll.position;
        final row =
            _rows[index]?.currentContext?.findRenderObject() as RenderBox?;
        if (row == null || !row.attached || !row.hasSize) {
          // Seek once by fraction, then correct with the nearest laid out
          // child. SliverList estimates the total extent for variable rows.
          if (attempt >= 5 || count < 2) return;
          var offset = p.maxScrollExtent * index / (count - 1);
          if (attempt > 0) {
            final built = _rows.keys.where(
              (i) => _rows[i]!.currentContext != null,
            );
            if (built.isEmpty) return;
            final closest = built.reduce(
              (a, b) => (a - index).abs() < (b - index).abs() ? a : b,
            );
            final anchor = _rows[closest]!.currentContext!.findRenderObject()!;
            offset =
                RenderAbstractViewport.of(
                  anchor,
                ).getOffsetToReveal(anchor, 0).offset +
                (index - closest) *
                    (p.maxScrollExtent + p.viewportDimension) /
                    count;
          }
          scroll.jumpTo(offset.clamp(0.0, p.maxScrollExtent));
          align(attempt + 1);
          return;
        }
        final start = RenderAbstractViewport.of(
          row,
        ).getOffsetToReveal(row, 0).offset;
        final shrinking = (height.value - mid).clamp(0.0, max);
        final available = (p.viewportDimension - shrinking - bottom).clamp(
          0.0,
          p.viewportDimension,
        );
        final relative = start - p.pixels;
        if (relative >= 0 && relative + row.size.height <= available) return;
        final space = (available - row.size.height).clamp(0.0, available);
        final target = (start - space * .42).clamp(
          0.0,
          p.maxScrollExtent + shrinking,
        );
        if (shrinking > 1 && height.isAnimating) {
          follow(p.pixels, target, shrinking);
        } else if (reduced) {
          scroll.jumpTo(target.clamp(0.0, p.maxScrollExtent));
        } else {
          scroll.animateTo(
            target,
            duration: const Duration(milliseconds: 385),
            curve: const Cubic(.24, .58, .24, 1),
          );
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    align(0);
  }

  void resetList() {
    if (scroll.hasClients && scroll.offset != 0) scroll.jumpTo(0);
  }

  void start() {
    _wheelTimer?.cancel();
    height.stop();
  }

  // Positive deltas expand the sheet. Return the unused pixels to the list.
  double drag(double pixels) {
    start();
    final initial = height.value;
    height.value = (initial + pixels).clamp(min, max);
    return pixels - (height.value - initial);
  }

  void settle([double velocity = 0]) {
    final v = velocity.clamp(-1900.0, 1900.0);
    final projected = height.value + v * .095;
    final target = projected < (min + mid) * .5
        ? min
        : projected < (mid + max) * .5
        ? mid
        : max;
    moveTo(target, velocity: v);
  }

  void moveTo(double target, {double velocity = 0}) {
    start();
    if (reduced || (target - height.value).abs() < .5) {
      height.value = target;
      return;
    }
    height.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(mass: 1, stiffness: 360, ratio: .96),
        height.value,
        target,
        velocity,
        tolerance: const Tolerance(distance: .2, velocity: 2),
        snapToEnd: true,
      ),
    );
  }

  Widget wheelRegion(Widget child, {bool header = false}) {
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        final dy = event.scrollDelta.dy;
        if (dy == 0) return;
        if (!header && scroll.hasClients) {
          if (dy > 0 && scroll.position.maxScrollExtent > 0 ||
              dy < 0 && scroll.offset > 0) {
            return;
          }
        }
        if (dy > 0 && height.value >= max || dy < 0 && height.value <= min) {
          return;
        }
        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
          interaction++;
          drag(dy);
          _wheelTimer = Timer(const Duration(milliseconds: 110), settle);
        });
      },
      child: child,
    );
  }

  Widget draggable(Widget child) => wheelRegion(
    GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: (_) {
        interaction++;
        start();
      },
      onVerticalDragUpdate: (d) => drag(-d.delta.dy),
      onVerticalDragEnd: (d) => settle(-(d.primaryVelocity ?? 0)),
      onVerticalDragCancel: () => settle(),
      child: child,
    ),
    header: true,
  );

  void dispose() {
    _reveal++;
    _wheelTimer?.cancel();
    height.dispose();
    scroll.dispose();
  }
}

class _PanelScrollController extends ScrollController {
  final PanelMotion motion;
  _PanelScrollController(this.motion);
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _PanelPosition(
    motion,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _PanelPosition extends ScrollPositionWithSingleContext {
  final PanelMotion motion;
  _PanelPosition(
    this.motion, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });
  bool _movingSheet = false;
  bool _decided = false;
  double _pending = 0;
  ScrollDragController? _drag;
  static const _expandSpeed = 820.0;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    _movingSheet = _decided = false;
    _pending = 0;
    motion.start();
    final drag = super.drag(details, dragCancelCallback);
    _drag = drag is ScrollDragController ? drag : null;
    return drag;
  }

  @override
  void applyUserOffset(double delta) {
    if (delta == 0) return;
    if (!_decided) {
      final h = motion.height.value;
      final atMiddle = (h - motion.mid).abs() < 1;
      _movingSheet = delta < 0
          ? h < motion.max - .5
          : pixels <= 0 && h > motion.min;
      if (atMiddle && delta < 0 && maxScrollExtent > 0) {
        final details = _drag?.lastDetails;
        final now = details is DragUpdateDetails
            ? details.sourceTimeStamp
            : null;
        final down = motion._downTime;
        final micros = now == null || down == null
            ? 0
            : (now - down).inMicroseconds;
        // Android touch slop varies by device. Sample the first ~20 logical
        // pixels, including any delta the recognizer buffered before winning.
        // Release slowly moving fingers to the list within one short frame.
        _pending += delta;
        if (_pending.abs() < 20 && micros > 0 && micros < 24000) return;
        delta = _pending;
        _pending = 0;
        _movingSheet = micros > 0 && -delta * 1e6 / micros >= _expandSpeed;
      }
      _decided = true;
    }
    if (!_movingSheet) {
      super.applyUserOffset(delta);
      return;
    }
    final rest = motion.drag(-delta);
    if (rest > 0) super.applyUserOffset(-rest);
  }

  @override
  void goBallistic(double velocity) {
    _drag = null;
    if (_movingSheet) {
      _movingSheet = false;
      if (motion.height.value < motion.max || velocity <= 0) {
        super.goBallistic(0);
        motion.settle(velocity);
        return;
      }
    }
    super.goBallistic(velocity);
  }
}
