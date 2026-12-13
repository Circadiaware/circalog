// Baseline and toolchain preflight for Circalog.
//
// This script is deliberately standalone: it uses only dart:io so that it can
// run before the Flutter package exists. It never installs anything. Its job is
// to prove that the checkout descends from the approved-design merge, that the
// worktree was clean before the record was written, and to capture the exact
// toolchain versions and doctor gaps in docs/decisions/0000-baseline.md.
//
// Two modes exist:
//   * default (recording): run the gate, then write the baseline record;
//   * --verify-record: read the committed record and check that the current
//     checkout still descends from it and that the tool versions still match.
//     This mode never writes, so a later milestone can recheck the baseline
//     without dirtying the historical record.
//
// Absolute paths under the user profile are replaced with <user-profile>, and
// the local external adb directory with <external-adb>. Everything else is the
// command output verbatim, normalised to LF so the tracked record is stable.

import 'dart:convert';
import 'dart:io';

/// The approved-design merge that every implementation commit must descend
/// from. The plan pins this exact commit as the only checked baseline advance.
const String defaultRequiredAncestor =
    '7fb0ca5112dd141d4d416b163f8fbb2714ceb9f4';

/// Project-relative location of the recorded baseline.
const String defaultRecordPath = 'docs/decisions/0000-baseline.md';

Future<void> main(List<String> arguments) async {
  final options = _Options.parse(arguments);
  if (options.help) {
    _printUsage();
    exitCode = 0;
    return;
  }
  if (options.verifyRecord) {
    exitCode = await _verifyRecord(options);
    return;
  }
  exitCode = await _recordBaseline(options);
}

/// Parsed command-line options. The parser is intentionally small because the
/// script must remain runnable without any package dependency.
class _Options {
  const _Options({
    required this.requiredAncestor,
    required this.recordPath,
    required this.verifyRecord,
    required this.help,
  });

  final String requiredAncestor;
  final String recordPath;
  final bool verifyRecord;
  final bool help;

  static _Options parse(List<String> arguments) {
    var ancestor = defaultRequiredAncestor;
    var record = defaultRecordPath;
    var verify = false;
    var help = false;
    for (var index = 0; index < arguments.length; index++) {
      final argument = arguments[index];
      switch (argument) {
        case '--required-ancestor':
          if (index + 1 >= arguments.length) {
            _failUsage('--required-ancestor needs a commit value');
          }
          ancestor = arguments[++index];
        case '--record':
          if (index + 1 >= arguments.length) {
            _failUsage('--record needs a project-relative path');
          }
          record = arguments[++index];
        case '--verify-record':
          verify = true;
        case '--help':
        case '-h':
          help = true;
        default:
          _failUsage('unknown argument: $argument');
      }
    }
    return _Options(
      requiredAncestor: ancestor,
      recordPath: record,
      verifyRecord: verify,
      help: help,
    );
  }

  static Never _failUsage(String message) {
    stderr.writeln('FAIL: $message');
    _printUsage();
    exit(64);
  }
}

void _printUsage() {
  stdout.writeln('Usage: dart tool/preflight.dart [options]');
  stdout.writeln('  --required-ancestor <sha>  Commit that HEAD must descend from.');
  stdout.writeln('  --record <path>            Project-relative baseline record path.');
  stdout.writeln('  --verify-record            Read-only recheck of the committed record.');
  stdout.writeln('  --help                     Show this help.');
}

