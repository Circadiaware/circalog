// Chronological conventional-commit SemVer for Circalog.
//
// The project does not bump once per release note or once per conventional
// type. It reads every qualifying commit that is newly included, oldest first,
// and applies one increment per commit:
//
//   * fix and perf  -> one patch each;
//   * feat          -> one minor and reset patch to zero;
//   * a later fix   -> one patch on that new minor;
//   * docs, test, chore, build, ci, style, refactor, revert and mechanical
//     merge commits do not count;
//   * a breaking marker stops and asks for explicit user authorization.
//
// The part after "+" is a build number. It is incremented once per version
// commit and is never derived from SemVer. The tool reads the version at the
// base commit (the last release, the merge base or an explicit --base), so a
// second --apply is idempotent instead of double-counting the same commits.
//
// Modes:
//   --self-test     run the temporary Git fixtures and arithmetic assertions;
//   --check         compare the working pubspec version with the computed one;
//   --apply         write the computed version and increment the build number;
//   --before-merge  select the merge base with main (or master) as the base.
//
// Protocol for a second release on the same branch: never use
// `--apply --before-merge` after that branch already contains a
// `chore(release):` commit, because the merge base would predate the previous
// release and reuse its build number. The tool refuses that combination; use
// `--apply --base <latest-release>` to start from the previous release commit,
// and `--check --before-merge` to verify the accumulated result.
//
// Exit codes: 0 success, 1 failure or inconsistency, 2 breaking marker needs
// authorization, 64 usage error.

import 'dart:convert';
import 'dart:io';

const String _pubspecName = 'pubspec.yaml';

Future<void> main(List<String> arguments) async {
  exitCode = await _dispatch(arguments);
}

Future<int> _dispatch(List<String> arguments) async {
  final options = _Options.parse(arguments);
  if (options.help) {
    _printUsage();
    return 0;
  }
  if (options.selfTest) {
    return _runSelfTest();
  }
  if (!options.check && !options.apply) {
    stderr.writeln('FAIL: choose --check or --apply (or --self-test).');
    _printUsage();
    return 64;
  }

  try {
    final root = await _repositoryRoot();
    final base = await _resolveBase(options, root);
    final baseVersion = await _versionAtBase(root, base);
    final entries = await readCommitEntries(
      base: base,
      head: 'HEAD',
      workingDirectory: root,
    );
    final guard = beforeMergeApplyError(
      apply: options.apply,
      beforeMerge: options.beforeMerge && options.base == null,
      entries: entries,
    );
    if (guard != null) {
      throw ToolError(guard);
    }
    final plan = computePlan(baseVersion, entries);
    if (options.check) {
      return await _checkPlan(root, base, plan);
    }
    return await _applyPlan(root, base, plan);
  } on BreakingChangeRequiresAuthorization catch (error) {
    stderr.writeln(
      'BREAKING: "${error.subject}" requires explicit user authorization. '
      'No version was changed.',
    );
    return 2;
  } on ToolError catch (error) {
    stderr.writeln('FAIL: ${error.message}');
    return 1;
  } on FormatException catch (error) {
    stderr.writeln('FAIL: ${error.message}');
    return 1;
  }
}

/// One semantic version plus the independent build number after "+".
class SemVersion {
  const SemVersion({
    required this.major,
    required this.minor,
    required this.patch,
    required this.build,
  });

  final int major;
  final int minor;
  final int patch;
  final int build;

  static SemVersion parse(String text) {
    final match = RegExp(
      r'^\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$',
    ).firstMatch(text);
    if (match == null) {
      throw const FormatException(
        'version must be <major>.<minor>.<patch>+<build>, '
        'for example 0.1.0+1',
      );
    }
    return SemVersion(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: int.parse(match.group(3)!),
      build: int.parse(match.group(4)!),
    );
  }

  /// Reads the unquoted or quoted value of the top-level version line.
  static SemVersion fromPubspec(String pubspec) {
    final match = RegExp(
      r'''^version:\s*["']?([^"'\s]+)["']?\s*$''',
      multiLine: true,
    ).firstMatch(pubspec);
    if (match == null) {
      throw const FormatException('pubspec.yaml has no version line');
    }
    return SemVersion.parse(match.group(1)!);
  }

