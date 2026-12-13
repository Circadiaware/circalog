# Decision 0004: M2 profiles, customization and Undo evidence

**Status:** Windows journeys verified; Android blocked by unaccepted SDK licenses; milestone merge pending independent review.

## Candidate and environment

- Host: Windows 11 Pro 23H2, version 10.0.22631.
- Flutter 3.50.3, Dart 3.14.3, Visual Studio Build Tools 2026 18.7.1, Windows SDK 10.0.26100.
- Local store: `sqlite3` 3.9.3 with its bundled native library, as gated in decision 0001. No package was added for M2.
- Paths and UI packages: `path_provider` 2.1.6, `path` 1.9.1 and the existing `material_ui` package.
- Database path class: production still uses `<application-support>/circalog.sqlite`. Every test uses a dedicated temporary database. The Windows integration journeys use `<system-temp>/circalog-integration-m2-profiles/circalog.sqlite` and `<system-temp>/circalog-integration-m2-entries/circalog.sqlite`, delete only those paths, and never open or delete application-support diary data.
- Schema: version 1 from M1 migrates additively to version 4. Versions 2, 3 and 4 add columns, definition tables and tombstone columns; no existing row is rebuilt or removed.

## Included commits

| Commit | Subject |
|---|---|
| `6e252a4` | feat(profiles): add local people and per-device selection |
| `329da5e` | feat(types): add pins, deterministic order and milestones |
| `a611064` | feat(entries): add tags, notes, links and ordered questions |
| `95c7048` | feat(entries): add configurable Undo and recoverable Delete |

The validation commit carries this record and `integration_test/m2_journey_test.dart`. The accumulated chronological version is 0.12.0; the release commit carries 0.12.0+3 because the build number is incremented once by that version commit and is not derived from SemVer.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found. |
| `flutter test` | 70 tests passed. |
| `flutter test test/data/migration_test.dart` | 1 test passed: a version 1 database with a person, type, closed event, revision and selected-person setting migrated to version 4 with every value preserved. |
| `flutter test integration_test/m2_journey_test.dart -d windows` | 2 tests passed. Built `build/windows/x64/runner/Debug/circalog.exe`. |
| `flutter test integration_test/start_sleep_test.dart -d windows` | Passed; first process started Sleep with a dedicated test database. |
| `flutter test integration_test/end_sleep_test.dart -d windows` | Passed; second process found the open Sleep, ended it once, corrected only the start, and kept the end fixed. |
| `flutter build windows --release` | Built `build/windows/x64/runner/Release/circalog.exe`. |
| `dart run tool/semver.dart --apply --before-merge` | Four qualifying features from 0.8.0+2; wrote 0.12.0+3. |
| `dart run tool/semver.dart --check` | The release commit is checked after it is written; result recorded in the delivery report. |

Database integrity: both integration journeys finish with `PRAGMA integrity_check` returning `ok` and `PRAGMA foreign_key_check` returning no rows. The migration test performs the same checks after reopening the migrated file. A separate test proves a replayed operation remains `AlreadyApplied` and never duplicates an entry.

## Journeys proved

- Profiles: the Log header switcher takes two actions (open the menu, choose the person). Adding Inez and Leo and starting Leo's Sleep leaves Inez with no entry while Leo keeps the open interval. Switching back shows Leo's open entry. Closing and reopening the app restores Leo's selection and his open entry, and the store records one row per person, never a copy. The People screen states that switching is not a security lock.
- Types: pinned Sleep and Coffee keep their configured order when Coffee use changes; unpinned ties are alphabetical; the usage window is 30 days by default and configurable. The order is identical after a store reopen. A definition edit from interval to instant with a day-milestone flag and stage labels preserves the event and a stored `event_stages` row unchanged.
- Entry details: tags are alphabetical and case-insensitive with one shared definition; note and labelled link rows persist after a reopen; ratings clear; a required text answer and a required rating both produce the Incomplete flag; answers are saved after the entry, so the entry exists before the prompt and a skipped answer leaves it Incomplete. A next-start question names and attaches to the previous entry of the same person and type, not to the new entry. Two people share the question definition but not answers.
- Undo: Undo End inside the 15-minute window reopens the same interval; after the window it writes nothing and reports the elapsed window. Undo Start writes a tombstone revision, removes the active tile and keeps the row, parent revision, details and deletion kind. A changed entry (an end added after the start receipt) shows its difference and writes only after confirmation. The window is persisted and configurable, with bounds from 1 to 1440 minutes.
- Delete: Delete writes a marker rather than removing the row. History hides it by default, Show deleted exposes it, and Restore clears the marker with a new revision while preserving the start, end and details.
- Schema migration: the version 1 database path is exercised through the production migration, not a copied schema. The migrated event keeps its UTC start, offset, zone, end, revision and selected person; the new tables and columns are present; integrity and foreign keys pass.

## Android and other targets

- Android SDK 36 is present, but the required SDK licenses remain unaccepted. No license was accepted, no check was bypassed, and no Android build or run was attempted. The Android portion of the M2 validation is blocked on that prerequisite.
- iOS, macOS and Linux were not built or run. Chrome is absent and web is not a target.
- No sensor, sync, export or pairing path is added by M2.

## Limits and process deviations

- Undo last step is remembered by the running Log controller. After a process restart, the saved entry remains but the prior action is not reconstructed for the grace period. The window itself is persisted.
- Questions apply to every event type in M2. The design's per-type junction is not added; it belongs to a later customization refinement. `onEdit` questions appear in the editor but only due required `afterStart`, `afterEnd` and `nextStart` questions drive the Incomplete flag.
- Stage rows and labels are stored and preserved, but explicit stage editing is M3 work.
- A type kind change never rewrites historical events or stage rows. An open interval whose type becomes instant remains in History; the active-tile derivation follows the edited definition. No entry is deleted or silently closed.
- The day-milestone flag is configurable and stored; a dedicated milestone surface beyond the type list is later work.
- The type editor supports pinning, order, milestones and stage labels; tags are edited inside the entry editor; questions have their own More screen.
- The M1 integration tests use the real system clock, so exact receipt times are matched as patterns rather than fixed wall-clock values.
- The Android blocker is the only unverified target row. Nothing in this record claims an Android result.

## Stop point

This record stops at the validated milestone branch `milestone/m2-profiles`. No merge, push, tag, deploy or Android license acceptance was performed. Independent review and the classic two-parent merge remain with the lead.
