import 'package:circalog/data/export_service.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixture.dart';
import '../../support/fixtures.dart';

void main() {
  testWidgets(
    'editing after exchange links the selected tag, even with two identical names',
    (tester) async {
      final other = await diary();
      final imported = await other.ensureTag('Rest');
      final file = other.exports.exportSnapshot(ExportScope.definitions);
      final local = await diary();
      final event = await startNight(local);
      final existing = await local.ensureTag('Rest');
      local.imports.stage(file.bytes).importPreview({}).importApply();
      final editor = EditorController(
        store: local,
        event: event,
        type: sleepType(),
        person: inezPerson(),
        clock: fakeClockAt(morning),
      );
      addTearDown(editor.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: EventEditor(controller: editor, onSaved: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(existing.id.value), findsOneWidget);
      final choice = find.textContaining(imported.id.value);
      expect(choice, findsOneWidget);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(editor.selectedTagIds.single, imported.id);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();
      expect((await local.detailsFor(event)).tags.single.id, imported.id);
    },
  );
}
