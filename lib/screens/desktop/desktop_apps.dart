import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/desktop_window.dart';
import '../../services/windows_programs.dart';
import '../../state/app_state.dart';
import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/icons.dart';
import 'desktop_widgets.dart';

/// Manual clients choose the proxy themselves. Do not enumerate programs or
/// imply that the saved TUN rules apply to this mode.
class LocalProxyApps extends StatelessWidget {
  const LocalProxyApps({super.key, required this.onSettings});
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final address = s.localEndpoint;
    return ListView(
      children: [
        DeskTitle(
          'Приложения',
          actions: [
            DeskButton('Изменить порт', onSettings, icon: HopperIcons.gear),
          ],
        ),
        const SizedBox(height: 20),
        const SectionLabel('Ручная настройка прокси'),
        const SizedBox(height: 10),
        GroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          address,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'HTTP или SOCKS5 · без логина и пароля',
                          style: TextStyle(color: c.muted, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                  DeskButton(
                    'Копировать адрес',
                    () => copyLocalAddress(context, address),
                    icon: HopperIcons.copy,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Включите Hopper на главной, затем откройте настройки прокси в нужной программе. '
          'Если адрес и порт вводятся отдельно, укажите 127.0.0.1 и ${s.effectiveLocalPort}. '
          '${s.connectMode == ConnectMode.system ? 'В режиме «Системный» Hopper также настраивает прокси GNOME.' : 'Остальные программы продолжат работать как раньше.'}',
          style: TextStyle(color: c.muted, height: 1.45, fontSize: 14),
        ),
        const SizedBox(height: 20),
        _TerminalProxy(address: address),
      ],
    );
  }
}

class _TerminalProxy extends StatelessWidget {
  const _TerminalProxy({required this.address});
  final String address;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final command =
        'export http_proxy=http://$address https_proxy=http://$address '
        'all_proxy=socks5h://$address no_proxy=localhost,127.0.0.1,::1';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionLabel('В терминале'),
        const SizedBox(height: 8),
        GroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(
                    command,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DeskButton('Скопировать команду', () async {
                      try {
                        await Clipboard.setData(ClipboardData(text: command));
                        if (context.mounted) {
                          showHopperToast(context, 'Команда скопирована');
                        }
                      } on PlatformException {
                        if (context.mounted) {
                          showHopperToast(
                            context,
                            'Не удалось скопировать команду',
                          );
                        }
                      }
                    }, icon: HopperIcons.copy),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Выполните команду в новом окне терминала и запускайте программы оттуда. '
          'Это работает для программ, которые учитывают переменные прокси. '
          'Чтобы вернуть прежние настройки, закройте это окно.',
          style: TextStyle(color: c.muted, fontSize: 14, height: 1.45),
        ),
      ],
    );
  }
}

enum _ProgramFilter { all, running, selected }

class DesktopApps extends StatefulWidget {
  const DesktopApps({
    super.key,
    required this.active,
    required this.onSettings,
    this.searchFocus,
    this.loadRunning,
    this.loadInstalled,
  });
  final FocusNode? searchFocus;
  final bool active;
  final VoidCallback onSettings;
  final Future<List<String>> Function()? loadRunning;
  final Future<List<WinProgram>> Function()? loadInstalled;
  @override
  State<DesktopApps> createState() => _DesktopAppsState();
}

