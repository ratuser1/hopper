import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../widgets/icons.dart';
import '../widgets/nav_bar.dart';
import '../widgets/tab_transition.dart';
import 'apps_screen.dart';
import 'home_screen.dart';
import 'proxies_screen.dart';

/// Вкладки и нижняя панель навигации.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  static const _items = [
    NavItem('Главная', HopperIcons.house, HopperIcons.houseFill),
    NavItem('Прокси', HopperIcons.hardDrives, HopperIcons.hardDrivesFill),
    NavItem('Приложения', HopperIcons.squaresFour, HopperIcons.squaresFourFill),
  ];

  void _go(int i) {
    if (i == _index) return;
    FocusScope.of(context).unfocus();
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final perApp = AppScope.of(context).perAppRouting;
    final items = perApp ? _items : _items.sublist(0, 2);
    return PopScope(
      // «Назад» с вкладок возвращает на главную, а не закрывает приложение.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0);
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: TabTransition(
            index: _index,
            children: [
              HomeScreen(onOpenTab: _go),
              ProxiesScreen(active: _index == 1),
              if (perApp) AppsScreen(active: _index == 2),
            ],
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
