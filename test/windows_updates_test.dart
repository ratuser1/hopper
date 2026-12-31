import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/screens/desktop/desktop_updates.dart';
import 'package:hopper/services/windows_release.dart';
import 'package:hopper/services/windows_updates.dart';
import 'package:hopper/theme/hopper_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bytes = [1, 2, 3, 4];

Map<String, Object> _release(
  String v, {
  Map<String, Object?> overrides = const {},
}) => {
  'draft': false,
  'prerelease': true,
  'tag_name': 'v$v',
  'assets': [
    {
      'name': windowsInstaller,
      'state': 'uploaded',
      'size': _bytes.length,
      'digest': 'sha256:${sha256.convert(_bytes)}',
      'browser_download_url':
          'https://github.com/ratuser1/hopper/releases/download/v$v/$windowsInstaller',
      ...overrides,
    },
  ],
};

final _next = WindowsRelease.newest([_release('1.10.0')], current: '1.9.9')!;

class _Source extends GitHubUpdates {
  int calls = 0;
  bool cancelled = false;
  late final pending = Completer<WindowsRelease?>();
  Stream<List<int>>? data;
  @override
  Future<WindowsRelease?> check() {
    ++calls;
    return pending.future;
  }

  @override
  void cancel() => cancelled = true;

  @override
  Future<File> download(
    WindowsRelease release,
    void Function(double) progress,
  ) => GitHubUpdates.saveInstaller(release, data!, progress);
}

void main() {
  test('Windows versions are ordered numerically and include previews', () {
    final found = WindowsRelease.newest([
      _release('1.10.0'),
      _release('1.9.9'),
      _release('2.0.0')..['draft'] = true,
      _release('3.0.0', overrides: {'name': 'Hopper-Android.apk'}),
      _release('4.0.0', overrides: {'state': 'starter'}),
      _release('5.0.0/unknown'),
    ], current: '1.9.8')!;
    expect(found.version.toString(), '1.10.0');
    expect(found.preview, isTrue);
    expect(found.installable, isTrue);
    expect(
      WindowsRelease.newest([
        _release('1.10.0'),
        _release('1.0.7'),
      ], current: '1.10.0'),
      isNull,
    );
    expect(
      () => WindowsRelease.newest({'error': 'rate limit'}),
      throwsFormatException,
    );
  });

  test('Unverified builds offer only a fixed GitHub release page', () {
    for (final fields in [
      {'name': 'Hopper-Windows-x64.zip'},
      {'browser_download_url': 'https://example.org/$windowsInstaller'},
      {'digest': null},
      {'digest': 'sha256:0123'},
      {'size': 0},
      {'size': 200 * 1024 * 1024},
    ]) {
      final item = WindowsRelease.newest([
        _release('2.0.0', overrides: fields),
      ], current: '1.9.8')!;
      expect(item.installable, isFalse);
      expect(
        item.page.toString(),
        'https://github.com/ratuser1/hopper/releases/tag/v2.0.0',
      );
    }
    expect(
      GitHubUpdates.trustedRedirect(
        Uri.parse('https://release-assets.githubusercontent.com/a?b=1'),
      ),
      isTrue,
    );
    for (final url in [
      'http://objects.githubusercontent.com/x',
      'https://release-assets.githubusercontent.com.example.org/x',
      'https://objects.githubusercontent.com@other.example/x',
      'https://objects.githubusercontent.com:8443/x',
    ]) {
      expect(GitHubUpdates.trustedRedirect(Uri.parse(url)), isFalse);
    }
  });

  test('Downloaded bytes, progress and Windows zone are preserved', () async {
    final progress = <double>[];
    final file = await GitHubUpdates.saveInstaller(
      _next,
      Stream.fromIterable([
        [1, 2],
        [3, 4],
      ]),
      progress.add,
    );
    addTearDown(() => GitHubUpdates.discard(file));
    expect(progress, [.5, 1]);
    expect(await _next.matches(file), isTrue);
    if (Platform.isWindows) {
      expect(
        await File('${file.path}:Zone.Identifier').readAsString(),
        contains('ZoneId=3'),
      );
    }
  });

  late WindowsUpdates updates;
  late _Source source;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    source = _Source();
    updates = WindowsUpdates(prefs, source: source);
  });
  tearDown(() => updates.dispose());

  testWidgets('No timer by default, manual check works in a narrow panel', (
    tester,
  ) async {
    updates.schedule();
    await tester.pumpWidget(
      MaterialApp(
        theme: HopperTheme.light,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: WindowsUpdatePanel(updates: updates),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(days: 3));
    expect(source.calls, 0);
    await tester.tap(find.text('Проверить'));
    await tester.pump();
    expect(source.calls, 1);
    source.pending.complete(_next);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('предварительная версия 1.10.0'),
      findsOneWidget,
    );
    expect(find.text('Обновить'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(updates.automatic, isFalse);
  });

  testWidgets(
    'Opting out interrupts an in-flight check and persists across restart',
    (tester) async {
      await updates.setAutomatic(true);
      expect(source.calls, 1);
      await updates.setAutomatic(false);
      expect(source.cancelled, isTrue);
      source.pending.complete(_next);
      await tester.pump(const Duration(days: 2));
      expect(updates.available, isNull);
      expect(updates.busy, isFalse);
      updates.dispose();
      updates = WindowsUpdates(prefs, source: source)..schedule();
      await tester.pump(const Duration(days: 3));
      expect(source.calls, 1);
      expect(updates.automatic, isFalse);
    },
  );

  testWidgets(
    'A completed automatic check survives restart and schedules the next day',
    (tester) async {
      source.pending.complete(null);
      await updates.setAutomatic(true);
      await tester.pump();
      expect(updates.checked, isTrue);
      updates.dispose();
      updates = WindowsUpdates(prefs, source: source)..schedule();
      expect(updates.automatic, isTrue);
      await tester.pump(const Duration(hours: 23));
      expect(source.calls, 1);
      await tester.pump(const Duration(hours: 1));
      expect(source.calls, 2);
      await updates.setAutomatic(false);
    },
  );

  test(
    'Truncated, oversized or modified bytes never reach the launcher',
    () async {
      source.pending.complete(_next);
      await updates.check();
      for (final bad in [
        [1, 2],
        [1, 2, 3, 4, 5],
        [1, 2, 3, 0],
      ]) {
        source.data = Stream.value(bad);
        await updates.install(_next, (_) async => fail('Unexpected launch'));
        expect(updates.error, contains('не прошёл проверку'));
        expect(updates.busy, isFalse);
      }
    },
  );

  test('Failed handoff discards the verified installer', () async {
    source.pending.complete(_next);
    source.data = Stream.value(_bytes);
    await updates.check();
    late File verified;
    await updates.install(_next, (file) async {
      verified = file;
      expect(updates.launching, isTrue);
      return false;
    });
    expect(await verified.parent.exists(), isFalse);
    expect(updates.error, contains('открыть установщик'));
  });
}
