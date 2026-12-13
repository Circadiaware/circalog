import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/ids.dart';
import '../../domain/question.dart';

/// Ordered shared questions. Definitions apply to every person; answers stay
/// on one event only.
class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({super.key, required this.store});

  final LocalStore store;

  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  List<Question> _questions = const <Question>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final questions = await widget.store.questions();
    if (!mounted) {
      return;
    }
    setState(() {
      _questions = questions;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(CircalogStrings.questionsTitle)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                if (_questions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(CircalogStrings.emptyHistory),
                  ),
                for (var index = 0; index < _questions.length; index++)
                  ListTile(
                    key: Key('question-${_questions[index].id.value}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(_questions[index].prompt),
                    subtitle: Text(
                      _subtitle(_questions[index]),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          tooltip: CircalogStrings.moveUp,
                          onPressed: index == 0
                              ? null
                              : () => _move(index, index - 1),
                          icon: const Icon(Icons.arrow_upward),
                        ),
                        IconButton(
                          tooltip: CircalogStrings.moveDown,
                          onPressed: index == _questions.length - 1
                              ? null
                              : () => _move(index, index + 1),
                          icon: const Icon(Icons.arrow_downward),
                        ),
                        IconButton(
                          key: Key(
                            'question-edit-${_questions[index].id.value}',
                          ),
                          tooltip: CircalogStrings.editQuestion,
                          onPressed: () => _edit(_questions[index]),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          key: Key(
                            'question-delete-${_questions[index].id.value}',
                          ),
                          tooltip: CircalogStrings.delete,
                          onPressed: () => _delete(_questions[index]),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('question-add'),
        onPressed: () => _edit(null),
        icon: const Icon(Icons.add),
        label: const Text(CircalogStrings.addQuestion),
      ),
    );
  }

  String _subtitle(Question question) {
    final parts = <String>[
      switch (question.kind) {
        QuestionKind.rating => CircalogStrings.rating,
        QuestionKind.yesNo => CircalogStrings.yesNo,
        QuestionKind.text => CircalogStrings.text,
      },
      switch (question.askTiming) {
        AskTiming.onEdit => CircalogStrings.onEdit,
        AskTiming.afterStart => CircalogStrings.afterStart,
        AskTiming.afterEnd => CircalogStrings.afterEnd,
        AskTiming.nextStart => CircalogStrings.nextStart,
      },
      if (question.required) CircalogStrings.required,
    ];
    return parts.join(' · ');
  }

  Future<void> _move(int from, int to) async {
    final reordered = <Question>[..._questions];
    final moved = reordered.removeAt(from);
    reordered.insert(to, moved);
    for (var index = 0; index < reordered.length; index++) {
      final question = reordered[index].copyWith(position: index);
      await widget.store.saveQuestion(question);
    }
    await _load();
  }

  Future<void> _edit(Question? existing) async {
    final draft = await showDialog<Question>(
      context: context,
      builder: (context) => _QuestionDialog(
        existing: existing,
        nextPosition: _questions.length,
      ),
    );
    if (draft == null) {
      return;
    }
    try {
      await widget.store.saveQuestion(draft);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(CircalogStrings.questionNotSaved)),
        );
      }
    }
  }

  Future<void> _delete(Question question) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(CircalogStrings.delete),
        content: const Text(CircalogStrings.questionDeleteConfirm),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(CircalogStrings.cancel),
          ),
          FilledButton(
            key: const Key('question-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(CircalogStrings.delete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.store.deleteQuestion(question.id);
      await _load();
    }
  }
}

class _QuestionDialog extends StatefulWidget {
  const _QuestionDialog({required this.existing, required this.nextPosition});

  final Question? existing;
  final int nextPosition;

  @override
  State<_QuestionDialog> createState() => _QuestionDialogState();
}

class _QuestionDialogState extends State<_QuestionDialog> {
  late final TextEditingController _prompt;
  late QuestionKind _kind;
  late AskTiming _timing;
  late bool _required;
  String? _issue;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _prompt = TextEditingController(text: existing?.prompt ?? '');
    _kind = existing?.kind ?? QuestionKind.text;
    _timing = existing?.askTiming ?? AskTiming.afterEnd;
    _required = existing?.required ?? false;
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? CircalogStrings.addQuestion
            : CircalogStrings.editQuestion,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('question-prompt-field'),
              controller: _prompt,
              autofocus: true,
              decoration: InputDecoration(
                labelText: CircalogStrings.prompt,
                errorText: _issue,
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<QuestionKind>(
              key: const Key('question-kind'),
              initialValue: _kind,
              decoration: const InputDecoration(
                labelText: CircalogStrings.questionKind,
              ),
              items: const <DropdownMenuItem<QuestionKind>>[
                DropdownMenuItem(
                  value: QuestionKind.rating,
                  child: Text(CircalogStrings.rating),
                ),
                DropdownMenuItem(
                  value: QuestionKind.yesNo,
                  child: Text(CircalogStrings.yesNo),
                ),
                DropdownMenuItem(
                  value: QuestionKind.text,
                  child: Text(CircalogStrings.text),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _kind = value);
                }
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<AskTiming>(
              key: const Key('question-timing'),
              initialValue: _timing,
              decoration: const InputDecoration(
                labelText: CircalogStrings.askTiming,
              ),
              items: const <DropdownMenuItem<AskTiming>>[
                DropdownMenuItem(
                  value: AskTiming.onEdit,
                  child: Text(CircalogStrings.onEdit),
                ),
                DropdownMenuItem(
                  value: AskTiming.afterStart,
                  child: Text(CircalogStrings.afterStart),
                ),
                DropdownMenuItem(
                  value: AskTiming.afterEnd,
                  child: Text(CircalogStrings.afterEnd),
                ),
                DropdownMenuItem(
                  value: AskTiming.nextStart,
                  child: Text(CircalogStrings.nextStart),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _timing = value);
                }
              },
            ),
            SwitchListTile(
              key: const Key('question-required'),
              contentPadding: EdgeInsets.zero,
              title: const Text(CircalogStrings.required),
              value: _required,
              onChanged: (value) => setState(() => _required = value),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('question-save'),
          onPressed: _save,
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }

  void _save() {
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      setState(() {
        _issue = CircalogStrings.nameRequired;
      });
      return;
    }
    final existing = widget.existing;
    Navigator.of(context).pop(
      Question(
        id: existing?.id ?? QuestionId(newId()),
        prompt: prompt,
        kind: _kind,
        askTiming: _timing,
        required: _required,
        position: existing?.position ?? widget.nextPosition,
      ),
    );
  }
}
