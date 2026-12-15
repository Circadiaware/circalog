import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../domain/person.dart';
import '../log/log_controller.dart';

/// Local people management. A profile is a diary owner on this device, not a
/// login or a security boundary: switching only changes which diary is shown.
class ProfilesScreen extends StatelessWidget {
  const ProfilesScreen({super.key, required this.controller});

  final LogController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(title: const Text(CircalogStrings.peopleTitle)),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                key: const Key('profiles-explanation'),
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    CircalogStrings.profilesExplanation,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final person in controller.people)
                ListTile(
                  key: Key('profile-${person.id.value}'),
                  leading: Icon(
                    person.id == controller.person?.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(controller.ownerLabel(person)),
                  subtitle: person.id == controller.person?.id
                      ? const Text(CircalogStrings.selected)
                      : null,
                  enabled: !controller.isSaving,
                  onTap: controller.isSaving
                      ? null
                      : () => _select(context, person),
                  trailing: IconButton(
                    key: Key('profile-rename-${person.id.value}'),
                    tooltip: CircalogStrings.renamePerson,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _rename(context, person),
                  ),
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('profiles-add'),
            onPressed: () => _add(context),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text(CircalogStrings.addPerson),
          ),
        );
      },
    );
  }

  Future<void> _select(BuildContext context, Person person) async {
    await controller.switchPerson(person.id);
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _add(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _PersonNameDialog(
        title: CircalogStrings.addPerson,
        confirm: CircalogStrings.create,
      ),
    );
    if (name == null || name.isEmpty) {
      return;
    }
    try {
      await controller.createPerson(name);
    } catch (_) {
      if (context.mounted) {
        _showFailure(context);
      }
    }
  }

  Future<void> _rename(BuildContext context, Person person) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _PersonNameDialog(
        title: CircalogStrings.renamePerson,
        confirm: CircalogStrings.save,
        initial: person.displayName,
      ),
    );
    if (name == null || name.isEmpty || name == person.displayName) {
      return;
    }
    try {
      await controller.renamePerson(person.id, name);
    } catch (_) {
      if (context.mounted) {
        _showFailure(context);
      }
    }
  }

  void _showFailure(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text(CircalogStrings.personNotSaved)),
    );
  }
}

class _PersonNameDialog extends StatefulWidget {
  const _PersonNameDialog({
    required this.title,
    required this.confirm,
    this.initial = '',
  });

  final String title;
  final String confirm;
  final String initial;

  @override
  State<_PersonNameDialog> createState() => _PersonNameDialogState();
}

class _PersonNameDialogState extends State<_PersonNameDialog> {
  late final TextEditingController _name;
  String? _issue;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('person-name-field'),
        controller: _name,
        autofocus: true,
        decoration: InputDecoration(
          labelText: CircalogStrings.personName,
          errorText: _issue,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('person-name-confirm'),
          onPressed: _submit,
          child: Text(widget.confirm),
        ),
      ],
    );
  }

  void _submit() {
    final value = _name.text.trim();
    if (value.isEmpty) {
      setState(() {
        _issue = CircalogStrings.nameRequired;
      });
      return;
    }
    Navigator.of(context).pop(value);
  }
}
