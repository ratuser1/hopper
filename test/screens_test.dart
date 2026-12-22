import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/screens/add_proxy_screen.dart';
import 'package:hopper/screens/apps_screen.dart';
import 'package:hopper/screens/desktop/desktop_shell.dart';
import 'package:hopper/screens/desktop/tray.dart';
import 'package:hopper/screens/proxies_screen.dart';
import 'package:hopper/screens/settings_screen.dart';
import 'package:hopper/screens/shell.dart';
import 'package:hopper/state/app_state.dart';
import 'package:hopper/theme/hopper_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state_test.dart' show FakeBackend;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Nunito');
    for (final style in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) {
      fonts.addFont(rootBundle.load('assets/google_fonts/Nunito-$style.ttf'));
    }
    await fonts.load();
  });

  const proxy = Proxy(
    id: 'a',
    type: ProxyType.http,
    host: 'localhost',
    port: 8888,
    username: 'alice',
    password: 'example',
    name: 'Тестовый сервер с очень длинным именем для проверки вёрстки',
  );

  Future<void> showScreen(
    WidgetTester tester,
    Size size,
    Widget screen, {
    bool dark = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'hopper.state.v1': jsonEncode({
        'proxies': [proxy.copyWith(username: '', password: '').toJson()],
        'selected': 'a',
      }),
    });
    final state = await AppState.load(backend: FakeBackend());
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: dark ? HopperTheme.dark : HopperTheme.light,
          home: screen,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  for (final size in const [Size(860, 550), Size(1120, 720)]) {
    testWidgets('desktop navigation and editor $size', (tester) async {
      await showScreen(
        tester,
        size,
        const DesktopShell(),
        dark: size.width < 1000,
      );
      for (final tab in ['Прокси', 'Настройки', 'Приложения', 'Главная']) {
        await tester.tap(find.text(tab).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Новый прокси'), findsOneWidget);
      expect(find.text('Сохранить'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final dark in [false, true]) {
    testWidgets('route field and paste confirmation (dark=$dark)', (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': 'socks5://user:password@127.0.0.1:1234#Test'};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await showScreen(
        tester,
        const Size(400, 880),
        const AddProxyScreen(),
        dark: dark,
      );
      final route = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(route.style?.inherit, isFalse);
      expect(route.style?.decoration, TextDecoration.none);
      await tester.tap(find.text('Вставить из буфера'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Прокси вставлен'), findsOneWidget);
      expect(find.text('127.0.0.1'), findsWidgets);
      expect(find.text('1234'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Прокси вставлен'), findsNothing);
      expect(find.text('Вставить из буфера'), findsOneWidget);
    });
  }

  testWidgets(
    'clipboard suggestion stays out of the editor and skips saved entries',
    (tester) async {
      var reads = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return {'text': 'socks5://127.0.0.1:37810#QA'};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await showScreen(
        tester,
        const Size(400, 880),
        const Scaffold(body: ProxiesScreen(active: true)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('В буфере'), findsOneWidget);
      final state = AppScope.read(tester.element(find.byType(ProxiesScreen)));
      await tester.tap(find.text('Добавить прокси'));
      await tester.pumpAndSettle();
      final before = reads;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(reads, before);
      await tester.tap(find.text('Вставить из буфера'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(reads, before + 1);
      await tester.tap(find.bySemanticsLabel('Закрыть'));
      await tester.pumpAndSettle();
      expect(state.proxies, hasLength(1));
      expect(find.textContaining('В буфере'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('В буфере'), findsOneWidget);
      IOOverrides.runZoned(
        () => state.upsert(Proxy.tryParse('socks5://127.0.0.1:37810#QA')!),
        socketConnect: (
          host,
          port, {
          sourceAddress,
          sourcePort = 0,
          timeout,
        }) async => throw const SocketException('no network in widget tests'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('В буфере'), findsNothing);
      expect(state.proxies, hasLength(2));
    },
  );

  testWidgets('icons are lazy and the rounded viewport stays below search', (
    tester,
  ) async {
    const channel = MethodChannel('hopper/apps');
    final messenger = tester.binding.defaultBinaryMessenger;
    final loaded = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'list') {
        return List.generate(
          100,
          (index) => {
            'package': 'test.app.$index',
            'name': 'Test $index',
            'system': false,
          },
        );
      }
      if (call.method == 'icon') {
        loaded.add(call.arguments as String);
        return base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await showScreen(
      tester,
      const Size(412, 850),
      const Scaffold(body: AppsScreen()),
      dark: true,
    );
    expect(loaded, isEmpty);
    await tester.tap(find.text('Кроме этих'));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('appSearchField'));
    final viewport = find.byKey(const ValueKey('appsViewport'));
    final bounds = tester.getRect(viewport);
    expect(bounds.top - tester.getRect(search).bottom, 8);
    expect(bounds.left, 20);
    expect(tester.getSize(find.byKey(const ValueKey('test.app.0'))).height, 60);
    expect(loaded.length, inInclusiveRange(1, 24));
    expect(find.byType(Image), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getRect(viewport), bounds);
    final clip = tester.widget<ClipRRect>(viewport);
    expect(
      clip.borderRadius.resolve(TextDirection.ltr).topLeft.x,
      greaterThan(0),
    );
    final first = find.byKey(const ValueKey('test.app.0'));
    expect(first.hitTestable(), findsNothing);
    await tester.enterText(find.byType(TextField), 'test.app');
    await tester.pumpAndSettle();
    expect(first.hitTestable(), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Системные'));
    await tester.pumpAndSettle();
    expect(first.hitTestable(), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Системные')).style?.color,
      HopperTheme.dark.colorScheme.onPrimary,
    );
    expect(tester.getRect(viewport), bounds);
    expect(loaded.toSet().length, loaded.length);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile navigation on a compact device', (tester) async {
    await showScreen(tester, const Size(360, 640), const Shell());
    for (final tab in ['Прокси', 'Приложения', 'Главная']) {
      await tester.tap(find.text(tab).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('tray fits server list and error in dark theme', (tester) async {
    await showScreen(
      tester,
      const Size(320, 420),
      TrayContents(
        data: {
          'status': 'off',
          'error': 'Для TUN запустите Hopper от имени администратора.',
          'proxies': List.generate(
            8,
            (i) => {'id': '$i', 'title': proxy.title, 'ping': 'нет ответа'},
          ),
          'id': '3',
        },
      ),
      dark: true,
    );
    expect(find.text('Выйти'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel export keeps credentials off the clipboard', (
    tester,
  ) async {
    final messages = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') messages.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await showScreen(tester, const Size(360, 640), const SettingsScreen());
    final context = tester.element(find.byType(SettingsScreen));
    final pending = SettingsScreen.copyProfiles(context, [proxy]);
    await tester.pumpAndSettle();
    expect(find.text('Скопировать данные доступа?'), findsOneWidget);
    expect(messages, isEmpty);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await pending;
    expect(messages, isEmpty);
  });
}
