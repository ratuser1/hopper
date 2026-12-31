import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'windows_release.dart';

/// Kept separate from proxy profiles so a failed update request never changes
/// the network configuration. No timer or HTTP request until the user opts in.
class WindowsUpdates extends ChangeNotifier {
  WindowsUpdates(this.prefs, {GitHubUpdates? source})
    : source = source ?? GitHubUpdates(),
      automatic = prefs.getBool(_enabledKey) ?? false;

  static const _enabledKey = 'hopper.windows.autoUpdates';
  static const _lastKey = 'hopper.windows.lastUpdateCheck';
  static const _period = Duration(days: 1);
  final SharedPreferences prefs;
  final GitHubUpdates source;
  bool automatic;
  bool checking = false;
  bool saving = false;
  bool launching = false;
  double? progress;
  String? error;
  bool checked = false;
  WindowsRelease? available;
  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  bool get busy => checking || progress != null;

  void schedule() {
    _timer?.cancel();
    if (_disposed || !automatic) return;
    final last = prefs.getInt(_lastKey) ?? 0;
    final elapsed = DateTime.now().millisecondsSinceEpoch - last;
    final wait = elapsed < 0 || elapsed >= _period.inMilliseconds
        ? const Duration(seconds: 15)
        : _period - Duration(milliseconds: elapsed);
    _timer = Timer(wait, () {
      if (automatic && !_disposed && !busy) unawaited(check());
    });
  }

  Future<void> setAutomatic(bool value) async {
    if (_disposed || saving || automatic == value) return;
    _timer?.cancel();
    if (!value && checking) {
      ++_generation;
      checking = false;
      source.cancel();
    }
    automatic = value;
    saving = true;
    error = null;
    notifyListeners();
    try {
      if (!await prefs.setBool(_enabledKey, value)) throw StateError('save');
    } catch (_) {
      automatic = false;
      error = 'Не удалось сохранить настройку. Проверьте свободное место.';
    } finally {
      saving = false;
      if (!_disposed) {
        notifyListeners();
        if (automatic) unawaited(check());
      }
    }
  }

  Future<void> check() async {
    if (busy || saving || _disposed) return;
    final token = ++_generation;
    _timer?.cancel();
    checking = true;
    error = null;
    notifyListeners();
    try {
      final release = await source.check();
      if (token != _generation) return;
      available = release;
      checked = true;
    } catch (_) {
      if (token == _generation) {
        error = 'Не удалось проверить GitHub. Повторите позже.';
      }
    } finally {
      if (token == _generation) {
        checking = false;
        notifyListeners();
        if (automatic) {
          try {
            await prefs.setInt(_lastKey, DateTime.now().millisecondsSinceEpoch);
          } catch (_) {
            /* Retry scheduling on the next launch. */
          }
          if (token == _generation) schedule();
        }
      }
    }
  }

  Future<void> install(
    WindowsRelease release,
    Future<bool> Function(File file) launch,
  ) async {
    if (_disposed ||
        busy ||
        !identical(release, available) ||
        !release.installable) {
      return;
    }
    final token = ++_generation;
    _timer?.cancel();
    error = null;
    progress = 0;
    notifyListeners();
    File? setup;
    var started = false;
    try {
      setup = await source.download(release, (value) {
        if (token == _generation && (value == 1 || value - progress! >= .01)) {
          progress = value;
          notifyListeners();
        }
      });
      if (token != _generation) return;
      launching = true;
      notifyListeners();
      started = await launch(setup);
      if (!started && token == _generation) {
        error = 'Не удалось открыть установщик. Повторите попытку.';
      }
    } on FormatException {
      if (token == _generation) {
        error = 'Файл обновления не прошёл проверку. Установка отменена.';
      }
    } catch (_) {
      if (token == _generation) {
        error = launching
            ? 'Не удалось открыть установщик. Повторите попытку.'
            : 'Не удалось скачать обновление. Проверьте сеть и свободное место.';
      }
    } finally {
      if (setup != null && !started) await GitHubUpdates.discard(setup);
      if (token == _generation) {
        launching = false;
        progress = null;
        notifyListeners();
        schedule();
      }
    }
  }

  void cancel() {
    if (launching || _disposed || !busy) return;
    ++_generation;
    source.cancel();
    checking = false;
    progress = null;
    notifyListeners();
    schedule();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _timer?.cancel();
    source.cancel();
    super.dispose();
  }
}
