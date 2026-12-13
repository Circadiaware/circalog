import 'package:test/test.dart';

import '../../tool/semver.dart' as semver;

/// These tests exercise the arithmetic and build-number rules with named
/// fixture commits. They assert outcomes derived from those commits, never the
/// current project release number or the contents of the project pubspec.
void main() {
  semver.SemVersion base() => semver.SemVersion.parse('0.1.0+1');

  semver.CommitEntry entry(String subject, [String body = '']) {
    return semver.CommitEntry(subject: subject, body: body);
  }

  group('SemVersion', () {
    test('round-trips major.minor.patch+build', () {
      final version = semver.SemVersion.parse('0.1.0+1');
      expect(version.semver, '0.1.0');
      expect(version.build, 1);
      expect(version.toString(), '0.1.0+1');
    });

    test('increments the build number without changing SemVer', () {
      final version = semver.SemVersion.parse('0.2.1+4');
      expect(version.withBuild(version.build + 1).toString(), '0.2.1+5');
    });

    test('rejects a version without an independent build number', () {
      expect(
        () => semver.SemVersion.parse('0.1.0'),
        throwsFormatException,
      );
    });
  });

  group('chronological arithmetic', () {
    test('three fixes produce three patch increments', () {
      final plan = semver.computePlan(base(), <semver.CommitEntry>[
        entry('fix(one): first'),
        entry('fix(two): second'),
        entry('fix(three): third'),
      ]);
      expect(plan.version.toString(), '0.1.3+1');
      expect(plan.increments, hasLength(3));
    });

    test('feat resets patch and a later fix increments it', () {
      final plan = semver.computePlan(base(), <semver.CommitEntry>[
        entry('fix(one): first'),
        entry('fix(two): second'),
        entry('fix(three): third'),
        entry('feat(four): feature'),
        entry('fix(five): followup'),
      ]);
      expect(plan.version.toString(), '0.2.1+1');
      expect(plan.increments, hasLength(5));
    });

    test('docs, tests, tooling and mechanical merges do not count', () {
      final plan = semver.computePlan(base(), <semver.CommitEntry>[
        entry('docs: notes'),
        entry('test: coverage'),
        entry('chore(tooling): script'),
        entry('build: metadata'),
        entry('ci: pipeline'),
        entry("Merge branch 'side'"),
      ]);
      expect(plan.version.toString(), '0.1.0+1');
      expect(plan.increments, isEmpty);
      expect(plan.changed, isFalse);
    });

    test('a tooling-scoped feat or fix does not count', () {
      final plan = semver.computePlan(base(), <semver.CommitEntry>[
        entry('feat(tooling): add a script'),
        entry('fix(tooling): repair the script'),
      ]);
      expect(plan.version.toString(), '0.1.0+1');
      expect(plan.increments, isEmpty);
    });

    test('perf counts as one patch', () {
      final plan = semver.computePlan(
        base(),
        <semver.CommitEntry>[entry('perf(speed): faster')],
      );
      expect(plan.version.toString(), '0.1.1+1');
    });

    test('a breaking marker stops for explicit authorization', () {
      expect(
        () => semver.computePlan(
          base(),
          <semver.CommitEntry>[entry('feat!: break')],
        ),
        throwsA(isA<semver.BreakingChangeRequiresAuthorization>()),
      );
    });

    test('a BREAKING CHANGE footer stops without a bang', () {
      expect(
        () => semver.computePlan(
          base(),
          <semver.CommitEntry>[
            entry('feat(api): change', 'BREAKING CHANGE: the API moved'),
          ],
        ),
        throwsA(isA<semver.BreakingChangeRequiresAuthorization>()),
      );
    });
  });
}
