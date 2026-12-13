import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Returns the process-independent application-support path of the diary file.
/// The directory is created on first use. The same path is shared by every
/// process of this application, which is what makes sleep start survive a
/// restart.
Future<String> defaultDatabasePath() async {
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  return p.join(directory.path, 'circalog.sqlite');
}
