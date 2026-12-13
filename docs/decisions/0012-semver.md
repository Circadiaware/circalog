# Decision 0012: chronological per-commit SemVer

**Status:** accepted for M0; tool recorded before any release commit.

## Decision

Use `tool/semver.dart` as the only version calculator. It reads every newly included qualifying commit in chronological order and applies one increment per commit to the version at the base commit. `--check` compares the working pubspec with the result, `--apply` writes the result and increments the build number once, `--before-merge` selects the merge base with main or master, and `--self-test` runs temporary Git fixtures. The build number after `+` is incremented only by a version commit and is never derived from SemVer.

## Candidates

- Release-note classification: one bump chosen by hand from the whole group. Rejected because three fixes would collapse into one patch and the result would depend on the author's summary.
- One bump per conventional type present in the group: rejected because three fixes are still one patch and the order between feat and fix is lost.
- Chronological per-commit arithmetic (chosen): each commit is read oldest first and contributes exactly one increment; the milestone carries the accumulated result in one release commit without collapsing the increments.

## Criteria

- reproducible from Git history alone, without a release note or a human summary;
- one increment per qualifying commit, in chronological order;
- feat resets the patch to zero and a later fix increments it;
- docs, test, tooling, build, ci and mechanical merge commits do not count;
- a docs-only group creates no version commit;
- the build number is independent and incremented only on a version commit;
- a breaking marker stops for explicit user authorization;
- no test asserts the project's current release number.

## Evidence

`dart tool/semver.dart --self-test` passed during M0. The temporary Git fixtures covered: three fixes in sequence producing three patches (0.1.3 from the fixture's 0.1.0); feat followed by fix producing one minor and one patch (0.2.1); a docs, test, tooling and mechanical merge group leaving the version unchanged; a repeated apply staying idempotent; check mode exiting 1 on an inconsistent working version and 0 on a match; apply writing build +1 (0.2.1+2) and leaving it unchanged on a second run; the build number staying independent; and a breaking marker exiting 2 with an authorization message. `test/tool/semver_test.dart` repeats the arithmetic and classification cases under package:test when the Flutter package exists. No external package, no network call and no project release number is asserted.

## Fallback

If the base commit cannot be resolved or its pubspec cannot be read, stop and report; do not guess a base or bump by hand. If a commit is not a conventional commit and is not a mechanical merge, it is ignored by design; the author must rewrite the subject before merging if it was meant to qualify.

## Stop condition

Stop without writing a version when a breaking marker appears, when the working version does not match the computed version in check mode, when no qualifying commit exists, or when the history has multiple roots. A major bump requires explicit user authorization; the tool never invents one.
