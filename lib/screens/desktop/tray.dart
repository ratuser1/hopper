import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/desktop_window.dart';
import '../../theme/hopper_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/icons.dart';

class HopperTray extends StatefulWidget {
  const HopperTray({super.key});

  @override
  State<HopperTray> createState() => _HopperTrayState();
}

class _HopperTrayState extends State<HopperTray> {
  Map data = const {};
  static const channel = DesktopWindow.channel;

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      if (call.method == 'snapshot') {
        setState(() => data = call.arguments as Map);
      }
    });
    channel.invokeMethod<void>('ready');
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: HopperTheme.light,
    darkTheme: HopperTheme.dark,
    themeMode: ThemeMode.values.asNameMap()[data['theme']] ?? ThemeMode.system,
    home: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            DesktopWindow.command('dismiss'),
      },
      child: Focus(autofocus: true, child: TrayContents(data: data)),
    ),
  );
}

class TrayContents extends StatelessWidget {
  const TrayContents({super.key, required this.data});
  final Map data;

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final list = data['proxies'] as List? ?? const [];
    final status = switch (data['status']) {
      'on' => 'Подключено',
      'connecting' => 'Подключаемся…',
      _ => 'Отключено',
    };
    Widget action(IconData icon, String title, String method) => Pressable(
      onTap: () => DesktopWindow.command(method),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(icon, color: c.muted, size: 20),
            const SizedBox(width: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
    return Material(
      color: c.card,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        data['error'] as String? ??
                            (list.isEmpty
                                ? 'Добавьте прокси'
                                : '${data["server"]} · ${data["mode"]}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: data['error'] == null ? c.muted : c.warnText,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                HopperSwitch(
                  compact: true,
                  value:
                      data['status'] == 'on' || data['status'] == 'connecting',
                  label: 'Подключение',
                  onChanged: (_) => DesktopWindow.command('toggle'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const SectionLabel('Прокси'),
            const SizedBox(height: 8),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: list.length,
                      separatorBuilder: (_, _) =>
                          Container(height: 1, color: c.line),
                      itemBuilder: (_, i) {
                        final item = list[i] as Map;
                        final selected = item['id'] == data['id'];
                        final ping = item['ping'] as String;
                        return Pressable(
                          onTap: () => DesktopWindow.channel.invokeMethod<void>(
                            'select',
                            item['id'],
                          ),
                          child: Container(
                            height: 48,
                            color: selected ? c.chip : null,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                CheckMark(checked: selected, size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    item['title'] as String,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  ping,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: ping == 'нет ответа'
                                        ? c.warnText
                                        : c.muted,
                                  ),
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
            ),
            const SizedBox(height: 8),
            action(HopperIcons.appWindow, 'Открыть Hopper', 'show'),
            action(HopperIcons.signOut, 'Выйти', 'quit'),
          ],
        ),
      ),
    );
  }
}
