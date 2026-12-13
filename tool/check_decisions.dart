// Completeness gate for the two M0 decision records.
//
// The plan requires the local-store and peer-transport gates to be recorded
// before any package is acquired. This checker is deliberately about the shape
// and verdict of those records, not about the packages themselves: it can prove
// that a decision was written down, that both candidates sets were considered,
// and that the record names a fallback and a stop condition. It cannot prove a
// package is maintained; the record must say what remains unverified.
//
// Exit codes: 0 when both records are complete, 1 otherwise.

import 'dart:io';

const Map<String, String> _records = <String, String>{
  'local store': 'docs/decisions/0001-local-store.md',
  'peer transport': 'docs/decisions/0002-peer-transport.md',
};

const List<String> _requiredSections = <String>[
  'Decision',
  'Candidates',
  'Criteria',
  'Evidence',
  'Fallback',
  'Stop condition',
];

/// Candidate names the plan pins for the local-store comparison. The gate must
/// compare all three, even when one is clearly preferred.
const List<String> _localStoreCandidates = <String>['sqlite3', 'drift', 'sqflite'];

Future<void> main(List<String> arguments) async {
  if (arguments.contains('--help') || arguments.contains('-h')) {
    stdout.writeln('Usage: dart tool/check_decisions.dart');
    stdout.writeln(
      'Checks the local-store and peer-transport decision records for the '
      'required sections and an explicit verdict.',
    );
    exitCode = 0;
    return;
  }
  if (arguments.isNotEmpty) {
    stderr.writeln('FAIL: unknown argument: ${arguments.first}');
    exitCode = 64;
    return;
  }

  stdout.writeln('Checking decision records.');
  final failures = <String>[];
  final verdicts = <String, String>{};

  for (final entry in _records.entries) {
    final label = entry.key;
    final path = entry.value;
    final file = File(path);
    if (!file.existsSync()) {
      failures.add('$label: $path is missing');
      stdout.writeln('- $label: MISSING ($path)');
      continue;
    }
    final text = file.readAsStringSync();
    final sections = _parseSections(text);
    final recordFailures = <String>[];

    for (final section in _requiredSections) {
      final content = sections[section];
      if (content == null || content.trim().isEmpty) {
        recordFailures.add('section "$section" is missing or empty');
      }
    }

    final decision = sections['Decision'] ?? '';
    final verdict = _verdictOf(decision);
    if (verdict == null) {
      recordFailures.add(
        'Decision must contain an explicit "Chosen" or "Deferred" verdict',
      );
    } else {
      verdicts[label] = verdict;
    }

    final candidates = sections['Candidates'] ?? '';
    final candidateCount = candidates
        .split('\n')
        .where((line) {
          final trimmed = line.trimLeft();
          return trimmed.startsWith('- ') || trimmed.startsWith('* ');
        })
        .length;
    if (candidateCount < 2) {
      recordFailures.add('Candidates must list at least two options');
    }

    if (label == 'local store') {
      final lower = text.toLowerCase();
      for (final candidate in _localStoreCandidates) {
        if (!lower.contains(candidate)) {
          recordFailures.add('candidate "$candidate" is not compared');
        }
      }
    }

    if (RegExp(r'(:|version)\s*(any|\*)\s*$', multiLine: true).hasMatch(text)) {
      recordFailures.add('an unbounded version constraint is recorded');
    }

    if (recordFailures.isEmpty) {
      stdout.writeln(
        '- $label: PASS ($verdict; $candidateCount candidates; '
        '${sections.length} sections)',
      );
    } else {
      stdout.writeln('- $label: FAIL ($path)');
      for (final failure in recordFailures) {
        stdout.writeln('    $failure');
        failures.add('$label: $failure');
      }
    }
  }

  if (failures.isNotEmpty) {
    stderr.writeln('FAIL: ${failures.length} decision-record problem(s).');
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'PASS: both records complete; local store ${verdicts['local store']}; '
    'peer transport ${verdicts['peer transport']}; no unbounded version '
    'constraint.',
  );
  exitCode = 0;
}

/// Splits a Markdown record into level-two sections keyed by heading text.
Map<String, String> _parseSections(String text) {
  final headings = RegExp(r'^## +(.+)$', multiLine: true).allMatches(text).toList();
  final sections = <String, String>{};
  for (var index = 0; index < headings.length; index++) {
    final heading = headings[index];
    final start = heading.end;
    final end = index + 1 < headings.length
        ? headings[index + 1].start
        : text.length;
    sections[heading.group(1)!.trim()] = text.substring(start, end).trim();
  }
  return sections;
}

String? _verdictOf(String decision) {
  final lower = decision.toLowerCase();
  final chosen = lower.contains('chosen');
  final deferred = lower.contains('deferred');
  if (chosen && deferred) {
    return 'Chosen+Deferred';
  }
  if (chosen) {
    return 'Chosen';
  }
  if (deferred) {
    return 'Deferred';
  }
  return null;
}
