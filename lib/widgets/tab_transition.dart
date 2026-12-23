import 'package:material_ui/material_ui.dart';

import 'common.dart';

/// Keep each tab mounted, including its forms and scroll positions. A layer
/// can reverse mid-transition without recreating either page.
class TabTransition extends StatelessWidget {
  const TabTransition({
    super.key,
    required this.index,
    required this.children,
    this.axis = Axis.horizontal,
  });

  final int index;
  final List<Widget> children;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final travel = axis == Axis.horizontal
        ? Offset(rtl ? -.07 : .07, 0)
        : const Offset(0, .035);
    final duration = Motion.duration(context, Motion.tabs);
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final (i, page) in children.indexed)
            TweenAnimationBuilder<double>(
              duration: duration,
              curve: Motion.emphasized,
              tween: Tween(end: i == index ? 1 : 0),
              builder: (context, value, child) {
                final active = i == index;
                final t = duration == Duration.zero
                    ? (active ? 1.0 : 0.0)
                    : value;
                return Offstage(
                  offstage: !active && t == 0,
                  child: Opacity(opacity: t * t, child: child),
                );
              },
              child: AnimatedSlide(
                duration: duration,
                curve: Motion.emphasized,
                offset: travel * (i - index).sign.toDouble(),
                child: TickerMode(
                  enabled: i == index,
                  child: ExcludeFocus(
                    excluding: i != index,
                    child: ExcludeSemantics(
                      excluding: i != index,
                      child: IgnorePointer(
                        ignoring: i != index,
                        child: RepaintBoundary(child: page),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
