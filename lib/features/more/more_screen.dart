import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../log/log_controller.dart';
import 'profiles_screen.dart';
import 'questions_screen.dart';
import 'types_screen.dart';

/// More groups local customization and device settings. M2 adds people here;
/// types and questions join the same list in their own tasks.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key, required this.controller});

  final LogController controller;

  @override
  Widget build(BuildContext context) {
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
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) =>
                    QuestionsScreen(store: controller.store),
              ),
            );
          },
        ),
        const Divider(),
        const ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text(CircalogStrings.moreLocalOnly),
        ),
      ],
    );
  }
}
