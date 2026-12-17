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

## M10 Task 10.1 verification — accumulated release rule

**Finding reproduced.** `--apply --before-merge` is unsafe for a second release on the same branch when that branch already contains a `chore(release):` commit. Its base is still the merge base with `main`, so the range includes the previously released commits; the computed SemVer happens to be the accumulated result, but the build number is derived from the merge-base release and would reuse the build already consumed by the previous release commit. The protocol is: use `--apply --base <latest-release>` for a later release on the same branch, and use `--check --before-merge` to verify the accumulated result; never run `--apply --before-merge` for a second release. The tool now refuses that combination before computing or writing a version and directs the caller to `--apply --base <latest-release>` and `--check --before-merge`. Explicit `--base` and check mode remain allowed.

**Red/green evidence (2026-12-17, worktree candidate from local main `0a0269a87984528c3503d5bba3d0d43b9b1f4e5a`).** `flutter test --no-pub test/tool/semver_test.dart -r compact` first failed to load because `beforeMergeApplyError` was absent, then passed **12/12** after the guard was added. `dart run tool/semver.dart --check` exited **0** with `Base 6e72a4f: 0.47.5+28; 0 qualifying commit(s). Computed version: 0.47.5. PASS: 0.47.5 matches the chronological arithmetic; build 28 is independent.` No `--apply` was run against the project in this validation phase.

The package tests cover the named arithmetic cases: three fixes yield three patch increments; feat resets patch and a later fix increments it; docs, test, tooling, build, ci and mechanical merge groups are excluded (including tooling-scoped feat/fix); perf counts as one patch; a `chore(release):` commit contributes none while a mixed accumulated history yields one chronological result; the build number is independent of SemVer and advances only with `withBuild`; both `feat!:` and `BREAKING CHANGE:` stop for explicit authorization; and the new before-merge apply guard refuses a branch that already contains a release commit while allowing check mode, explicit `--base`, and a first release with no prior release commit. The temporary Git fixture self-test remains the source of command-mode coverage for `--check`, `--apply --base`, repeated apply and breaking-stop behavior; it was not re-executed in this read-only release-validation step.
