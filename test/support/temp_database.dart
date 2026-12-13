import 'dart:io';

import 'package:path/path.dart' as p;

/// A fresh database path in its own temporary directory. All filesystem work is
/// synchronous so a widget test's fake-async zone never waits on real I/O.
Future<String> tempDatabasePath() async {
  final directory = Directory.systemTemp.createTempSync('circalog_db_');
  return p.join(directory.path, 'circalog.sqlite');
}

/// Removes the test scratch. Windows can hold a just-closed database for a few
/// milliseconds while an external scanner releases it, so retry briefly and
/// leave the scratch behind rather than fail a passing test.
Future<void> removeDatabaseFiles(String databasePath) async {
  final directory = File(databasePath).parent;
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 20));
    }
  }
}
