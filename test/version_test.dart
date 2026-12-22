import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hopper/version.dart';

void main() {
  test('version shown in settings matches the release version', () {
    final pubspec = File('pubspec.yaml').readAsLinesSync();
    final version = pubspec.singleWhere((line) => line.startsWith('version:'));
    expect(
      version.substring('version:'.length).trim().split('+').first,
      hopperVersion,
    );
  });
}
