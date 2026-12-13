import 'package:material_ui/material_ui.dart';

import 'navigation_shell.dart';
import 'strings.dart';
import 'theme.dart';

/// The application root. Screens refresh from committed store state; this
/// widget only owns the theme and the navigation shell.
class CircalogApp extends StatelessWidget {
  const CircalogApp({super.key, required this.databasePath});

  /// Absolute path of the durable local SQLite file used by the diary store.
  final String databasePath;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: CircalogStrings.appTitle,
      theme: circalogTheme(),
      home: const NavigationShell(),
    );
  }
}
