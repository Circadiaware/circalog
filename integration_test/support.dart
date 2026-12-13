import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A dedicated integration-test database shared by the two test processes.
/// Production path resolution is unchanged; this path is never the
/// application-support diary file, so a test cannot delete real diary data.
String integrationTestDatabasePath({String name = 'circalog'}) {
  final folder = name == 'circalog'
      ? 'circalog-integration'
      : 'circalog-integration-$name';
  return p.join(
    Directory.systemTemp.path,
    folder,
    'circalog.sqlite',
  );
}

/// Pumps in real time until the finder matches or the deadline expires. The
/// integration binding runs with real asynchronous I/O, unlike widget tests.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Timed out waiting for $finder');
}

/// Pumps in real time until the finder matches nothing or the deadline expires.
Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isEmpty) {
      return;
    }
  }
  fail('Timed out waiting for $finder to disappear');
}

/// Removes the test application-support database and its WAL companions. Used
/// only by the first process of the two-process sleep journey.
void deleteDatabaseFiles(String path) {
  for (final suffix in <String>['', '-wal', '-shm']) {
    final file = File('$path$suffix');
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}
