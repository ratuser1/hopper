import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/desktop_window.dart';
import '../../state/app_state.dart';
import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/icons.dart';
import '../../widgets/tab_transition.dart';
import '../home_screen.dart';
import 'desktop_apps.dart';
import 'desktop_proxies.dart';
import 'desktop_settings.dart';
import 'desktop_widgets.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key});
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  static const tabs = [
    ('Главная', HopperIcons.house, HopperIcons.houseFill),
    ('Прокси', HopperIcons.hardDrives, HopperIcons.hardDrivesFill),
    ('Приложения', HopperIcons.squaresFour, HopperIcons.squaresFourFill),
    ('Настройки', HopperIcons.gear, HopperIcons.gearFill),
  ];
  static const numbers = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
  ];
  int index = 0;
  int newProxy = 0;
  int portRequest = 0;
  final _navigation = FocusNode();
  final _appSearch = FocusNode();

  @override
  void dispose() {
    _navigation.dispose();
    _appSearch.dispose();
    super.dispose();
  }

  void go(int i, {bool add = false, bool editPort = false}) {
    _navigation.requestFocus();
    setState(() {
      if (add) ++newProxy;
      if (editPort) ++portRequest;
      index = i;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final palette = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final p = s.selected;
    final ping = p == null ? '' : DesktopWindow.pingLabel(s.pingOf(p.id));
    final title = DesktopWindow.statusLabel(s.status);
    final subtitle = p == null
        ? 'Нет прокси'
        : [p.title, if (ping.isNotEmpty) ping].join(' · ');
    Widget caption(String hint, IconData icon, String action) => Tooltip(
      message: hint,
      child: InkWell(
        hoverColor: action == 'close'
            ? c.warnText.withValues(alpha: .18)
            : c.chip,
        onTap: () => DesktopWindow.command(action),
        child: SizedBox(
          width: 46,
          height: 38,
          child: Icon(icon, size: 16, color: c.muted),
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        for (var i = 0; i < tabs.length; i++)
          SingleActivator(numbers[i], control: true): () => go(i),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            go(1, add: true),
        if (index == 2 && s.perAppRouting)
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
              _appSearch.requestFocus(),
      },
      child: Scaffold(
        body: Focus(
          focusNode: _navigation,
          autofocus: true,
          child: Column(
            children: [
              if (!s.linuxDesktop)
                Material(
                  color: c.card,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (_) => DesktopWindow.command('drag'),
                          onDoubleTap: () => DesktopWindow.command('maximize'),
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.only(left: 18),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Hopper',
                              style: TextStyle(
                                color: c.muted,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      caption('Свернуть', HopperIcons.minus, 'minimize'),
                      caption(
                        'Развернуть или восстановить',
                        HopperIcons.square,
                        'maximize',
                      ),
                      caption('Закрыть', HopperIcons.x, 'close'),
                    ],
                  ),
                ),
              if (!s.linuxDesktop) Container(height: 1, color: c.line),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: wide ? 220 : 178,
                      color: c.card,
                      padding: const EdgeInsets.symmetric(
                        vertical: 16,
                        horizontal: 13,
                      ),
                      child: Column(
                        children: [
                          SizedBox(
                            height: 48.0 * tabs.length,
                            child: TweenAnimationBuilder<double>(
                              duration: Motion.duration(context, Motion.tabs),
                              curve: Motion.emphasized,
                              tween: Tween(end: index.toDouble()),
                              builder: (context, position, _) => Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned(
                                    top: 48 * position,
                                    height: 44,
                                    left: 0,
                                    right: 0,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: palette.primary,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  ),
                                  Material(
                                    type: MaterialType.transparency,
                                    child: Column(
                                      children: [
                                        for (
                                          var i = 0;
                                          i < tabs.length;
                                          i++
                                        ) ...[
                                          _TabButton(
                                            name: tabs[i].$1,
                                            icon: i == index
                                                ? tabs[i].$3
                                                : tabs[i].$2,
                                            selected: i == index,
                                            wide: wide,
                                            shortcut: 'Ctrl+${i + 1}',
                                            color: Color.lerp(
                                              c.muted,
                                              palette.onPrimary,
                                              (1 - (position - i).abs()).clamp(
                                                0,
                                                1,
                                              ),
                                            )!,
                                            onTap: () => go(i),
                                          ),
                                          const SizedBox(height: 4),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (s.windowsUpdates case final updates?)
                            ListenableBuilder(
                              listenable: updates,
                              builder: (context, _) {
                                final release = updates.available;
                                if (release == null) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: DeskButton(
                                    'Версия ${release.version}',
                                    () => go(3),
                                    icon: HopperIcons.downloadSimple,
                                    height: 38,
                                  ),
                                );
                              },
                            ),
                          Pressable(
                            onTap: () => go(0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: c.chip,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              padding: EdgeInsets.symmetric(
                                horizontal: wide ? 14 : 10,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  AnimatedContainer(
                                    duration: Motion.duration(
                                      context,
                                      Motion.medium,
                                    ),
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: s.status == ConnectionStatus.on
                                          ? const Color(0xff80a578)
                                          : s.lastError == null
                                          ? c.muted
                                          : c.warnText,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13,
                                          ),
                                        ),
                                        Text(
                                          s.lastError ?? subtitle,
                                          maxLines: s.lastError == null ? 1 : 4,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: s.lastError == null
                                                ? c.muted
                                                : c.warnText,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(width: 1, color: c.line),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 28 : 18,
                          vertical: 24,
                        ),
                        child: TabTransition(
                          axis: Axis.vertical,
                          index: index,
                          children: [
                            _Dashboard(
                              title: title,
                              subtitle: subtitle,
                              go: go,
                            ),
                            DesktopProxies(
                              active: index == 1,
                              createRequest: newProxy,
                            ),
                            if (!s.perAppRouting)
                              LocalProxyApps(
                                onSettings: () => go(3, editPort: true),
                              )
                            else
                              DesktopApps(
                                active: index == 2,
                                searchFocus: _appSearch,
                                onSettings: () => go(3, editPort: true),
                              ),
                            DesktopSettings(portRequest: portRequest),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabButton extends StatefulWidget {
  const _TabButton({
    required this.name,
    required this.icon,
    required this.selected,
    required this.wide,
    required this.shortcut,
    required this.color,
    required this.onTap,
  });

  final String name, shortcut;
  final IconData icon;
  final bool selected, wide;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: widget.selected,
    button: true,
    child: Tooltip(
      message: widget.shortcut,
      waitDuration: const Duration(milliseconds: 650),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(14),
        // InkHighlight keeps its initial alpha while the pointer stays put.
        // Draw hover separately so selecting a tab clears it immediately.
        hoverColor: Colors.transparent,
        onHover: (value) => setState(() => _hovered = value),
        child: AnimatedContainer(
          duration: widget.selected
              ? Duration.zero
              : Motion.duration(context, Motion.fast),
          decoration: BoxDecoration(
            color: context.hopper.chip.withValues(
              alpha: _hovered && !widget.selected ? .55 : 0,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: widget.wide ? 16 : 10),
          child: Row(
            children: [
              Icon(widget.icon, size: 18, color: widget.color),
              SizedBox(width: widget.wide ? 12 : 8),
              Expanded(
                child: Text(
                  widget.name,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: widget.wide ? 15 : 14,
                    fontWeight: widget.selected
                        ? FontWeight.w800
                        : FontWeight.w700,
                    color: widget.color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Dashboard extends StatelessWidget {
  const _Dashboard({
    required this.title,
    required this.subtitle,
    required this.go,
  });
  final String title, subtitle;
  final void Function(int, {bool add}) go;
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final p = s.selected;
    final c = context.hopper;
    final local = s.connectMode == ConnectMode.local;
    Widget row(
      IconData icon,
      String name,
      String value,
      VoidCallback onTap, {
      IconData trailing = HopperIcons.caretRight,
    }) => Pressable(
      onTap: onTap,
      scale: .985,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: c.chip,
              child: Icon(
                icon,
                color: Theme.of(context).colorScheme.onSurface,
                size: 18,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontSize: 13,
                      color: c.muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Icon(trailing, color: c.muted, size: 18),
          ],
        ),
      ),
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: 1.1,
                        child: PowerButton(
                          status: s.status,
                          hasProxy: p != null,
                          onTap: () {
                            if (p == null) {
                              go(1, add: true);
                            } else {
                              s.toggleConnection();
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 30),
                      AnimatedSwitcher(
                        duration: Motion.duration(context, Motion.medium),
                        child: Text(
                          title,
                          key: ValueKey(title),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.lastError ??
                            (s.status == ConnectionStatus.off
                                ? p == null
                                      ? 'Нажмите, чтобы добавить первый прокси'
                                      : 'Нажмите, чтобы подключиться'
                                : subtitle),
                        textAlign: TextAlign.center,
                        maxLines: 5,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: s.lastError == null ? c.muted : c.warnText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GroupCard(
                          children: [
                            row(
                              HopperIcons.hardDrives,
                              local ? 'Сервер' : 'Прокси',
                              p == null
                                  ? 'Добавить прокси'
                                  : '${p.title} · ${p.type.label}',
                              () => go(1),
                            ),
                            if (local)
                              Tooltip(
                                message: 'Скопировать адрес прокси',
                                child: row(
                                  HopperIcons.appWindow,
                                  'Адрес · HTTP и SOCKS5',
                                  s.localEndpoint,
                                  () => copyLocalAddress(
                                    context,
                                    s.localEndpoint,
                                  ),
                                  trailing: HopperIcons.copy,
                                ),
                              )
                            else
                              row(
                                HopperIcons.squaresFour,
                                'Приложения',
                                s.connectMode == ConnectMode.system
                                    ? 'По настройкам системы'
                                    : switch (s.appsMode) {
                                        AppsMode.all => 'Все через прокси',
                                        AppsMode.only =>
                                          'Только выбранные · ${s.pickedApps.length}',
                                        AppsMode.except =>
                                          'Кроме выбранных · ${s.pickedApps.length}',
                                      },
                                () => go(2),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (s.desktopModes.length > 1) ...[
                          const SectionLabel('Режим'),
                          const SizedBox(height: 10),
                          Segmented<ConnectMode>(
                            values: s.desktopModes,
                            labelOf: (m) => m.shortLabel,
                            selected: s.connectMode,
                            onChanged: (m) => s.connectMode = m,
                            dense: true,
                          ),
                          const SizedBox(height: 12),
                        ] else ...[
                          DeskButton(
                            'Настроить приложения',
                            () => go(2),
                            icon: HopperIcons.appWindow,
                          ),
                          const SizedBox(height: 12),
                        ],
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            switch (s.connectMode) {
                              ConnectMode.system when s.linuxDesktop => 'Прокси для программ, использующих сетевые настройки GNOME.',
                              ConnectMode.local when s.linuxDesktop => 'Укажите адрес выше в настройках программы или скопируйте команду для терминала во вкладке «Приложения».',
                              ConnectMode.system => 'Программы с системным прокси Windows. Для выбора отдельных программ откройте «Приложения».',
                              ConnectMode.tun => 'Весь трафик или выбранные программы через TUN. Нужны права администратора.',
                              ConnectMode.local => 'Укажите адрес выше в нужных программах. Hopper не меняет системный прокси Windows.',
                            },
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: c.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