  SemVersion bumpFeature() {
    return SemVersion(
      major: major,
      minor: minor + 1,
      patch: 0,
      build: build,
    );
  }

  SemVersion bumpPatch() {
    return SemVersion(
      major: major,
      minor: minor,
      patch: patch + 1,
      build: build,
    );
  }

  SemVersion withBuild(int nextBuild) {
    return SemVersion(
      major: major,
      minor: minor,
      patch: patch,
      build: nextBuild,
    );
  }

  String get semver => '$major.$minor.$patch';

  @override
  String toString() => '$semver+$build';
}

/// Classification of one commit subject and body.
enum ChangeKind {
  none,
  patch,
  feature,
  breaking,
}

/// A commit as read from git.
class CommitEntry {
  const CommitEntry({required this.subject, this.body = ''});

  final String subject;
  final String body;

  ChangeKind get kind => classifyCommit(subject, body);
}

/// One applied increment, kept for the report and for tests.
class VersionIncrement {
  const VersionIncrement({
    required this.subject,
    required this.from,
    required this.to,
  });

  final String subject;
  final SemVersion from;
  final SemVersion to;
}

/// The result of applying every entry in chronological order.
class VersionPlan {
  const VersionPlan({
    required this.base,
    required this.version,
    required this.increments,
  });

  final SemVersion base;
  final SemVersion version;
  final List<VersionIncrement> increments;

  bool get changed => version.semver != base.semver;
}

/// Raised instead of inventing a major bump.
class BreakingChangeRequiresAuthorization implements Exception {
  const BreakingChangeRequiresAuthorization(this.subject);

  final String subject;
}

/// Raised for operational failures that should be reported, not crash.
class ToolError implements Exception {
  const ToolError(this.message);

  final String message;
}

/// Classifies one commit. A conventional "!" or a BREAKING CHANGE footer wins
/// over the type; only feat, fix and perf qualify for an increment.
ChangeKind classifyCommit(String subject, [String body = '']) {
  final trimmedSubject = subject.trim();
  final upperBody = body.toUpperCase();
  final bodyBreaking = upperBody.contains('BREAKING CHANGE:') ||
      upperBody.contains('BREAKING-CHANGE:');
  final conventional = RegExp(
    r'^([A-Za-z]+)(?:\(([^)]*)\))?(!)?:\s',
  ).firstMatch(trimmedSubject);
  if (conventional == null) {
    return bodyBreaking ? ChangeKind.breaking : ChangeKind.none;
  }
  if (conventional.group(3) == '!' || bodyBreaking) {
    return ChangeKind.breaking;
  }
  // The plan excludes tooling work from version arithmetic. The scope is what
  // distinguishes a tooling change from an app feature even when the type is
  // feat or fix, so exclude it before the type switch.
  if (conventional.group(2)?.toLowerCase() == 'tooling') {
    return ChangeKind.none;
  }
  switch (conventional.group(1)!.toLowerCase()) {
    case 'feat':
      return ChangeKind.feature;
    case 'fix':
    case 'perf':
      return ChangeKind.patch;
    default:
      return ChangeKind.none;
  }
}

/// Applies one increment per qualifying entry, in the order given. The build
/// number is carried unchanged: it belongs to the version commit, not SemVer.
VersionPlan computePlan(SemVersion base, List<CommitEntry> entries) {
  var current = base;
  final increments = <VersionIncrement>[];
  for (final entry in entries) {
    final kind = entry.kind;
    if (kind == ChangeKind.breaking) {
      throw BreakingChangeRequiresAuthorization(entry.subject);
    }
    if (kind == ChangeKind.none) {
      continue;
    }
    final next = kind == ChangeKind.feature
        ? current.bumpFeature()
        : current.bumpPatch();
    increments.add(
      VersionIncrement(subject: entry.subject, from: current, to: next),
    );
    current = next;
  }
  return VersionPlan(base: base, version: current, increments: increments);
}