/// Runs the gate and writes the baseline record. Returns the process exit code:
/// 0 PASS, 1 FAIL (baseline or cleanliness), 2 BLOCKED (missing tool).
Future<int> _recordBaseline(_Options options) async {
  stdout.writeln('Preflight: recording baseline and toolchain.');

  // Tool availability is checked before any repository assertion: a missing
  // Flutter or Dart SDK is a BLOCKED environment, not a code failure, and this
  // script must never attempt to install one.
  final flutterProbe = await _run('flutter', <String>['--version'], shell: true);
  if (!flutterProbe.ok) {
    stderr.writeln('BLOCKED: flutter is not available on PATH.');
    stderr.writeln(flutterProbe.describeFailure());
    return 2;
  }
  final dartProbe = await _run('dart', <String>['--version'], shell: true);
  if (!dartProbe.ok) {
    stderr.writeln('BLOCKED: dart is not available on PATH.');
    stderr.writeln(dartProbe.describeFailure());
    return 2;
  }

  final headResult = await _run('git', <String>['rev-parse', 'HEAD']);
  if (!headResult.ok) {
    stderr.writeln('FAIL: git rev-parse HEAD failed.');
    stderr.writeln(headResult.describeFailure());
    return 1;
  }
  final head = headResult.stdoutText.trim();

  final ancestorResult = await _run('git', <String>[
    'merge-base',
    '--is-ancestor',
    options.requiredAncestor,
    'HEAD',
  ]);
  final ancestorPresent = ancestorResult.exitCode == 0;
  if (!ancestorPresent) {
    stderr.writeln(
      'FAIL: required ancestor ${options.requiredAncestor} is not an ancestor '
      'of HEAD $head.',
    );
    stderr.writeln(ancestorResult.describeFailure());
    return 1;
  }

  // The gate runs before its own commit, so its new script and the record it
  // is about to write are expected to be untracked. They are the only allowed
  // entries: any other staged, modified or untracked path keeps the gate red.
  // Listing all untracked files avoids treating a collapsed "?? tool/" line
  // as an unrelated directory.
  final statusResult = await _run(
    'git',
    <String>['status', '--porcelain', '--untracked-files=all'],
  );
  if (!statusResult.ok) {
    stderr.writeln('FAIL: git status --porcelain failed.');
    stderr.writeln(statusResult.describeFailure());
    return 1;
  }
  final statusText = statusResult.stdoutText.trim();
  final ownArtifacts = <String>{
    'tool/preflight.dart',
    _normaliseRelativePath(options.recordPath),
  };
  final statusLines = statusText.isEmpty
      ? <String>[]
      : statusText.split('\n').where((line) => line.trim().isNotEmpty).toList();
  final unrelatedLines = statusLines
      .where((line) => !ownArtifacts.contains(_pathFromPorcelainLine(line)))
      .toList();
  final worktreeClean = unrelatedLines.isEmpty;
  if (!worktreeClean) {
    stderr.writeln('FAIL: worktree has changes outside this task:');
    stderr.writeln(unrelatedLines.join('\n'));
    return 1;
  }

  final flutterVersion = await _run(
    'flutter',
    <String>['--version'],
    shell: true,
  );
  final dartVersion = await _run('dart', <String>['--version'], shell: true);
  final doctor = await _run(
    'flutter',
    <String>['doctor', '-v'],
    shell: true,
  );
  final devices = await _run('flutter', <String>['devices'], shell: true);

  if (!doctor.ok) {
    stderr.writeln('FAIL: flutter doctor -v did not complete.');
    stderr.writeln(doctor.describeFailure());
    return 1;
  }

  final recordedAt = DateTime.now().toUtc().toIso8601String();
  final record = _buildRecord(
    options: options,
    head: head,
    ancestorPresent: ancestorPresent,
    worktreeClean: worktreeClean,
    statusText: statusText,
    ownArtifacts: ownArtifacts,
    flutterVersion: flutterVersion,
    dartVersion: dartVersion,
    doctor: doctor,
    devices: devices,
    recordedAt: recordedAt,
  );

  final recordFile = File(options.recordPath);
  recordFile.parent.createSync(recursive: true);
  recordFile.writeAsStringSync(record, flush: true);

  if (!record.contains(head)) {
    stderr.writeln('FAIL: the record does not contain the exact HEAD $head.');
    return 1;
  }

  stdout.writeln('Flutter: ${_firstLine(flutterVersion.stdoutText)}');
  stdout.writeln('Dart: ${_firstLine(dartVersion.stdoutText)}');
  _printDoctorFacts(doctor.stdoutText);
  stdout.writeln('Baseline HEAD: $head');
  stdout.writeln('Required ancestor present: $ancestorPresent');
  stdout.writeln(
    'Worktree unchanged outside this task before recording: $worktreeClean',
  );
  stdout.writeln('Recorded: ${options.recordPath}');
  stdout.writeln('PASS: baseline recorded; no installation attempted.');
  return 0;
}

