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
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < items.length; i++)
            Semantics(
              button: true,
              selected: i == index,
              label: items[i].label,
              excludeSemantics: true,
              child: Pressable(
                scale: 0.92,
                onTap: () => onTap(i),
                child: SizedBox(
                  width: 96,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 64,
                        height: 32,
                        child: Center(
                          child: AnimatedContainer(
                            duration: Motion.slow,
                            curve: Motion.emphasized,
                            width: i == index ? 64 : 28,
                            height: 32,
                            decoration: BoxDecoration(
                              color: i == index
                                  ? scheme.primary
                                  : scheme.primary.withValues(alpha: 0),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: AnimatedSwitcher(
                              duration: Motion.medium,
                              transitionBuilder: (child, a) => ScaleTransition(
                                scale: Tween(begin: 0.7, end: 1.0).animate(
                                  CurvedAnimation(
                                    parent: a,
                                    curve: Motion.spring,
                                  ),
                                ),
                                child: FadeTransition(opacity: a, child: child),
                              ),
                              child: Icon(
                                i == index
                                    ? items[i].activeIcon
                                    : items[i].icon,
                                key: ValueKey(i == index),
                                size: HopperSize.icon,
                                color: i == index ? scheme.onPrimary : c.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedDefaultTextStyle(
                        duration: Motion.medium,
                        style: TextStyle(
                          fontFamily: DefaultTextStyle.of(context)
                              .style
                              .fontFamily,
                          fontSize: 12,
                          height: 16 / 12,
                          fontWeight: i == index
                              ? FontWeight.w800
                              : FontWeight.w700,
                          color: i == index ? scheme.onSurface : c.muted,
                        ),
                        child: Text(items[i].label),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