/// Returns the refusal message when a second release attempt asks
/// `--apply --before-merge` on a branch whose range already includes a release
/// commit. The merge-base version would restart the per-commit accumulation
/// and reuse the already-consumed build number. Explicit `--base` and
/// `--check --before-merge` stay allowed.
String? beforeMergeApplyError({
  required bool apply,
  required bool beforeMerge,
  required Iterable<CommitEntry> entries,
}) {
  if (!apply || !beforeMerge) {
    return null;
  }
  final hasRelease = entries.any(
    (entry) => entry.subject.trim().startsWith('chore(release):'),
  );
  if (!hasRelease) {
    return null;
  }
  return '--apply --before-merge cannot create a second release on a branch that '
      'already contains a chore(release) commit. Use --apply --base '
      '<latest-release> and --check --before-merge.';
}

/// Parses the records emitted by `git log --reverse
/// --format=%s%x1f%b%x1e`.
List<CommitEntry> parseCommitLog(String output) {
  final entries = <CommitEntry>[];
  for (final record in output.split('\x1e')) {
    final trimmed = record.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    final separator = trimmed.indexOf('\x1f');
    if (separator < 0) {
      entries.add(CommitEntry(subject: trimmed));
      continue;
    }
    entries.add(
      CommitEntry(
        subject: trimmed.substring(0, separator).trim(),
        body: trimmed.substring(separator + 1).trim(),
      ),
    );
  }
  return entries;
}

/// Reads commits from the oldest to newest in the given range.
Future<List<CommitEntry>> readCommitEntries({
  required String base,
  String head = 'HEAD',
  String? workingDirectory,
}) async {
  final output = await _gitOutput(
    <String>['log', '--reverse', '--format=%s%x1f%b%x1e', '$base..$head'],
    workingDirectory: workingDirectory,
  );
  return parseCommitLog(output);
}

String _short(String revision) {
  return revision.length <= 7 ? revision : revision.substring(0, 7);
}

/// The base is explicit, the merge base with main/master, or the last release
/// commit (falling back to the root commit).
Future<String> _resolveBase(_Options options, String root) async {
  if (options.base != null) {
    final result = await _git(
      <String>['rev-parse', '--verify', '${options.base!}^{commit}'],
      workingDirectory: root,
    );
    if (result.exitCode != 0) {
      throw ToolError('cannot resolve --base ${options.base}');
    }
    return '${result.stdout}'.trim();
  }
  if (options.beforeMerge) {
    for (final branch in <String>['main', 'master']) {
      final result = await _git(
        <String>['merge-base', 'HEAD', branch],
        workingDirectory: root,
      );
      if (result.exitCode == 0) {
        return '${result.stdout}'.trim();
      }
    }
    throw const ToolError(
      'cannot compute the merge base: neither main nor master is available',
    );
  }
  final log = await _gitOutput(
    <String>['log', '--format=%H%x1f%s'],
    workingDirectory: root,
  );
  for (final line in log.split('\n')) {
    if (line.trim().isEmpty) {
      continue;
    }
    final parts = line.split('\x1f');
    if (parts.length == 2 && parts[1].trim().startsWith('chore(release):')) {
      return parts[0].trim();
    }
  }
  final roots = await _gitOutput(
    <String>['rev-list', '--max-parents=0', 'HEAD'],
    workingDirectory: root,
  );
  final rootLines = roots
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (rootLines.length != 1) {
    throw const ToolError(
      'cannot choose an initial base: the history has multiple root commits',
    );
  }
  return rootLines.first;
}

/// Reads the version at the base commit. The working pubspec is the fallback
/// for the first release, when the root commit predates the Flutter scaffold.
Future<SemVersion> _versionAtBase(String root, String base) async {
  final result = await _git(
    <String>['show', '$base:$_pubspecName'],
    workingDirectory: root,
  );
  if (result.exitCode == 0) {
    return SemVersion.fromPubspec('${result.stdout}');
  }
  final working = File('$root/$_pubspecName');
  if (working.existsSync()) {
    return SemVersion.fromPubspec(working.readAsStringSync());
  }
  throw const ToolError(
    'no pubspec.yaml at the base or in the working tree; scaffold first',
  );
}

