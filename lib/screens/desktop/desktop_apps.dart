import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
        if (s.linuxDesktop)
          _TerminalProxy(address: address)
        else
          DeskNote(
            text: 'Для автоматического выбора программ нужен режим TUN и права администратора.',
            action: 'Перейти на TUN',
            icon: HopperIcons.info,
            onTap: () => s.connectMode = ConnectMode.tun,
          ),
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

class DesktopApps extends StatefulWidget {
  const DesktopApps({super.key, required this.active, this.searchFocus});
  final FocusNode? searchFocus;
  final bool active;
  @override
  State<DesktopApps> createState() => _DesktopAppsState();
}

class _DesktopAppsState extends State<DesktopApps> {
  List<WinProgram>? programs;
  final search = TextEditingController();
  bool loading = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active && programs == null) _load();
  }

  @override
  void didUpdateWidget(DesktopApps old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  Future<void> _load() async {
    if (loading) return;
    loading = true;
    final extra = AppScope.read(context).customExes;
    try {
      final list = await Isolate.run(
        () => WindowsPrograms.list(extraExes: extra),
      );
      if (mounted) setState(() => programs = list);
    } catch (_) {
      if (mounted) {
        setState(
          () => programs = [
            for (final path in extra)
              WinProgram(name: path.split('\\').last, exePath: path),
          ],
        );
      }
    } finally {
      loading = false;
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
    if (s.appsMode == AppsMode.all) s.appsMode = AppsMode.only;
    if (!s.pickedApps.contains(file.name.toLowerCase())) {
      s.toggleApp(file.name.toLowerCase());
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    final all = s.appsMode == AppsMode.all;
    final query = search.text.trim().toLowerCase();
    final apps = (programs ?? [])
        .where(
          (p) =>
              p.name.toLowerCase().contains(query) ||
              p.exe.toLowerCase().contains(query),
        )
        .toList();
    final picked = s.pickedApps;
    final wide = MediaQuery.sizeOf(context).width >= 970;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DeskTitle(
          'Приложения',
          actions: [
            SizedBox(
              width: wide ? 420 : 312,
              child: Segmented<AppsMode>(
                values: AppsMode.values,
                labelOf: (m) => m.label,
                selected: s.appsMode,
                onChanged: (m) => s.appsMode = m,
                dense: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(switch (s.appsMode) {
          AppsMode.only => 'Через прокси идут только отмеченные программы, остальные напрямую.',
          AppsMode.except =>
            'Отмеченные программы идут напрямую, остальные через прокси.',
          AppsMode.all => 'Правила по приложениям выключены. Выберите «Только эти» или «Кроме этих» для настройки.',
        }, style: TextStyle(fontSize: 13, color: c.muted)),
        if (s.connectMode == ConnectMode.tun && !all) ...[
          const SizedBox(height: 6),
          Text(
            'Программы определяются по имени .exe. Для DNS используются настройки Windows.',
            style: TextStyle(fontSize: 13, color: c.muted),
          ),
        ],
        if (s.connectMode != ConnectMode.tun) ...[
          const SizedBox(height: 12),
          DeskNote(
            text: 'Выбор программ работает в режиме «Весь трафик (TUN)». Сейчас включён системный прокси.',
            action: 'Переключить',
            icon: HopperIcons.info,
            onTap: () => s.connectMode = ConnectMode.tun,
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppSearchField(
                controller: search,
                focusNode: widget.searchFocus,
                hint: 'Найти программу',
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            DeskButton('Выбрать .exe', _browse, icon: HopperIcons.appWindow),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: ColoredBox(
              color: c.card,
              child: programs == null
                  ? const Center(child: CircularProgressIndicator())
                  : apps.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено. Можно выбрать файл .exe.',
                        style: TextStyle(color: c.muted),
                      ),
                    )
                  : GridView.builder(
                      key: ValueKey(query),
                      padding: EdgeInsets.zero,
                      itemCount: apps.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: wide ? 2 : 1,
                        mainAxisExtent: 65,
                      ),
                      itemBuilder: (context, i) {
                        final app = apps[i];
                        final key = app.exe.toLowerCase();
                        final checked = !all && picked.contains(key);
                        void toggle() {
                          if (all) {
                            s.appsMode = AppsMode.only;
                            if (picked.contains(key)) return;
                          }
                          s.toggleApp(key);
                        }

                        return Pressable(
                          onTap: toggle,
                          scale: .99,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: wide ? 16 : 14,
                            ),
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
                                    color: c.chip,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    app.name.characters.first.toUpperCase(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Tooltip(
                                    message: app.exePath,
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
                                          app.exe,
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
