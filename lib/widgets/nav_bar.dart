import 'package:material_ui/material_ui.dart';

import '../theme/hopper_theme.dart';
import 'common.dart';

class NavItem {
  const NavItem(this.label, this.icon, this.activeIcon);
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Нижняя панель из макета: кремовая, «таблетка» 64×32 у активной вкладки.
class HopperNavBar extends StatelessWidget {
  const HopperNavBar({
    super.key,
    required this.items,
    required this.index,
    required this.onTap,
  });

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        border: Border(top: BorderSide(color: c.line)),
      ),
      padding: EdgeInsets.fromLTRB(20, 8, 20, bottom > 0 ? bottom + 4 : 20),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth / items.length;
          return Stack(
            children: [
              AnimatedPositionedDirectional(
                duration: Motion.duration(context, Motion.tabs),
                curve: Motion.emphasized,
                start: width * index,
                top: 0,
                width: width,
                child: Center(
                  child: Container(
                    width: 64,
                    height: 32,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (i, item) in items.indexed)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == index,
                        label: item.label,
                        excludeSemantics: true,
                        child: Pressable(
                          scale: 0.94,
                          onTap: () => onTap(i),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 32,
                                child: Center(
                                  child: AnimatedSwitcher(
                                    duration: Motion.duration(
                                      context,
                                      Motion.fast,
                                    ),
                                    transitionBuilder: (child, a) =>
                                        ScaleTransition(
                                          scale: Tween(
                                            begin: .78,
                                            end: 1.0,
                                          ).animate(a),
                                          child: FadeTransition(
                                            opacity: a,
                                            child: child,
                                          ),
                                        ),
                                    child: Icon(
                                      i == index ? item.activeIcon : item.icon,
                                      key: ValueKey(i == index),
                                      size: HopperSize.icon,
                                      color: i == index
                                          ? scheme.onPrimary
                                          : c.muted,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              AnimatedDefaultTextStyle(
                                duration: Motion.duration(context, Motion.fast),
                                style: TextStyle(
                                  fontFamily: DefaultTextStyle.of(context)
                                      .style
                                      .fontFamily,
                                  fontSize: 12,
                                  height: 16 / 12,
                                  fontWeight: i == index
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                  color: i == index
                                      ? scheme.onSurface
                                      : c.muted,
                                ),
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