Future<int> _checkPlan(String root, String base, VersionPlan plan) async {
  final working = File('$root/$_pubspecName');
  if (!working.existsSync()) {
    throw const ToolError('pubspec.yaml is missing; cannot check the version');
  }
  final current = SemVersion.fromPubspec(working.readAsStringSync());
  _printPlan(base, plan);
  if (current.semver != plan.version.semver) {
    stderr.writeln(
      'FAIL: pubspec version ${current.semver} does not match the computed '
      '${plan.version.semver} from ${plan.increments.length} qualifying '
      'commit(s) since ${_short(base)}.',
    );
    return 1;
  }
  stdout.writeln(
    'PASS: ${current.semver} matches the chronological arithmetic; build '
    '${current.build} is independent.',
  );
  return 0;
}

Future<int> _applyPlan(String root, String base, VersionPlan plan) async {
  if (!plan.changed) {
    stderr.writeln(
      'FAIL: no qualifying commits since ${_short(base)}; refusing to create '
      'a version commit for a documentation, test or tooling group.',
    );
    return 1;
  }
  final working = File('$root/$_pubspecName');
  if (!working.existsSync()) {
    throw const ToolError('pubspec.yaml is missing; cannot apply the version');
  }
  final next = plan.version.withBuild(plan.base.build + 1);
  final content = working.readAsStringSync();
  final versionLine = RegExp(
    r'''^version:\s*["']?[^"'\s]+["']?\s*$''',
    multiLine: true,
  );
  if (!versionLine.hasMatch(content)) {
    throw const ToolError('pubspec.yaml has no version line to update');
  }
  final updated = content.replaceFirst(versionLine, 'version: $next');
  working.writeAsStringSync(updated, flush: true);
  _printPlan(base, plan);
  stdout.writeln(
    'APPLIED: ${plan.base.semver}+${plan.base.build} -> $next '
    '(build ${plan.base.build} -> ${next.build}); one chore(release) commit '
    'may carry the accumulated result, but the increments above were not '
    'collapsed.',
  );
  return 0;
}

void _printPlan(String base, VersionPlan plan) {
  stdout.writeln(
    'Base ${_short(base)}: ${plan.base.semver}+${plan.base.build}; '
    '${plan.increments.length} qualifying commit(s).',
  );
  for (final increment in plan.increments) {
    stdout.writeln(
      '  ${increment.from.semver} -> ${increment.to.semver}  '
      '${increment.subject}',
    );
  }
  stdout.writeln('Computed version: ${plan.version.semver}.');
}

Future<String> _repositoryRoot() async {
  final result = await _git(<String>['rev-parse', '--show-toplevel']);
  if (result.exitCode != 0) {
    throw const ToolError('not inside a Git repository');
  }
  return '${result.stdout}'.trim();
}

