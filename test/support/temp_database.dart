import 'dart:io';

import 'package:path/path.dart' as p;

/// A fresh database path in its own temporary directory. All filesystem work is
/// synchronous so a widget test's fake-async zone never waits on real I/O.
Future<String> tempDatabasePath() async {
  final directory = Directory.systemTemp.createTempSync('circalog_db_');
  return p.join(directory.path, 'circalog.sqlite');
}

Future<void> removeDatabaseFiles(String databasePath) async {
  final directory = File(databasePath).parent;
  if (directory.existsSync()) {
    directory.deleteSync(recursive: true);
  }
}
