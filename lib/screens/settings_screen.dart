import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';
import '../version.dart';
import '../theme/hopper_theme.dart';
import '../util/plural.dart';
import '../widgets/common.dart';
import '../widgets/launcher_icon_picker.dart';
import 'check_settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const _themes = [ThemeMode.system, ThemeMode.light, ThemeMode.dark];

  static Future<void> exportProxies(BuildContext context, AppState s) async {
    if (s.proxies.isEmpty) {
      showHopperToast(context, 'Список прокси пуст');
      return;
    }
    await copyProfiles(context, s.proxies);
  }

  static Future<void> copyProfiles(
    BuildContext context,
    List<Proxy> proxies,
  ) async {
    if (proxies.any((proxy) => proxy.hasAuth)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Скопировать данные доступа?'),
          content: const Text(
            'Ссылки содержат логины и пароли. Их смогут прочитать приложения с доступом к буферу обмена.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Скопировать'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }
    try {
      final links = proxies.map((proxy) => proxy.toUri()).join('\n');
      await Clipboard.setData(ClipboardData(text: links));
      if (context.mounted) {
        showHopperToast(
          context,
          proxies.length == 1
              ? 'Ссылка скопирована'
              : 'Скопировано прокси — ${proxies.length}',
        );
      }
    } on PlatformException {
      if (context.mounted) {
        showHopperToast(context, 'Не удалось записать в буфер обмена');
      }
    }
  }

  static Future<void> importProxies(BuildContext context, AppState s) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final list = Proxy.parseAll(data?.text ?? '');
    if (!context.mounted) return;
    if (list.isEmpty) {
      showHopperToast(context, 'В буфере нет ссылок на прокси');
      return;
    }
    final added = s.importAll(list);
    showHopperToast(
      context,
      added == 0
          ? 'Все эти прокси уже есть'
          : 'Добавлено: $added ${plural(added, 'прокси', 'прокси', 'прокси')}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.hopper;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 68,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Row(
                  children: [
                    CircleButton(
                      icon: HopperIcons.arrowLeft,
                      tooltip: 'Назад',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Настройки',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                children: [
                  const SectionLabel('Подключение'),
                  const SizedBox(height: 8),
                  GroupCard(
                    children: [
                      _SwitchRow(
                        title: 'Автозапуск',
                        subtitle: 'Подключаться при включении телефона',
                        value: s.autostart,
                        onChanged: (v) => s.autostart = v,
                      ),
                      _SwitchRow(
                        title: 'Переподключение',
                        subtitle: 'Восстанавливать связь при обрыве',
                        value: s.reconnect,
                        onChanged: (v) => s.reconnect = v,
                      ),
                      _SwitchRow(
                        title: 'Скорость в уведомлении',
                        subtitle: 'Показывать трафик в шторке',
                        value: s.speedInNotification,
                        onChanged: (v) => s.speedInNotification = v,
                      ),
                      _ActionRow(
                        icon: HopperIcons.globe,
                        title: 'Проверка доступности',
                        subtitle: s.availability.settings.subtitle,
                        onTap: () => showCheckSettings(context, desktop: false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const SectionLabel('Оформление'),
                  const SizedBox(height: 8),
                  Segmented<ThemeMode>(
                    values: _themes,
                    labelOf: (m) => switch (m) {
                      ThemeMode.system => 'Системная',
                      ThemeMode.light => 'Светлая',
                      ThemeMode.dark => 'Тёмная',
                    },
                    selected: s.themeMode,
                    onChanged: (m) => s.themeMode = m,
                  ),
                  const SizedBox(height: 8),
                  const SectionLabel('Значок Hopper'),
                  const SizedBox(height: 8),
                  const LauncherIconPicker(),
                  const SizedBox(height: 8),
                  const SectionLabel('Данные'),
                  const SizedBox(height: 8),
                  GroupCard(
                    children: [
                      _ActionRow(
                        icon: HopperIcons.uploadSimple,
                        title: 'Экспорт прокси',
                        subtitle: 'Скопировать список ссылок в буфер',
                        onTap: () => exportProxies(context, s),
                      ),
                      _ActionRow(
                        icon: HopperIcons.downloadSimple,
                        title: 'Импорт прокси',
                        subtitle: 'Добавить ссылки из буфера обмена',
                        onTap: () => importProxies(context, s),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Text(
                'Hopper $hopperVersion · github.com/ratuser1/hopper',
                style: TextStyle(fontSize: 13, color: c.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(!value);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 22 / 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 13,
                          height: 18 / 13,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                HopperSwitch(value: value, onChanged: onChanged, label: title),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: HopperSize.icon, color: c.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 22 / 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 13,
                          height: 18 / 13,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