Future<ProcessResult> _git(
  List<String> arguments, {
  String? workingDirectory,
}) {
  return Process.run(
    'git',
    arguments,
    workingDirectory: workingDirectory,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

Future<String> _gitOutput(
  List<String> arguments, {
  String? workingDirectory,
}) async {
  final result = await _git(arguments, workingDirectory: workingDirectory);
  if (result.exitCode != 0) {
    throw ToolError(
      'git ${arguments.join(' ')} failed: ${'${result.stderr}'.trim()}',
    );
  }
  return '${result.stdout}';
}

class _Options {
  const _Options({
    required this.selfTest,
    required this.check,
    required this.apply,
    required this.beforeMerge,
    required this.base,
    required this.help,
  });

  final bool selfTest;
  final bool check;
  final bool apply;
  final bool beforeMerge;
  final String? base;
  final bool help;

  static _Options parse(List<String> arguments) {
    var selfTest = false;
    var check = false;
    var apply = false;
    var beforeMerge = false;
    var help = false;
    String? base;
    for (var index = 0; index < arguments.length; index++) {
      switch (arguments[index]) {
        case '--self-test':
          selfTest = true;
        case '--check':
          check = true;
        case '--apply':
          apply = true;
        case '--before-merge':
          beforeMerge = true;
        case '--help':
        case '-h':
          help = true;
        case '--base':
          if (index + 1 >= arguments.length) {
            _usageError('--base needs a revision');
          }
          base = arguments[++index];
        default:
          _usageError('unknown argument: ${arguments[index]}');
      }
    }
    if (check && apply) {
      _usageError('--check and --apply are mutually exclusive');
    }
    return _Options(
      selfTest: selfTest,
      check: check,
      apply: apply,
      beforeMerge: beforeMerge,
      base: base,
      help: help,
    );
  }

  static Never _usageError(String message) {
    stderr.writeln('FAIL: $message');
    _printUsage();
    exit(64);
  }
}

void _printUsage() {
  stdout.writeln('Usage: dart tool/semver.dart <mode> [options]');
  stdout.writeln('  --self-test     Run the temporary Git fixtures.');
  stdout.writeln('  --check         Compare pubspec with the computed version.');
  stdout.writeln('  --apply         Write the computed version and build +1.');
  stdout.writeln('  --before-merge  Use the merge base with main/master as base.');
  stdout.writeln('  --base <rev>    Use an explicit base revision.');
  stdout.writeln('  --help          Show this help.');
}

// ---------------------------------------------------------------------------
// Self-test
// ---------------------------------------------------------------------------

const String _fixtureName = 'circalog_semver_selftest_';

Future<int> _runSelfTest() async {
  final fixture = Directory.systemTemp.createTempSync(_fixtureName);
  stdout.writeln('Self-test fixture: ${fixture.path}');
  try {
    await _initialiseFixture(fixture);
    await _buildFixtureHistory(fixture);
    _assertArithmetic(fixture);
    await _assertCommandModes(fixture);
    stdout.writeln(
      'PASS: chronological per-commit arithmetic, build independence, '
      'non-qualifying groups and the breaking stop all behave as required.',
    );
    return 0;
  } on _SelfTestFailure catch (error) {
    stderr.writeln('FAIL: ${error.message}');
    return 1;
  } on BreakingChangeRequiresAuthorization catch (error) {
    stderr.writeln('FAIL: unexpected breaking stop for "${error.subject}"');
    return 1;
  } on ToolError catch (error) {
    stderr.writeln('FAIL: ${error.message}');
    return 1;
  }
}

Future<void> _initialiseFixture(Directory fixture) async {
  var result = await _git(
    <String>['init', '-b', 'main'],
    workingDirectory: fixture.path,
  );
  if (result.exitCode != 0) {
    result = await _git(<String>['init'], workingDirectory: fixture.path);
    if (result.exitCode != 0) {
      throw ToolError('git init failed: ${'${result.stderr}'.trim()}');
    }
    await _mustGit(
      <String>['symbolic-ref', 'HEAD', 'refs/heads/main'],
      fixture.path,
    );
  }
  await _mustGit(
    <String>['config', 'user.name', 'SemVer Fixture'],
    fixture.path,
  );
  await _mustGit(
    <String>['config', 'user.email', 'semver@example.invalid'],
    fixture.path,
  );
}

Future<void> _buildFixtureHistory(Directory fixture) async {
  _write(fixture, 'pubspec.yaml', 'name: fixture\nversion: 0.1.0+1\n');
  _write(fixture, 'notes.txt', 'initial\n');
  await _commit(fixture, 'chore: initialize fixture');
  await _mustGit(<String>['tag', 'base0'], fixture.path);

  await _commit(fixture, 'fix(one): first repair');
  await _commit(fixture, 'fix(two): second repair');
  await _commit(fixture, 'fix(three): third repair');
  await _mustGit(<String>['tag', 'three'], fixture.path);

  await _commit(fixture, 'feat(four): add a feature');
  await _commit(fixture, 'fix(five): follow the feature');
  await _mustGit(<String>['tag', 'five'], fixture.path);

  await _commit(fixture, 'docs(six): explain the fixture');
  await _commit(fixture, 'test(seven): cover the fixture');
  await _commit(fixture, 'chore(tooling): add a script');

  await _mustGit(<String>['checkout', '-b', 'side'], fixture.path);
  // The side commit touches its own file so the later merge is mechanical and
  // cannot conflict with the note appended on main.
  _write(fixture, 'side.txt', 'side note\n');
  await _mustGit(<String>['add', 'side.txt'], fixture.path);
  await _mustGit(
    <String>['commit', '-m', 'docs(side): side note'],
    fixture.path,
  );
  await _mustGit(<String>['checkout', 'main'], fixture.path);
  await _commit(fixture, 'docs(main): main note');
  await _mustGit(
    <String>['merge', '--no-ff', 'side', '-m', "Merge branch 'side'"],
    fixture.path,
  );
}

void _assertArithmetic(Directory fixture) {
  final three = computePlan(
    SemVersion.parse('0.1.0+1'),
    _readSync(fixture, 'base0', 'three'),
  );
  _expect(
    three.version.toString() == '0.1.3+1',
    'three fixes must produce 0.1.3+1, got ${three.version}',
  );
  _expect(
    three.increments.length == 3,
    'three fixes must record three increments',
  );

  final featureAndFix = computePlan(
    three.version,
    _readSync(fixture, 'three', 'five'),
  );
  _expect(
    featureAndFix.version.toString() == '0.2.1+1',
    'feat then fix must produce 0.2.1+1, got ${featureAndFix.version}',
  );
  _expect(
    featureAndFix.increments.length == 2,
    'feat then fix must record two increments',
  );

  final ignored = computePlan(
    featureAndFix.version,
    _readSync(fixture, 'five', 'HEAD'),
  );
  _expect(
    ignored.version.toString() == '0.2.1+1',
    'docs, test, tooling and merge commits must not bump, got '
    '${ignored.version}',
  );
  _expect(ignored.increments.isEmpty, 'non-qualifying groups add no increment');

  final whole = computePlan(
    SemVersion.parse('0.1.0+1'),
    _readSync(fixture, 'base0', 'HEAD'),
  );
  _expect(
    whole.version.toString() == '0.2.1+1',
    'the accumulated history must be 0.2.1+1, got ${whole.version}',
  );

  final buildBumped = three.version.withBuild(three.version.build + 1);
  _expect(
    buildBumped.toString() == '0.1.3+2',
    'the build number must increment independently, got $buildBumped',
  );
  final toolingOnly = computePlan(
    SemVersion.parse('0.1.0+1'),
    const <CommitEntry>[
      CommitEntry(subject: 'feat(tooling): add a script'),
      CommitEntry(subject: 'fix(tooling): repair the script'),
    ],
  );
  _expect(
    toolingOnly.version.toString() == '0.1.0+1',
    'tooling-scoped commits must not count, got ${toolingOnly.version}',
  );
  _expect(
    classifyCommit('perf(speed): faster') == ChangeKind.patch,
    'perf must count as one patch',
  );
  _expect(
    classifyCommit('feat(api): change', 'BREAKING CHANGE: API') ==
        ChangeKind.breaking,
    'a BREAKING CHANGE footer must stop',
  );
  try {
    computePlan(
      SemVersion.parse('0.1.0+1'),
      const <CommitEntry>[CommitEntry(subject: 'feat!: break')],
    );
    throw const _SelfTestFailure(
      'a breaking marker must raise BreakingChangeRequiresAuthorization',
    );
  } on BreakingChangeRequiresAuthorization catch (error) {
    _expect(
      error.subject == 'feat!: break',
      'the breaking stop must name the commit',
    );
  }
}

List<CommitEntry> _readSync(Directory fixture, String base, String head) {
  // The fixture is local and small; running the asynchronous reader through a
  // synchronous wrapper keeps the assertion block readable without timers.
  final result = Process.runSync(
    'git',
    <String>['log', '--reverse', '--format=%s%x1f%b%x1e', '$base..$head'],
    workingDirectory: fixture.path,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw ToolError('fixture git log failed: ${'${result.stderr}'.trim()}');
  }
  return parseCommitLog('${result.stdout}');
}

Future<void> _assertCommandModes(Directory fixture) async {
  final script = Platform.script.toFilePath();
  final pubspec = File('${fixture.path}/pubspec.yaml');

  pubspec.writeAsStringSync('name: fixture\nversion: 0.1.0+1\n');
  var result = await _runTool(script, <String>[
    '--check',
    '--base',
    'base0',
  ], fixture.path);
  _expect(
    result.exitCode == 1,
    'check must exit 1 on an inconsistent version, got ${result.exitCode}',
  );
  _expect(
    '${result.stderr}'.contains('does not match'),
    'check must explain the mismatch',
  );

  pubspec.writeAsStringSync('name: fixture\nversion: 0.2.1+1\n');
  result = await _runTool(script, <String>[
    '--check',
    '--base',
    'base0',
  ], fixture.path);
  _expect(
    result.exitCode == 0,
    'check must pass when the version matches, got ${result.exitCode}: '
    '${result.stderr}',
  );

  pubspec.writeAsStringSync('name: fixture\nversion: 0.1.0+1\n');
  result = await _runTool(script, <String>[
    '--apply',
    '--base',
    'base0',
  ], fixture.path);
  _expect(
    result.exitCode == 0,
    'apply must succeed, got ${result.exitCode}: ${result.stderr}',
  );
  _expect(
    pubspec.readAsStringSync().contains('version: 0.2.1+2'),
    'apply must write 0.2.1+2, got:\n${pubspec.readAsStringSync()}',
  );

  result = await _runTool(script, <String>[
    '--apply',
    '--base',
    'base0',
  ], fixture.path);
  _expect(
    result.exitCode == 0,
    'a repeated apply must stay idempotent, got ${result.exitCode}',
  );
  _expect(
    pubspec.readAsStringSync().contains('version: 0.2.1+2'),
    'a repeated apply must not double-count the same commits',
  );

  await _commit(fixture, 'feat!: break the fixture');
  pubspec.writeAsStringSync('name: fixture\nversion: 0.2.1+2\n');
  result = await _runTool(script, <String>[
    '--check',
    '--base',
    'base0',
  ], fixture.path);
  _expect(
    result.exitCode == 2,
    'a breaking marker must exit 2, got ${result.exitCode}',
  );
  _expect(
    '${result.stderr}'.contains('authorization'),
    'the breaking stop must ask for authorization',
  );
}

Future<ProcessResult> _runTool(
  String script,
  List<String> arguments,
  String workingDirectory,
) {
  return Process.run(
    Platform.resolvedExecutable,
    <String>[script, ...arguments],
    workingDirectory: workingDirectory,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

Future<void> _commit(Directory fixture, String subject) async {
  final notes = File('${fixture.path}/notes.txt');
  final previous = notes.existsSync() ? notes.readAsStringSync() : '';
  notes.writeAsStringSync('$previous$subject\n');
  await _mustGit(<String>['add', '-A'], fixture.path);
  await _mustGit(<String>['commit', '-m', subject], fixture.path);
}

Future<void> _mustGit(List<String> arguments, String workingDirectory) async {
  final result = await _git(arguments, workingDirectory: workingDirectory);
  if (result.exitCode != 0) {
    throw ToolError(
      'git ${arguments.join(' ')} failed: ${'${result.stderr}'.trim()}',
    );
  }
}

void _write(Directory fixture, String name, String content) {
  File('${fixture.path}/$name').writeAsStringSync(content, flush: true);
}

void _expect(bool condition, String message) {
  if (!condition) {
    throw _SelfTestFailure(message);
  }
}

class _SelfTestFailure implements Exception {
  const _SelfTestFailure(this.message);

  final String message;
}