/// Read-only recheck used at the end of a milestone. It proves that the
/// committed record still describes an ancestor of the current HEAD and that
/// the recorded Flutter and Dart versions match the running toolchain.
Future<int> _verifyRecord(_Options options) async {
  final recordFile = File(options.recordPath);
  if (!recordFile.existsSync()) {
    stderr.writeln('FAIL: baseline record ${options.recordPath} is missing.');
    return 1;
  }
  final record = recordFile.readAsStringSync();
  final headMatch = RegExp(
    r'^- Baseline HEAD: ([0-9a-f]{40})$',
    multiLine: true,
  ).firstMatch(record);
  if (headMatch == null) {
    stderr.writeln('FAIL: the record does not name an exact baseline HEAD.');
    return 1;
  }
  final recordedHead = headMatch.group(1)!;

  final currentHeadResult = await _run('git', <String>['rev-parse', 'HEAD']);
  if (!currentHeadResult.ok) {
    stderr.writeln('FAIL: git rev-parse HEAD failed during verification.');
    return 1;
  }
  final currentHead = currentHeadResult.stdoutText.trim();

  final ancestorResult = await _run('git', <String>[
    'merge-base',
    '--is-ancestor',
    recordedHead,
    'HEAD',
  ]);
  if (ancestorResult.exitCode != 0) {
    stderr.writeln(
      'FAIL: recorded baseline $recordedHead is not an ancestor of $currentHead.',
    );
    return 1;
  }

  final requiredSections = <String>[
    '## git rev-parse HEAD',
    '## flutter --version',
    '## dart --version',
    '## flutter doctor -v',
    '## flutter devices',
  ];
  for (final section in requiredSections) {
    if (!record.contains(section)) {
      stderr.writeln('FAIL: the record is missing section "$section".');
      return 1;
    }
  }

  final flutterProbe = await _run('flutter', <String>['--version'], shell: true);
  final dartProbe = await _run('dart', <String>['--version'], shell: true);
  if (!flutterProbe.ok || !dartProbe.ok) {
    stderr.writeln('BLOCKED: Flutter or Dart is no longer available on PATH.');
    return 2;
  }
  final recordedFlutter = RegExp(
    r'^- Flutter version: ([0-9][0-9.]*)',
    multiLine: true,
  ).firstMatch(record)?.group(1);
  final recordedDart = RegExp(
    r'^- Dart version: ([0-9][0-9.]*)',
    multiLine: true,
  ).firstMatch(record)?.group(1);
  final currentFlutter = RegExp(r'Flutter ([0-9][0-9.]*)')
      .firstMatch(flutterProbe.stdoutText)?.group(1);
  final currentDart = RegExp(r'Dart SDK version: ([0-9][0-9.]*)')
      .firstMatch(dartProbe.stdoutText)?.group(1);
  if (recordedFlutter != currentFlutter || recordedDart != currentDart) {
    stderr.writeln(
      'FAIL: toolchain changed since the record: '
      'Flutter $recordedFlutter -> $currentFlutter, '
      'Dart $recordedDart -> $currentDart.',
    );
    return 1;
  }

  stdout.writeln(
    'PASS: record baseline $recordedHead is an ancestor of $currentHead; '
    'Flutter $currentFlutter and Dart $currentDart match.',
  );
  return 0;
}

