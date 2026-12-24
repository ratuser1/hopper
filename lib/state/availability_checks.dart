import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../models/availability.dart';
import '../models/proxy.dart';

typedef CheckRequest = Future<CheckResult> Function(
  List<Proxy>,
  CheckTarget,
  Duration,
);

class CheckReport {
  CheckReport(this.chain, this.targets);
  final List<Proxy> chain;
  final List<CheckTarget> targets;
  final Map<CheckTarget, CheckResult> results = {};
  DateTime? finishedAt;
  bool get running => finishedAt == null;
  int get available => results.values.where((r) => r.ok).length;
  String get summary => '$available из ${targets.length}';
}

/// The pool is shared between list checks and editor previews. Editing a
/// profile or changing addresses invalidates queued work and late responses.
class AvailabilityChecks extends ChangeNotifier {
  AvailabilityChecks(this._request, {this.onFinished});
  final CheckRequest _request;
  final VoidCallback? onFinished;
  final _queue = Queue<(String, CheckReport, CheckTarget)>();
  final _reports = <String, CheckReport>{};
  int _workers = 0;
  bool _disposed = false;
  CheckSettings _settings = CheckSettings();
  CheckSettings get settings => _settings;
  CheckReport? operator [](String id) => _reports[id];
  bool get running => _reports.values.any((r) => r.running);

  // Keep the latest completed result per saved proxy, never a draft,
  // partial response, URL history, credential or response body.
  Map<String, Object> snapshot() => {
    for (final entry in _reports.entries)
      if (entry.key.isNotEmpty && !entry.value.running)
        entry.key: {
          'time': entry.value.finishedAt!.toUtc().toIso8601String(),
          'results': {
            for (final r in entry.value.results.entries)
              r.key.address: [r.value.status.name, r.value.message, r.value.ms],
          },
        },
  };

  void restore(
    Object? saved,
    List<Proxy> Function(Proxy) route,
    Iterable<Proxy> profiles,
  ) {
    final targets = settings.selected;
    if (saved is! Map || targets.isEmpty) return;
    for (final proxy in profiles) {
      final item = saved[proxy.id];
      if (item is! Map || item['time'] is! String || item['results'] is! Map) {
        continue;
      }
      final time = DateTime.tryParse(item['time']);
      if (time == null) continue;
      final report = CheckReport(route(proxy), targets)
        ..finishedAt = time.toLocal();
      for (final target in targets) {
        if (item['results'][target.address] case [
          final String status,
          final String message,
          final int? ms,
        ]) {
          final parsed = CheckStatus.values.asNameMap()[status];
          if (parsed != null && message.length <= 128) {
            report.results[target] = CheckResult(parsed, message, ms);
          }
        }
      }
      if (report.results.length == targets.length) _reports[proxy.id] = report;
    }
  }

  void configure(CheckSettings value) {
    _settings = value;
    _queue.clear();
    _reports.clear();
    notifyListeners();
  }

  void invalidate(String proxyId) {
    _reports.removeWhere((_, r) => r.chain.any((p) => p.id == proxyId));
    _queue.removeWhere((task) => !identical(_reports[task.$1], task.$2));
    notifyListeners();
  }

  void forgetDraft() {
    if (_disposed) return;
    _reports.remove('');
    _queue.removeWhere((task) => task.$1.isEmpty);
    notifyListeners();
  }

  void start(Map<String, List<Proxy>> routes) {
    final targets = _settings.selected;
    if (_disposed || targets.isEmpty) return;
    for (final entry in routes.entries) {
      final id = entry.key;
      if (_reports[id]?.running == true || entry.value.isEmpty) continue;
      final report = CheckReport(entry.value, targets);
      _reports[id] = report;
      for (final target in targets) {
        _queue.add((id, report, target));
      }
    }
    notifyListeners();
    while (_workers < 4 && _queue.isNotEmpty) {
      _workers++;
      unawaited(_work());
    }
  }

  Future<void> _work() async {
    try {
      while (_queue.isNotEmpty) {
        final (id, report, target) = _queue.removeFirst();
        if (!identical(_reports[id], report)) continue;
        CheckResult result;
        try {
          result = await _request(
            report.chain,
            target,
            Duration(seconds: settings.seconds),
          );
        } catch (_) {
          result = const CheckResult(CheckStatus.failed, 'Ошибка соединения');
        }
        if (_disposed || !identical(_reports[id], report)) continue;
        report.results[target] = result;
        if (report.results.length == report.targets.length) {
          report.finishedAt = DateTime.now();
          if (id.isNotEmpty &&
              !_reports.entries.any(
                (e) => e.key.isNotEmpty && e.value.running,
              )) {
            onFinished?.call();
          }
        }
        notifyListeners();
      }
    } finally {
      _workers--;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    _reports.clear();
    super.dispose();
  }
}
