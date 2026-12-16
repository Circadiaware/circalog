import 'package:flutter/widgets.dart';

import 'package:circalog/data/pairing/pairing_reset.dart';
import 'package:circalog/platform/path_provider_adapter.dart';

import 'app/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final databasePath = await defaultDatabasePath();
  runApp(
    CircalogApp(
      databasePath: databasePath,
      onResetPairingCustody: clearDefaultPairingVault,
    ),
  );
}