String _buildRecord({
  required _Options options,
  required String head,
  required bool ancestorPresent,
  required bool worktreeClean,
  required String statusText,
  required Set<String> ownArtifacts,
  required _CommandResult flutterVersion,
  required _CommandResult dartVersion,
  required _CommandResult doctor,
  required _CommandResult devices,
  required String recordedAt,
}) {
  final buffer = StringBuffer();
  buffer.writeln('# Baseline and toolchain record');
  buffer.writeln();
  buffer.writeln(
    'Recorded by `tool/preflight.dart`, which runs only after the approved '
    'design merge is present. The script does not install anything. Absolute '
    'paths under the user profile are replaced with `<user-profile>` and the '
    'local external adb directory with `<external-adb>`; command output is '
    'otherwise verbatim and normalised to LF.',
  );
  buffer.writeln();
  buffer.writeln('## Facts');
  buffer.writeln();
  buffer.writeln('- Recorded at (UTC): $recordedAt');
  buffer.writeln('- Baseline HEAD: $head');
  buffer.writeln('- Required ancestor: ${options.requiredAncestor}');
  buffer.writeln('- Required ancestor present: $ancestorPresent');
  buffer.writeln(
    '- Worktree unchanged outside this task before recording: $worktreeClean',
  );
  buffer.writeln(
    '- Task artifacts allowed before their commit: ${ownArtifacts.join(', ')}',
  );
  buffer.writeln(
    '- Flutter version: ${_versionToken(flutterVersion.stdoutText, r'Flutter ([0-9][^ ]*)')}',
  );
  buffer.writeln(
    '- Dart version: ${_versionToken(dartVersion.stdoutText, r'Dart SDK version: ([0-9][^ ]*)')}',
  );
  buffer.writeln();
  buffer.writeln('## Commands');
  _appendCommand(buffer, 'git rev-parse HEAD', _CommandResult(
    exitCode: 0,
    stdoutText: '$head\n',
    stderrText: '',
    started: true,
  ));
  _appendCommand(buffer, 'git merge-base --is-ancestor (required ancestor)', _CommandResult(
    exitCode: ancestorPresent ? 0 : 1,
    stdoutText: '',
    stderrText: '',
    started: true,
  ));
  _appendCommand(buffer, 'git status --porcelain', _CommandResult(
    exitCode: 0,
    stdoutText: statusText.isEmpty ? '' : '$statusText\n',
    stderrText: '',
    started: true,
  ));
  _appendCommand(buffer, 'flutter --version', flutterVersion);
  _appendCommand(buffer, 'dart --version', dartVersion);
  _appendCommand(buffer, 'flutter doctor -v', doctor);
  _appendCommand(buffer, 'flutter devices', devices);

  buffer.writeln('## Doctor gaps');
  buffer.writeln();
  final gaps = doctor.stdoutText
      .split('\n')
      .map((line) => line.trimRight())
      .where((line) {
    final trimmed = line.trimLeft();
    return trimmed.startsWith('!') ||
        trimmed.startsWith('[X]') ||
        trimmed.startsWith('Doctor found issues');
  }).toList();
  if (gaps.isEmpty) {
    buffer.writeln('None reported by `flutter doctor -v`.');
  } else {
    for (final gap in gaps) {
      buffer.writeln('- $gap');
    }
  }
  buffer.writeln();
  buffer.writeln('## Verdict');
  buffer.writeln();
  buffer.writeln(
    'PASS: the approved-design merge is an ancestor, the exact HEAD is '
    'recorded, and the worktree was unchanged outside this task before the '
    'record was written. Missing prerequisites remain gaps to report, not '
    'installations to run.',
  );
  return buffer.toString();
}

void _appendCommand(
  StringBuffer buffer,
  String label,
  _CommandResult result,
) {
  buffer.writeln();
  buffer.writeln('## $label');
  buffer.writeln();
  buffer.writeln('Exit code: ${result.exitCode}');
  buffer.writeln();
  buffer.writeln('```text');
  final output = '${result.stdoutText}${result.stderrText}';
  final normalised = _sanitize(output).trimRight();
  buffer.writeln(normalised.isEmpty ? '(no output)' : normalised);
  buffer.writeln('```');
  buffer.writeln();
}

