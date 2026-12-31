import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/models/availability.dart';
import 'package:hopper/models/proxy.dart';
import 'package:hopper/screens/add_proxy_screen.dart';
import 'package:hopper/screens/apps_screen.dart';
import 'package:hopper/screens/check_results.dart';
import 'package:hopper/screens/desktop/desktop_apps.dart';
import 'package:hopper/screens/desktop/desktop_shell.dart';
import 'package:hopper/screens/home_screen.dart';
import 'package:hopper/screens/proxies_screen.dart';
import 'package:hopper/screens/settings_screen.dart';
import 'package:hopper/screens/shell.dart';
import 'package:hopper/services/desktop_window.dart';
import 'package:hopper/state/app_state.dart';
import 'package:hopper/theme/hopper_theme.dart';
import 'package:hopper/widgets/common.dart';
import 'package:hopper/widgets/icons.dart';
import 'package:hopper/widgets/tab_transition.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state_test.dart' show FakeBackend;

class _SitesBackend extends FakeBackend {
  final requests = <String>[];
  @override
  Future<CheckResult> checkTarget(
    List<Proxy> chain,
    CheckTarget target,
    Duration timeout,
  ) async {
    requests.add('${chain.last.host} ${target.address}');
    return target.name == 'YouTube'
        ? const CheckResult(
            CheckStatus.limited,
            'Доступ ограничен · HTTP 403',
            164,
          )
        : const CheckResult(CheckStatus.ok, 'HTTP 200', 97);
  }
}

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
    FakeBackend? backend,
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
    final state = await AppState.load(backend: backend ?? FakeBackend());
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

  testWidgets(
    'a desktop tab loses its hover tint when selected under a still mouse',
    (tester) async {
      final boundary = GlobalKey();
      await showScreen(
        tester,
        const Size(1120, 720),
        RepaintBoundary(key: boundary, child: const DesktopShell()),
      );
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: const Offset(450, 48));
      addTearDown(mouse.removePointer);
      final tab = find
          .ancestor(
            of: find.text('Прокси').first,
            matching: find.byType(InkWell),
          )
          .first;
      final rect = tester.getRect(tab);
      Future<int> background() async {
        final box =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final point = box.globalToLocal(Offset(rect.left + 7, rect.center.dy));
        final result = await tester.runAsync(() async {
          final image = await box.toImage();
          try {
            final pixels = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return pixels!.getUint32(
              (point.dy.floor() * image.width + point.dx.floor()) * 4,
            );
          } finally {
            image.dispose();
          }
        });
        return result!;
      }

      await tester.pumpAndSettle();
      final idle = await background();
      await mouse.moveTo(rect.center);
      await tester.pumpAndSettle();
      expect(await background(), isNot(idle));
      await mouse.down(rect.center);
      await tester.pump(const Duration(milliseconds: 90));
      await mouse.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pumpAndSettle();
      final selected = await background();
      await mouse.moveTo(const Offset(450, 48));
      await tester.pumpAndSettle();
      expect(selected, await background());
      expect(selected, isNot(idle));
    },
  );

  testWidgets(
    'a running app can be the sole TUN selection and stays editable after exit',
    (tester) async {
      final running = List.filled(7, r'C:\Portable\Chat.exe', growable: true);
      await showScreen(
        tester,
        const Size(600, 442),
        Scaffold(
          body: DesktopApps(
            active: true,
            onSettings: () {},
            loadRunning: () async => [...running],
            loadInstalled: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = AppScope.read(tester.element(find.byType(DesktopApps)));
      expect(state.connectMode, ConnectMode.system);
      expect(find.text('Chat.exe · 7 процессов'), findsOneWidget);
      state.setProgramRule(AppsMode.except, {'older.exe'});
      state.connectMode = ConnectMode.local;
      await tester.pumpAndSettle();
      expect(find.text('Применить в TUN'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('chat.exe')),
          matching: find.text('Только'),
        ),
      );
      await tester.pumpAndSettle();
      expect(state.connectMode, ConnectMode.tun);
      expect(state.appsMode, AppsMode.only);
      expect(state.pickedApps, {'chat.exe'});
      await tester.tap(find.text('Запущены · 1'));
      await tester.pumpAndSettle();
      running.clear();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Запущены · 0'), findsOneWidget);
      await tester.tap(find.text('Выбраны · 1'));
      await tester.pumpAndSettle();
      expect(find.text('chat.exe'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows clipboard import shows one check, even during changes and after restart',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      final messenger = tester.binding.defaultBinaryMessenger;
      final links = List.generate(
        13,
        (i) => 'socks5://127.0.0.1:${4100 + i}#Server',
      ).join('\r\n');
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': links};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      Future<AppState> launch() async {
        final state = await AppState.load(backend: FakeBackend());
        addTearDown(state.dispose);
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              theme: HopperTheme.dark,
              home: const DesktopShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return state;
      }

      Future<void> tapTab(String text) async {
        await tester.tap(find.text(text).first);
        await tester.pumpAndSettle();
      }

      final state = await launch();
      await tapTab('Настройки');
      await tester.ensureVisible(find.text('Импорт прокси'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Импорт прокси'));
      await tester.pump();
      expect(state.proxies, hasLength(13));
      await tapTab('Прокси');
      final ticks = find.byIcon(HopperIcons.checkCircleFill);
      expect(ticks, findsOneWidget);
      for (final i in [1, 2, 3, 4, 0, 2]) {
        state.select(state.proxies[i].id);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 45));
        expect(ticks, findsOneWidget);
      }
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(await state.flush(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      final restored = await launch();
      await tapTab('Прокси');
      expect(restored.selected?.id, state.selected!.id);
      expect(ticks, findsOneWidget);
      final snapshot = DesktopWindow.traySnapshot(restored, Brightness.dark);
      final rows = (snapshot['proxies'] as List).cast<Map>();
      expect(
        rows.where((row) => row['selected'] == true).single['id'],
        restored.proxies[2].id,
      );
    },
  );

  for (final desktop in [false, true]) {
    testWidgets(
      'launcher icon persists independently of theme desktop=$desktop',
      (tester) async {
        await showScreen(
          tester,
          desktop ? const Size(860, 550) : const Size(320, 568),
          desktop ? const DesktopShell() : const SettingsScreen(),
        );
        if (desktop) {
          await tester.tap(find.text('Настройки').first);
          await tester.pumpAndSettle();
        }
        final dark = find.text('Тёмный');
        await tester.scrollUntilVisible(
          dark,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(dark);
        await tester.pumpAndSettle();
        final s = AppScope.read(tester.element(dark));
        expect(s.darkIcon, isFalse);
        await tester.tap(dark);
        await tester.pumpAndSettle();
        expect(s.themeMode, ThemeMode.light);
        expect(s.darkIcon, isTrue);
        expect(await s.flush(), isTrue);
        final next = await AppState.load(backend: FakeBackend());
        addTearDown(next.dispose);
        expect(next.darkIcon, isTrue);
        expect(
          DesktopWindow.traySnapshot(next, Brightness.light)['darkIcon'],
          isTrue,
        );
        await tester.tap(find.text('Светлый'));
        await tester.pumpAndSettle();
        expect(s.darkIcon, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('manual checks, details and settings desktop=$desktop', (
      tester,
    ) async {
      final backend = _SitesBackend();
      await showScreen(
        tester,
        desktop ? const Size(860, 550) : const Size(320, 568),
        desktop ? const DesktopShell() : const Shell(),
        dark: desktop,
        backend: backend,
      );
      await tester.tap(find.text('Прокси').first);
      await tester.pumpAndSettle();
      final globe = find.byType(CheckAllButton);
      final s = AppScope.read(tester.element(globe));
      expect(backend.requests, isEmpty);
      await tester.tap(globe);
      await tester.pumpAndSettle();
      expect(backend.requests, [
        'localhost https://web.telegram.org',
        'localhost https://www.youtube.com',
      ]);
      expect(s.pingOf('a'), isNull);
      expect(s.status, ConnectionStatus.off);
      await tester.tap(find.text('1 из 2'));
      await tester.pumpAndSettle();
      expect(find.text('Telegram'), findsOneWidget);
      expect(find.text('Доступ ограничен · HTTP 403'), findsOneWidget);
      expect(find.text('Доступно 1 из 2'), findsOneWidget);
      await tester.tap(find.text('Проверить ещё раз'));
      await tester.pumpAndSettle();
      expect(backend.requests, hasLength(4));
      await tester.ensureVisible(find.text('Настроить адреса'));
      await tester.tap(find.text('Настроить адреса'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Добавить адрес'));
      await tester.tap(find.text('Добавить адрес'));
      await tester.pumpAndSettle();
      final address = find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .last;
      await tester.enterText(address, 'server.example:8080');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Сохранить'),
        ),
      );
      await tester.pumpAndSettle();
      expect(s.availability.settings.selected.last.tcp, isTrue);
      await tester.ensureVisible(find.text('10 с'));
      await tester.tap(find.text('10 с'));
      await tester.pumpAndSettle();
      expect(s.availability.settings.seconds, 10);
      await tester.tap(find.text('Готово · выбрано 3'));
      await tester.pumpAndSettle();
      expect(backend.requests, hasLength(4));
      final again = find.descendant(
        of: find.byType(FilledButton),
        matching: find.text('Проверить'),
      );
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(backend.requests.last, 'localhost tcp://server.example:8080');
      expect(find.text('Доступно 2 из 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(await s.flush(), isTrue);
      final restored = await AppState.load(backend: FakeBackend());
      addTearDown(restored.dispose);
      expect(
        restored.availability.settings.enabled,
        s.availability.settings.enabled,
      );
      expect(restored.availability.settings.seconds, 10);
      expect(restored.availability['a']?.summary, '2 из 3');
      expect(
        restored.availability['a']?.finishedAt,
        s.availability['a']?.finishedAt,
      );
    });
  }

  testWidgets(
    'an edited proxy can be tested without replacing its saved details',
    (tester) async {
      final backend = _SitesBackend();
      await showScreen(
        tester,
        const Size(860, 550),
        const DesktopShell(),
        backend: backend,
      );
      await tester.tap(find.text('Прокси').first);
      await tester.pumpAndSettle();
      final host = find.descendant(
        of: find.widgetWithText(HopperField, 'Адрес'),
        matching: find.byType(TextField),
      );
      await tester.enterText(host, 'draft.invalid');
      final s = AppScope.read(tester.element(host));
      await tester.tap(
        find.byTooltip('Проверить доступность через этот прокси'),
      );
      await tester.pumpAndSettle();
      expect(backend.requests.first, 'draft.invalid https://web.telegram.org');
      expect(s.selected?.host, 'localhost');
      expect(s.availability['a'], isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(s.availability[''], isNull);
      expect(tester.widget<TextField>(host).controller!.text, 'draft.invalid');
    },
  );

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

  testWidgets('interrupting a tab transition keeps the editor draft', (
    tester,
  ) async {
    await showScreen(
      tester,
      const Size(860, 550),
      const DesktopShell(),
      dark: true,
    );
    await tester.tap(find.text('Прокси').first);
    await tester.pumpAndSettle();
    final host = find.descendant(
      of: find.widgetWithText(HopperField, 'Адрес'),
      matching: find.byType(TextField),
    );
    expect(host, findsOneWidget);
    await tester.enterText(host, 'work-in-progress.test');
    await tester.tap(find.text('Настройки').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      tester.widget<TextField>(host).controller!.text,
      'work-in-progress.test',
    );
    expect(host.hitTestable(), findsNothing);
    await tester.tap(find.text('Главная').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tap(find.text('Прокси').first);
    await tester.pumpAndSettle();
    expect(host.hitTestable(), findsOneWidget);
    expect(
      tester.widget<TextField>(host).controller!.text,
      'work-in-progress.test',
    );
    expect(AppScope.read(tester.element(host)).selected?.host, 'localhost');
  });

  testWidgets('Windows app search accepts Ctrl+F and Escape', (tester) async {
    await showScreen(tester, const Size(860, 550), const DesktopShell());
    await tester.tap(find.text('Приложения').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final field = find.descendant(
      of: find.byType(AppSearchField),
      matching: find.byType(TextField),
    );
    final input = tester.widget<TextField>(field);
    expect(input.focusNode!.hasFocus, isTrue);
    await tester.enterText(field, 'browser.exe');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(input.controller!.text, isEmpty);
    expect(input.focusNode!.hasFocus, isTrue);
  });

  testWidgets('mobile navigation moves in both directions and keeps scroll', (
    tester,
  ) async {
    await showScreen(tester, const Size(320, 570), const Shell());
    final home = find.byType(HomeScreen);
    final proxies = find.byType(ProxiesScreen);
    final view = find.byType(TabTransition);
    final start = tester.getTopLeft(view);
    final scroll = find
        .descendant(of: home, matching: find.byType(Scrollable))
        .first;
    await tester.drag(scroll, const Offset(0, -180));
    await tester.pumpAndSettle();
    final offset = tester.state<ScrollableState>(scroll).position.pixels;
    expect(offset, greaterThan(0));
    await tester.tap(find.text('Прокси').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(home).dx, lessThan(start.dx));
    expect(tester.getTopLeft(proxies).dx, greaterThan(start.dx));
    await tester.pumpAndSettle();
    expect(home, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(home).dx, lessThan(start.dx));
    expect(tester.getTopLeft(proxies).dx, greaterThan(start.dx));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(home), start);
    expect(tester.state<ScrollableState>(scroll).position.pixels, offset);
    expect(proxies, findsNothing);
  });

  testWidgets(
    'reduced motion skips transitions and continuous power animation',
    (tester) async {
      await showScreen(
        tester,
        const Size(360, 640),
        const MediaQuery(
          data: MediaQueryData(size: Size(360, 640), disableAnimations: true),
          child: Shell(),
        ),
      );
      final state = AppScope.read(tester.element(find.byType(Shell)));
      await state.connect();
      await tester.pumpAndSettle();
      expect(state.status, ConnectionStatus.on);
      await tester.tap(find.text('Прокси').last);
      await tester.pump();
      expect(find.byType(HomeScreen), findsNothing);
      expect(
        tester.getTopLeft(find.byType(ProxiesScreen)),
        tester.getTopLeft(find.byType(TabTransition)),
      );
      await tester.pumpAndSettle();
    },
  );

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
    await tester.tap(find.byTooltip('Очистить поиск'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.byTooltip('Очистить поиск'), findsNothing);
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

  for (final size in const [Size(860, 550), Size(1120, 720)]) {
    testWidgets('manual Windows proxy and clipboard $size', (tester) async {
      final copies = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await showScreen(
        tester,
        size,
        const DesktopShell(),
        dark: size.width < 1000,
      );
      final modes = find.byType(Segmented<ConnectMode>);
      await tester.tap(
        find.descendant(of: modes, matching: find.text('Прокси')),
      );
      await tester.pumpAndSettle();
      final state = AppScope.read(tester.element(modes));
      expect(state.connectMode, ConnectMode.local);
      await tester.tap(find.text('127.0.0.1:7890'));
      await tester.pumpAndSettle();
      expect(copies, ['127.0.0.1:7890']);
      await tester.tap(find.text('Приложения').first);
      await tester.pumpAndSettle();
      expect(find.text('Ручная настройка прокси'), findsOneWidget);
      await tester.tap(find.text('Изменить порт'));
      await tester.pumpAndSettle();
      final port = find.widgetWithText(TextField, '7890');
      final portInput = tester.widget<TextField>(port);
      expect(portInput.focusNode!.hasFocus, isTrue);
      expect(portInput.controller!.selection.textInside('7890'), '7890');
      await tester.enterText(port, '8217');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(state.localPort, 8217);
      await tester.tap(find.text('Приложения').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Копировать адрес'));
      await tester.pumpAndSettle();
      expect(copies.last, '127.0.0.1:8217');
      expect(find.textContaining('127.0.0.1 и 8217'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'native tray reports local endpoint, selection, theme and errors',
    () async {
      SharedPreferences.setMockInitialValues({
        'hopper.state.v1': jsonEncode({
          'proxies': List.generate(
            8,
            (i) => {
              ...proxy.toJson(),
              'id': '$i',
              if (!Platform.isWindows) ...{'username': '', 'password': ''},
            },
          ),
          'selected': '3',
          'connectMode': 'local',
          'localPort': 8123,
          'theme': 'system',
        }),
      });
      final backend = FakeBackend();
      final state = await AppState.load(backend: backend);
      addTearDown(state.dispose);
      await state.connect();
      final tray = DesktopWindow.traySnapshot(state, Brightness.dark);
      expect(tray['title'], 'Подключено');
      expect(tray['active'], true);
      expect(tray['detail'], 'Прокси · 127.0.0.1:8123');
      expect(tray['card'], HopperPalette.dark.card.toARGB32());
      final rows = (tray['proxies'] as List).cast<Map>();
      expect(rows, hasLength(8));
      expect(rows.singleWhere((row) => row['selected'] == true)['id'], '3');
      expect(jsonEncode(tray), isNot(contains('alice')));
      expect(jsonEncode(tray), isNot(contains('example')));
      backend.error = 'Сервер недоступен';
      await state.connect();
      final error = DesktopWindow.traySnapshot(state, Brightness.light);
      expect(error['active'], false);
      expect(error['error'], true);
      expect(error['detail'], backend.error);
      expect(error['card'], HopperPalette.light.card.toARGB32());
    },
  );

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
