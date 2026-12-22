part of 'main.dart';

/// A single clock for the entire first frame. Results that arrive after the
/// entrance and rows recycled by the list are immediately at rest.
class _Rise extends StatelessWidget {
  const _Rise(this.clock, this.index, this.child);
  final Animation<double> clock;
  final int index;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final travel = index < 0 ? 145.0 : (height * .84).clamp(300.0, 860.0);
    final delay = index < 0 ? .22 : index.clamp(0, 7) * .03;
    return AnimatedBuilder(
      animation: clock,
      child: child,
      builder: (context, content) {
        final t = ((clock.value - delay) / .78).clamp(0.0, 1.0);
        final eased = const Cubic(.30, .06, .24, 1.025).transform(t);
        return Transform.translate(
          offset: Offset(0, travel * (1 - eased)),
          child: Opacity(
            opacity: Curves.easeInOut.transform((t * 2.8).clamp(0.0, 1.0)),
            child: content,
          ),
        );
      },
    );
  }
}

Route<void> _lineRoute(BuildContext context, RouteRow row, LinePage page) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final box = context.findRenderObject() as RenderBox;
  Rect bounds() => box.localToGlobal(Offset.zero) & box.size;
  final initial = bounds();
  // When a keyboard closes or the list shifts, use the row's current bounds
  // for the return trip. A recycled list cell may belong to a different line.
  Rect origin() {
    if (!context.mounted ||
        !box.attached ||
        !box.hasSize ||
        (context.widget as RouteRow).line.key != row.line.key) {
      return initial;
    }
    return bounds();
  }

  return PageRouteBuilder<void>(
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 510),
    reverseTransitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 405),
    allowSnapshotting: false,
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, animation, _, child) => reduced
        ? child
        : _LineReveal(
            row: row,
            origin: origin,
            animation: animation,
            child: child,
          ),
  );
}

/// One material surface owns both faces. During flight, keep the content at
/// its final layout size so the map never receives intermediate viewports.
class _LineReveal extends StatefulWidget {
  const _LineReveal({
    required this.row,
    required this.origin,
    required this.animation,
    required this.child,
  });
  final RouteRow row;
  final Rect Function() origin;
  final Animation<double> animation;
  final Widget child;
  @override
  State<_LineReveal> createState() => _LineRevealState();
}

class _LineRevealState extends State<_LineReveal> {
  late final reveal = CurvedAnimation(
    parent: widget.animation,
    curve: const Cubic(.32, .06, .22, 1),
    reverseCurve: const Cubic(.42, .04, .40, 1),
  );
  late final initial = widget.origin();
  @override
  void dispose() {
    reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    return AnimatedBuilder(
      animation: reveal,
      child: widget.child,
      builder: (context, child) {
        final t = reveal.value;
        final from = widget.animation.status == AnimationStatus.reverse
            ? widget.origin()
            : initial;
        final start = from.overlaps(screen)
            ? from
            : Rect.fromCenter(
                center: screen.center,
                width: screen.width * .9,
                height: 72,
              );
        final rect = Rect.lerp(start, screen, t)!;
        // Slight lift at the sides makes the outline legible even when the
        // source row and the destination are both edge to edge.
        final lift = 4 * t * (1 - t);
        final bounds = Rect.fromLTRB(
          rect.left + 10 * lift,
          rect.top,
          rect.right - 10 * lift,
          rect.bottom,
        );
        final radius =
            30 * Curves.easeOut.transform((lift * 1.9).clamp(0.0, 1.0));
        final face = const Interval(
          .14,
          .64,
          curve: Curves.easeInOut,
        ).transform(t);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: bounds,
              child: Material(
                key: const ValueKey('line-reveal'),
                animationDuration: Duration.zero,
                color: context.colors.surface,
                surfaceTintColor: Colors.transparent,
                shadowColor: Colors.black45,
                elevation: lift * 14,
                borderRadius: BorderRadius.circular(radius),
                clipBehavior: t == 1 ? Clip.none : Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    OverflowBox(
                      alignment: Alignment.topCenter,
                      minWidth: screen.width,
                      maxWidth: screen.width,
                      minHeight: screen.height,
                      maxHeight: screen.height,
                      child: Transform.translate(
                        offset: Offset(0, (1 - face) * 24),
                        child: Opacity(opacity: face, child: child),
                      ),
                    ),
                    if (face < 1)
                      Positioned(
                        top: (bounds.height - start.height) * .43,
                        left: (bounds.width - start.width) / 2,
                        width: start.width,
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: Opacity(
                              opacity: 1 - face,
                              child: widget.row,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