String _versionToken(String output, String pattern) {
  final match = RegExp(pattern).firstMatch(output);
  return match?.group(1)?.trim() ?? 'unknown';
}

String _firstLine(String text) {
  final normalised = _sanitize(text).trim();
  if (normalised.isEmpty) {
    return '(no output)';
  }
  return normalised.split('\n').first;
}

void _printDoctorFacts(String doctorOutput) {
  for (final line in doctorOutput.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('[√]') ||
        trimmed.startsWith('[!]') ||
        trimmed.startsWith('[X]') ||
        trimmed.startsWith('Doctor found issues')) {
      stdout.writeln(trimmed);
    }
  }
}

/// Normalises a project-relative path so the own-artifact allowlist compares
/// slash styles consistently.
String _normaliseRelativePath(String path) {
  var normalised = path.replaceAll('\\', '/');
  while (normalised.startsWith('./')) {
    normalised = normalised.substring(2);
  }
  return normalised;
}

/// Extracts the destination path from one `git status --porcelain` line,
/// including the rename form `old -> new`.
String _pathFromPorcelainLine(String line) {
  if (line.length <= 3) {
    return '';
  }
  var path = line.substring(3).trim();
  final renameArrow = path.indexOf(' -> ');
  if (renameArrow >= 0) {
    path = path.substring(renameArrow + 4);
  }
  return _normaliseRelativePath(path.replaceAll('"', ''));
}

/// Replaces user-specific absolute path prefixes while retaining enough
/// context to understand the doctor output.
String _sanitize(String value) {
  var text = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final home = Platform.environment['USERPROFILE'];
  if (home != null && home.isNotEmpty) {
    text = text.replaceAll(home, '<user-profile>');
    text = text.replaceAll(home.replaceAll('\\', '/'), '<user-profile>');
  }
  final repository = Directory.current.path;
  text = text.replaceAll(repository, '<repo>');
  text = text.replaceAll(
    RegExp(r'[A-Za-z]:[\\/]+Users[\\/]+[^\\/\s]+', caseSensitive: false),
    '<user-profile>',
  );
  text = text.replaceAll(
    RegExp(
      r'[A-Za-z]:[\\/]+git[\\/]+systempath[\\/]+adb\.exe',
      caseSensitive: false,
    ),
    '<external-adb>',
  );
  return text;
}

/// Result of one external command, including the "could not start" case so a
/// missing tool can be reported as BLOCKED instead of crashing the gate.
class _CommandResult {
  const _CommandResult({
    required this.exitCode,
    required this.stdoutText,
    required this.stderrText,
    required this.started,
  });

  final int exitCode;
  final String stdoutText;
  final String stderrText;
  final bool started;

  bool get ok => started && exitCode == 0;

  String describeFailure() {
    if (!started) {
      return 'The command could not be started.';
    }
    final details = _sanitize('$stdoutText$stderrText').trim();
    return 'Exit code $exitCode${details.isEmpty ? '' : ':\n$details'}';
  }
}

Future<_CommandResult> _run(
  String executable,
  List<String> arguments, {
  bool shell = false,
}) async {
  try {
    final result = await Process.run(
      executable,
      arguments,
      runInShell: shell || Platform.isWindows,
      // Flutter and Dart emit UTF-8. Without explicit encodings Windows would
      // decode with the legacy code page and corrupt bullets and check marks
      // in the tracked baseline record.
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    return _CommandResult(
      exitCode: result.exitCode,
      stdoutText: '${result.stdout}',
      stderrText: '${result.stderr}',
      started: true,
    );
  } on ProcessException catch (error) {
    return _CommandResult(
      exitCode: -1,
      stdoutText: '',
      stderrText: error.message,
      started: false,
    );
  }
}
