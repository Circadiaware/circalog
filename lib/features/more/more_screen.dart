import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../data/pairing/pairing_runtime.dart';
import '../../data/sqlite_store.dart';
import '../../platform/exchange_files.dart';
import '../log/log_controller.dart';
import 'data_screen.dart';
import 'profiles_screen.dart';
import 'questions_screen.dart';
import 'session_links_screen.dart';
import 'types_screen.dart';

/// More groups local customization and device settings.
class MoreScreen extends StatefulWidget {
  const MoreScreen({
    super.key,
    required this.controller,
    this.files = const ExchangeFiles(),
    this.pairingRuntime,
    this.onResetPairingCustody,
    this.onReset,
  });

  final LogController controller;
  final ExchangeFiles files;
  final PairingRuntime? pairingRuntime;
  final Future<void> Function()? onResetPairingCustody;
  final VoidCallback? onReset;

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  @override
  void initState() {
    super.initState();
    _probeHaptics();
  }

  Future<void> _probeHaptics() async {
    await widget.controller.refreshSaveHapticsAvailability();
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hapticsAvailable = controller.saveHapticsAvailable;
    final hapticsUsable = hapticsAvailable == true;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        ListTile(
          key: const Key('more-people'),
          leading: const Icon(Icons.people_outline),
          title: const Text(CircalogStrings.peopleTitle),
          subtitle: const Text(CircalogStrings.profilesExplanation),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => ProfilesScreen(controller: controller),
              ),
            );
          },
        ),
        const Divider(),
        if (controller.store case final SqliteStore store) ...[
          ListTile(
            key: const Key('more-data'),
            leading: const Icon(Icons.folder_open_outlined),
            title: const Text('Data & devices'),
            subtitle: const Text('Back up, import or reset this device'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DataScreen(
                  store: store,
                  controller: controller,
                  files: widget.files,
                  pairingRuntime: widget.pairingRuntime,
                  onResetPairingCustody: widget.onResetPairingCustody,
                  onReset: widget.onReset,
                ),
              ),
            ),
          ),
          const Divider(),
        ],
        ListTile(
          key: const Key('more-types'),
          leading: const Icon(Icons.category_outlined),
          title: const Text(CircalogStrings.typesTitle),
          subtitle: const Text(CircalogStrings.typesSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => TypesScreen(controller: controller),
              ),
            );
          },
        ),
        const Divider(),
        ListTile(
          key: const Key('more-questions'),
          leading: const Icon(Icons.help_outline),
          title: const Text(CircalogStrings.questionsTitle),
          subtitle: const Text(CircalogStrings.questionsSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => QuestionsScreen(store: controller.store),
              ),
            );
            if (mounted) await controller.load();
          },
        ),
        const Divider(),
        ListTile(
          key: const Key('more-undo-window'),
          leading: const Icon(Icons.undo),
          title: const Text(CircalogStrings.undoWindow),
          subtitle: Text(
            CircalogStrings.undoWindowValue(
              controller.store.settings.undoWindowMinutes,
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _editUndoWindow,
        ),
        const Divider(),
        ListTile(
          key: const Key('more-session-links'),
          leading: const Icon(Icons.link),
          title: const Text(CircalogStrings.sleepLinksTitle),
          subtitle: const Text(CircalogStrings.sleepLinksSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            final person = controller.displayedPerson;
            if (person == null) {
              return;
            }
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => SessionLinksScreen(
                  store: controller.store,
                  person: person,
                  types: controller.types,
                  clock: controller.clock,
                  onChanged: () {
                    controller.load();
                  },
                ),
              ),
            );
          },
        ),
        const Divider(),
        SwitchListTile(
          key: const Key('more-save-haptics'),
          secondary: const Icon(Icons.vibration),
          title: const Text(CircalogStrings.saveHapticsTitle),
          subtitle: Text(
            hapticsAvailable == false
                ? CircalogStrings.saveHapticsUnavailable
                : CircalogStrings.saveHapticsHelp,
          ),
          value: hapticsUsable && controller.saveHapticsEnabled,
          onChanged: hapticsUsable
              ? (enabled) {
                  final saved = controller.setSaveHapticsEnabled(enabled);
                  if (!saved && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(CircalogStrings.saveHapticsNotSaved),
                      ),
                    );
                  }
                  setState(() {});
                }
              : null,
        ),
        const Divider(),
        const ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text(CircalogStrings.moreLocalOnly),
        ),
      ],
    );
  }

  Future<void> _editUndoWindow() async {
    final controller = widget.controller;
    final text = TextEditingController(
      text: controller.store.settings.undoWindowMinutes.toString(),
    );
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(CircalogStrings.undoWindow),
        content: TextField(
          key: const Key('undo-window-field'),
          controller: text,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: CircalogStrings.undoWindow,
            helperText: CircalogStrings.undoWindowHelp,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(CircalogStrings.cancel),
          ),
          FilledButton(
            key: const Key('undo-window-save'),
            onPressed: () {
              final parsed = int.tryParse(text.text.trim());
              Navigator.of(context).pop(parsed);
            },
            child: const Text(CircalogStrings.save),
          ),
        ],
      ),
    );
    text.dispose();
    if (minutes == null) {
      return;
    }
    controller.store.settings.undoWindowMinutes = minutes;
    if (mounted) {
      setState(() {});
    }
  }
}
