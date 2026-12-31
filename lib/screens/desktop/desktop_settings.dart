import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/desktop_window.dart';
import '../../services/windows_system_proxy.dart';
import '../../state/app_state.dart';
import '../../version.dart';
import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/icons.dart';
import '../../widgets/launcher_icon_picker.dart';
import '../settings_screen.dart';
import '../check_settings.dart';
import 'desktop_widgets.dart';
import 'desktop_updates.dart';

class DesktopSettings extends StatefulWidget {
  const DesktopSettings({super.key, this.portRequest = 0});
  final int portRequest;
  @override
  State<DesktopSettings> createState() => _DesktopSettingsState();
}

class _DesktopSettingsState extends State<DesktopSettings> {
  final port = TextEditingController();
  final focus = FocusNode();
  bool invalid = false;

  @override
  void initState() {
    super.initState();
    port.text = AppScope.read(context).localPort.toString();
    focus.addListener(() {
      if (!focus.hasFocus && mounted) _commitPort();
    });
  }

  @override
  void didUpdateWidget(DesktopSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.portRequest == oldWidget.portRequest) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !focus.canRequestFocus) return;
      focus.requestFocus();
      port.selection = TextSelection(
        baseOffset: 0,
        extentOffset: port.text.length,
      );
      if (focus.context != null) {
        Scrollable.ensureVisible(focus.context!, alignment: .5);
      }
    });
  }

  void _commitPort() {
    final value = int.tryParse(port.text);
    if (value == null || value < 1 || value > 65535) {
      setState(() => invalid = true);
      showHopperToast(context, 'Укажите локальный порт от 1 до 65535');
      return;
    }
    setState(() => invalid = false);
    AppScope.read(context).localPort = value;
  }

  Future<void> _createShortcut() async {
    try {
      await DesktopWindow.command('createShortcut');
      if (mounted) {
        showHopperToast(context, 'Ярлык Hopper на рабочем столе готов');
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      showHopperToast(
        context,
        e.code == 'conflict'
            ? 'На рабочем столе уже есть другой ярлык Hopper'
            : 'Не удалось создать ярлык на рабочем столе',
      );
    }
  }

  @override
  void dispose() {
    focus.dispose();
    port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;
    Widget row(
      String text,
      String hint,
      bool value,
      ValueChanged<bool> change,
    ) {
      return Pressable(
        scale: .99,
        onTap: () => change(!value),
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(hint, style: TextStyle(color: c.muted, fontSize: 13)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              HopperSwitch(
                value: value,
                onChanged: change,
                label: text,
                compact: true,
              ),
            ],
          ),
        ),
      );
    }

    Widget group(String name, Widget content) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(name),
        const SizedBox(height: 8),
        content,
        const SizedBox(height: 6),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const DeskTitle('Настройки'),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      group(
                        'Запуск',
                        GroupCard(
                          children: [
                            row(
                              'Запускать вместе с системой',
                              s.linuxDesktop
                                  ? 'При входе в графический сеанс'
                                  : 'Hopper стартует свёрнутым в трей',
                              s.startWithSystem,
                              (v) async {
                                try {
                                  if (s.linuxDesktop) {
                                    await DesktopWindow.channel
                                        .invokeMethod<void>('autostart', v);
                                  } else {
                                    WindowsAutostart.set(
                                      v,
                                      DesktopWindow.executable,
                                    );
                                  }
                                  if (!mounted) return;
                                  s.startWithSystem = v;
                                } catch (_) {
                                  if (!context.mounted) return;
                                  showHopperToast(
                                    context,
                                    'Не удалось изменить автозапуск',
                                  );
                                }
                              },
                            ),
                            row(
                              'Подключаться при запуске',
                              'К последнему выбранному прокси',
                              s.autostart,
                              (v) => s.autostart = v,
                            ),
                            row(
                              'Закрывать в трей',
                              s.linuxDesktop
                                  ? 'Если рабочий стол поддерживает трей'
                                  : 'Крестик не завершает программу',
                              s.closeToTray,
                              (v) => s.closeToTray = v,
                            ),
                          ],
                        ),
                      ),
                      if (s.windowsUpdates case final updates?)
                        group(
                          'Обновления',
                          WindowsUpdatePanel(updates: updates),
                        ),
                      group(
                        'Оформление',
                        Segmented<ThemeMode>(
                          values: ThemeMode.values,
                          dense: true,
                          labelOf: (m) => switch (m) {
                            ThemeMode.system => 'Системная',
                            ThemeMode.light => 'Светлая',
                            ThemeMode.dark => 'Тёмная',
                          },
                          selected: s.themeMode,
                          onChanged: (m) => s.themeMode = m,
                        ),
                      ),
                      group('Значок Hopper', const LauncherIconPicker()),
                      TextButton(
                        onPressed: _createShortcut,
                        child: const Text('Создать ярлык на рабочем столе'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    children: [
                      group(
                        'Сеть',
                        GroupCard(
                          children: [
                            row(
                              'Переподключение',
                              'Восстанавливать связь при обрыве',
                              s.reconnect,
                              (v) => s.reconnect = v,
                            ),
                            row(
                              'Доступ из локальной сети',
                              'Прокси без пароля для устройств в сети',
                              s.lanAccess,
                              (v) async {
                                if (v) {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      backgroundColor: c.card,
                                      title: const Text(
                                        'Открыть доступ к прокси?',
                                      ),
                                      content: Text(
                                        'Hopper будет слушать порт ${s.localPort} на всех IPv4-интерфейсах. Подключиться смогут все, кому доступен этот порт. Включайте только в доверенной сети.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context, false),
                                          child: const Text('Отмена'),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context, true),
                                          child: const Text('Включить'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (ok != true || !mounted) return;
                                }
                                s.lanAccess = v;
                              },
                            ),
                            InkWell(
                              onTap: () =>
                                  showCheckSettings(context, desktop: true),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      HopperIcons.globe,
                                      size: 20,
                                      color: c.muted,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'Проверка доступности',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            s.availability.settings.subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: c.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      HopperIcons.caretRight,
                                      color: c.muted,
                                      size: 17,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: HopperField(
                              label: 'Локальный порт',
                              controller: port,
                              textInputAction: TextInputAction.done,
                              focusNode: focus,
                              onSubmitted: (_) => focus.unfocus(),
                              error: invalid,
                              fontSize: 15,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(5),
                              ],
                              onChanged: (_) {
                                if (invalid) setState(() => invalid = false);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              height: 56,
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              decoration: BoxDecoration(
                                color: c.chip,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Тип порта',
                                    style: TextStyle(
                                      color: c.muted,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const FittedBox(
                                    child: Text(
                                      'SOCKS5 + HTTP',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      group(
                        'Данные',
                        Row(
                          children: [
                            Expanded(
                              child: DeskButton(
                                'Экспорт прокси',
                                () => SettingsScreen.exportProxies(context, s),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DeskButton(
                                'Импорт прокси',
                                () => SettingsScreen.importProxies(context, s),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Pressable(
            onTap: () =>
                launchUrl(Uri.parse('https://github.com/ratuser1/hopper')),
            child: Text(
              'Hopper $hopperVersion · исходный код на GitHub',
              style: TextStyle(color: c.muted, fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }
}
