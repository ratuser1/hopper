import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/icons.dart';

import '../models/proxy.dart';
import '../state/app_state.dart';
import '../theme/hopper_theme.dart';
import '../widgets/common.dart';

class AddProxyScreen extends StatefulWidget {
  const AddProxyScreen({super.key, this.editing});

  /// Если задан — режим редактирования.
  final Proxy? editing;

  @override
  State<AddProxyScreen> createState() => _AddProxyScreenState();
}

class _AddProxyScreenState extends State<AddProxyScreen>
    with SingleTickerProviderStateMixin {
  late ProxyType _type = widget.editing?.type ?? ProxyType.socks5;
  late final _host = TextEditingController(text: widget.editing?.host);
  late final _port = TextEditingController(
    text: widget.editing?.port.toString(),
  );
  late final _user = TextEditingController(text: widget.editing?.username);
  late final _pass = TextEditingController(text: widget.editing?.password);
  late final _name = TextEditingController(text: widget.editing?.name);
  late bool _authOpen = widget.editing?.hasAuth ?? true;

  bool _hostError = false;
  bool _portError = false;

  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    for (final c in [_host, _port, _user, _pass, _name]) {
      c.dispose();
    }
    _shake.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final p = data?.text == null ? null : Proxy.tryParse(data!.text!);
    if (!mounted) return;
    if (p == null) {
      showHopperToast(context, 'В буфере нет ссылки на прокси');
      return;
    }
    setState(() {
      _type = p.type;
      _host.text = p.host;
      _port.text = p.port.toString();
      _user.text = p.username;
      _pass.text = p.password;
      if (p.name.isNotEmpty) _name.text = p.name;
      if (p.hasAuth) _authOpen = true;
      _hostError = _portError = false;
    });
  }

  void _save() {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    setState(() {
      _hostError = host.isEmpty || host.contains(' ');
      _portError = port == null || port < 1 || port > 65535;
    });
    if (_hostError || _portError) {
      HapticFeedback.heavyImpact();
      _shake.forward(from: 0);
      return;
    }
    final base =
        widget.editing ?? Proxy(id: '', type: _type, host: host, port: port!);
    AppScope.read(context).upsert(
      base.copyWith(
        type: _type,
        host: host,
        port: port,
        name: _name.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final p = widget.editing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final c = context.hopper;
        return AlertDialog(
          backgroundColor: c.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(HopperRadius.card),
          ),
          title: const Text(
            'Удалить прокси?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          content: Text(
            '«${p.title}» пропадёт из списка.',
            style: TextStyle(fontSize: 15, color: c.muted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Отмена', style: TextStyle(color: c.muted)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Удалить', style: TextStyle(color: c.warnText)),
            ),
          ],
        );
      },
    );
    if (ok == true && mounted) {
      AppScope.read(context).remove(p.id);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.hopper;
    final scheme = Theme.of(context).colorScheme;
    final editing = widget.editing != null;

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
                      icon: HopperIcons.x,
                      tooltip: 'Закрыть',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        editing ? 'Изменить прокси' : 'Новый прокси',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (editing)
                      CircleButton(
                        icon: HopperIcons.trash,
                        tooltip: 'Удалить',
                        onTap: _delete,
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: AnimatedBuilder(
                animation: _shake,
                builder: (_, child) => Transform.translate(
                  offset: Offset(
                    math.sin(_shake.value * math.pi * 6) *
                        10 *
                        (1 - _shake.value),
                    0,
                  ),
                  child: child,
                ),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  children: [
                    Pressable(
                      onTap: _paste,
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          color: c.card,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              HopperIcons.clipboardText,
                              size: HopperSize.icon,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Вставить из буфера',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Segmented<ProxyType>(
                      values: ProxyType.values,
                      labelOf: (t) => t.label,
                      selected: _type,
                      onChanged: (t) => setState(() => _type = t),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: HopperField(
                            label: 'Адрес',
                            controller: _host,
                            hint: 'de1.example.net',
                            keyboardType: TextInputType.url,
                            error: _hostError,
                            onChanged: (_) {
                              if (_hostError) {
                                setState(() => _hostError = false);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 96,
                          child: HopperField(
                            label: 'Порт',
                            controller: _port,
                            hint: '1080',
                            keyboardType: TextInputType.number,
                            error: _portError,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(5),
                            ],
                            onChanged: (_) {
                              if (_portError) {
                                setState(() => _portError = false);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // «Логин и пароль» — раскрывается со стрелкой.
                    Pressable(
                      scale: 0.98,
                      onTap: () => setState(() => _authOpen = !_authOpen),
                      child: SizedBox(
                        height: 40,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Логин и пароль',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                              AnimatedRotation(
                                turns: _authOpen ? 0.5 : 0,
                                duration: Motion.slow,
                                curve: Motion.emphasized,
                                child: Icon(
                                  HopperIcons.caretDown,
                                  size: HopperSize.icon,
                                  color: c.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: Motion.slow,
                      curve: Motion.emphasized,
                      alignment: Alignment.topCenter,
                      child: AnimatedOpacity(
                        opacity: _authOpen ? 1 : 0,
                        duration: Motion.medium,
                        child: _authOpen
                            ? Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: HopperField(
                                        label: 'Логин',
                                        controller: _user,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: HopperField(
                                        label: 'Пароль',
                                        controller: _pass,
                                        obscure: true,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ListenableBuilder(
                      listenable: _host,
                      builder: (_, _) => HopperField(
                        label: 'Название (необязательно)',
                        controller: _name,
                        hint: _host.text.trim().isEmpty
                            ? 'Мой прокси'
                            : _host.text.trim(),
                        textInputAction: TextInputAction.done,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Pressable(
                onTap: _save,
                haptic: false,
                child: IgnorePointer(
                  child: FilledButton(
                    onPressed: () {},
                    child: const Text('Сохранить'),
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
