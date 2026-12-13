import 'dart:io';

import 'package:path/path.dart' as p;

/// A fresh database path in its own temporary directory. The caller removes it
/// after closing the store so Windows does not keep a locked file behind.
Future<String> tempDatabasePath() async {
  final directory = await Directory.systemTemp.createTemp('circalog_db_');
  return p.join(directory.path, 'circalog.sqlite');
}

Future<void> removeDatabaseFiles(String databasePath) async {
  final directory = File(databasePath).parent;
  if (await directory.exists()) {
    await directory.delete(recursive: true);
  }
}
