import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../log/log_controller.dart';
import 'profiles_screen.dart';
import 'questions_screen.dart';
import 'types_screen.dart';

/// More groups local customization and device settings.
class MoreScreen extends StatefulWidget {
  const MoreScreen({super.key, required this.controller});

  final LogController controller;

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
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
                builder: (context) =>
                    QuestionsScreen(store: controller.store),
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
