import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/nav_bar.dart';
import 'apps_screen.dart';
import 'home_screen.dart';
import 'proxies_screen.dart';

/// Три вкладки + нижняя панель. Вкладки живут постоянно (состояние не теряется),
/// при переключении новая проявляется с лёгким подъёмом.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  int _index = 0;
  late final _fade = AnimationController(
    vsync: this,
    duration: Motion.slow,
    value: 1,
  );

  static const _items = [
    NavItem('Главная', HopperIcons.house, HopperIcons.houseFill),
    NavItem('Прокси', HopperIcons.hardDrives, HopperIcons.hardDrivesFill),
    NavItem('Приложения', HopperIcons.squaresFour, HopperIcons.squaresFourFill),
  ];

  void _go(int i) {
    if (i == _index) return;
    FocusScope.of(context).unfocus();
    setState(() => _index = i);
    _fade.forward(from: 0);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // На Windows раздельной маршрутизации нет — вкладку «Приложения» прячем.
    final perApp = AppScope.of(context).perAppRouting;
    final items = perApp ? _items : _items.sublist(0, 2);
    final curved = CurvedAnimation(parent: _fade, curve: Motion.emphasized);
    return PopScope(
      // «Назад» с вкладок возвращает на главную, а не закрывает приложение.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0);
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.015),
                end: Offset.zero,
              ).animate(curved),
              child: IndexedStack(
                index: _index,
                children: [
                  HomeScreen(onOpenTab: _go),
                  ProxiesScreen(active: _index == 1),
                  if (perApp) const AppsScreen(),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: HopperNavBar(
          items: items,
          index: _index,
          onTap: _go,
        ),
      ),
    );
  }
}
