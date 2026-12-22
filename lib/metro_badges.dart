import 'package:chelaile/chelaile.dart';
import 'package:flutter/material.dart';

/// Non-interactive so that tapping a transfer still selects the bus stop.
class MetroBadges extends StatelessWidget {
  final Stop stop;
  const MetroBadges(this.stop, {super.key});

  @override
  Widget build(BuildContext context) {
    final lines = stop.metroLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 5,
        children: [for (final line in lines) _MetroBadge(line)],
      ),
    );
  }
}

class _MetroBadge extends StatelessWidget {
  final MetroLine line;
  const _MetroBadge(this.line);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bg = line.rgb == null
        ? colors.surfaceContainerHighest
        : Color(0xff000000 | line.rgb!);
    // Choose the higher contrast foreground, including for yellow lines.
    final fg = bg.computeLuminance() > .179 ? Colors.black : Colors.white;
    return Semantics(
      label: '可换乘${line.fullName}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: fg.withValues(alpha: .10), width: .7),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.subway_rounded, size: 16, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  line.label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