class _DesktopAppsState extends State<DesktopApps> with WidgetsBindingObserver {
  List<WinProgram> installed = [];
  List<String> running = [];
  final search = TextEditingController();
  var filter = _ProgramFilter.all;
  Timer? _timer;
  bool loading = false, failed = false, ready = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DesktopApps old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_visible == visible) return;
    _visible = visible;
    _sync();
  }

  void _sync() {
    _timer?.cancel();
    if (!widget.active || !_visible) return;
    _load(refresh: true);
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _load());
  }

  Future<void> _load({bool refresh = false}) async {
    if (loading) return;
    loading = true;
    try {
      final paths =
          await (widget.loadRunning?.call() ??
              Isolate.run(WindowsPrograms.running));
      if (!mounted) return;
      if (failed || !ready || !listEquals(running, paths)) {
        setState(() {
          running = paths;
          ready = true;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          failed = true;
          ready = true;
          running = [];
        });
      }
    }
    if (mounted && refresh) {
      try {
        final apps =
            await (widget.loadInstalled?.call() ??
                Isolate.run(WindowsPrograms.installed));
        if (mounted) setState(() => installed = apps);
      } catch (_) {
        // A missing registry key should not hide running or saved programs.
      }
    }
    loading = false;
  }

  void _selectOnly(String key) {
    final s = AppScope.read(context);
    s.setProgramRule(AppsMode.only, {key});
    if (filter == _ProgramFilter.selected) {
      setState(() => filter = _ProgramFilter.all);
    }
  }

  Future<void> _browse() async {
    const type = XTypeGroup(label: 'Программа Windows', extensions: ['exe']);
    final file = await openFile(acceptedTypeGroups: const [type]);
    if (!mounted || file == null) return;
    if (!file.name.toLowerCase().endsWith('.exe') ||
        !File(file.path).existsSync()) {
      showHopperToast(context, 'Выберите существующий .exe');
      return;
    }
    final s = AppScope.read(context);
    s.addCustomExe(file.path);
    final key = file.name.toLowerCase();
    if (s.appsMode == AppsMode.all) {
      _selectOnly(key);
    } else {
      s.setProgramRule(s.appsMode, {...s.pickedApps, key});
    }
    setState(() {
      filter = _ProgramFilter.selected;
      search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final all = s.appsMode == AppsMode.all;
    final query = search.text.trim().toLowerCase();
    final picked = s.pickedApps;
    final tun = s.connectMode == ConnectMode.tun;
    final programs = WindowsPrograms.merge(
      installed: installed,
      running: running,
      extraExes: s.customExes,
      selected: picked,
    );
    final count = programs.where((app) => app.running).length;
    final apps = programs.where((app) {
      if (filter == _ProgramFilter.running && !app.running) return false;
      if (filter == _ProgramFilter.selected &&
          (all || !picked.contains(app.key))) {
        return false;
      }
      return app.name.toLowerCase().contains(query) || app.key.contains(query);
    }).toList();
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final saved = !all && picked.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DeskTitle(
          'Приложения',
          actions: [
            SizedBox(
              width: wide ? 378 : 312,
              child: Segmented<AppsMode>(
                values: AppsMode.values,
                labelOf: (m) => m.label,
                selected: s.appsMode,
                onChanged: (m) {
                  if (m == AppsMode.all && filter == _ProgramFilter.selected) {
                    setState(() => filter = _ProgramFilter.all);
                  }
                  s.setProgramRule(m, picked);
                },
                dense: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (s.connectMode == ConnectMode.local) ...[
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel('Ручная настройка прокси'),
                    Text(
                      'HTTP или SOCKS5 · 127.0.0.1 и ${s.effectiveLocalPort}',
                      style: TextStyle(color: c.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              DeskButton(
                'Копировать адрес',
                () => copyLocalAddress(context, s.localEndpoint),
                height: 36,
              ),
              const SizedBox(width: 6),
              DeskButton('Изменить порт', widget.onSettings, height: 36),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (tun && DesktopWindow.canElevate)
          DeskNote(
            text: 'Для TUN нужны права администратора. После перезапуска включите подключение на главной.',
            action: 'Перезапустить',
            icon: HopperIcons.info,
            onTap: () async {
              if (!await DesktopWindow.restartElevated(s) && context.mounted) {
                showHopperToast(
                  context,
                  'Hopper остался открыт без прав администратора',
                );
              }
            },
          )
        else if (!tun && saved)
          DeskNote(
            text: 'Правило сохранено, но не действует. Для TUN нужны права администратора.',
            action: 'Применить в TUN',
            icon: HopperIcons.info,
            onTap: () => s.setProgramRule(s.appsMode, picked),
          )
        else
          Text(
            !tun
                ? 'Выбор программы переключит Hopper на TUN. Для этого нужны права администратора.'
                : switch (s.appsMode) {
                    AppsMode.all => 'Трафик всех программ идёт через TUN. Нажмите «Только» рядом с нужной программой.',
                    AppsMode.only when picked.isEmpty =>
                      'Отметьте хотя бы одну программу для подключения.',
                    AppsMode.only => 'Через прокси — отмеченные программы и их дочерние процессы. Остальные напрямую.',
                    AppsMode.except => 'Напрямую — отмеченные программы и их дочерние процессы. Остальные через прокси.',
                  },
            style: TextStyle(fontSize: 13, color: c.muted),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppSearchField(
                controller: search,
                focusNode: widget.searchFocus,
                hint: 'Найти программу или .exe',
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            DeskButton('Выбрать .exe', _browse, icon: HopperIcons.appWindow),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Segmented<_ProgramFilter>(
                values: _ProgramFilter.values,
                dense: true,
                selected: filter,
                labelOf: (f) => switch (f) {
                  _ProgramFilter.all => 'Все · ${programs.length}',
                  _ProgramFilter.running => 'Запущены · $count',
                  _ProgramFilter.selected =>
                    'Выбраны · ${all ? 0 : picked.length}',
                },
                onChanged: (f) => setState(() => filter = f),
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: 'Обновить список программ',
              child: DeskButton(
                'Обновить',
                () => _load(refresh: true),
                icon: HopperIcons.arrowsClockwise,
              ),
            ),
          ],
        ),
        if (failed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Не удалось получить запущенные процессы. Обновите список или выберите .exe.',
              style: TextStyle(color: c.warnText, fontSize: 13),
            ),
          ),
        const SizedBox(height: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: ColoredBox(
              color: c.card,
              child: apps.isEmpty
                  ? Center(
                      child: Text(
                        !ready
                            ? 'Загружаем программы…'
                            : filter == _ProgramFilter.selected && !saved
                            ? 'Пока ничего не выбрано'
                            : 'Ничего не найдено. Можно выбрать файл .exe.',
                        style: TextStyle(color: c.muted),
                      ),
                    )
                  : GridView.builder(
                      key: ValueKey((query, filter)),
                      padding: EdgeInsets.zero,
                      itemCount: apps.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: wide ? 2 : 1,
                        mainAxisExtent: 68,
                      ),
                      itemBuilder: (context, i) {
                        final app = apps[i];
                        final key = app.key;
                        final checked = !all && picked.contains(key);
                        void toggle() {
                          if (all) return _selectOnly(key);
                          final next = {...picked};
                          if (!next.remove(key)) next.add(key);
                          s.setProgramRule(s.appsMode, next);
                        }

                        return Pressable(
                          key: ValueKey(key),
                          onTap: toggle,
                          scale: .99,
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(color: c.divider),
                                right: wide && i.isEven
                                    ? BorderSide(color: c.divider)
                                    : BorderSide.none,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: app.running
                                        ? c.accentText.withValues(alpha: .13)
                                        : c.chip,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    app.name.characters.first.toUpperCase(),
                                    style: TextStyle(
                                      color: app.running
                                          ? c.accentText
                                          : c.muted,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Tooltip(
                                    message:
                                        '${app.exePath}\nПравило для ${app.exe} и дочерних процессов',
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          app.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          app.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: c.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: 'Только это приложение и его дочерние процессы',
                                  child: Pressable(
                                    onTap: () => _selectOnly(key),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        'Только',
                                        style: TextStyle(
                                          color: c.accentText,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                HopperSwitch(
                                  value: checked,
                                  compact: true,
                                  label: app.name,
                                  onChanged: (_) => toggle(),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
