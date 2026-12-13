# Decision 0003: M1 vertical-slice evidence

**Status:** Windows slice verified; Android blocked by unaccepted SDK licenses; milestone merge pending independent review. M2 evidence continues in decision 0004.

## Candidate and environment

- Host: Windows 11 Pro 23H2, version 10.0.22631.
- Flutter 3.50.3, Dart 3.14.3, Visual Studio Build Tools 2026 18.7.1, Windows SDK 10.0.26100.
- Material UI 1.13.0 (the official Material library used by the Flutter 3.50 scaffold).
- Local store: `sqlite3` 3.9.3 with its bundled native library, reporting SQLite 3.54.1 at runtime. `sqlite3_flutter_libs` is end-of-life and is not used; the acquisition check is recorded in decision 0001.
- Paths: `path_provider` 2.1.6 and `path` 1.9.1.
- Database path class: production uses the process-independent application-support directory, `<application-support>/circalog.sqlite`, with WAL and shared-memory companions. The directory is created on first use and the same file is shared by every process of the application. The Windows integration tests use a dedicated `<system-temp>/circalog-integration/circalog.sqlite` shared by the two test processes and delete only that path; they never open or delete application-support diary data. Production path resolution in `lib/platform/path_provider_adapter.dart` is unchanged.
- Test and integration harness: `flutter_test`, `test` 1.32.0 (the release compatible with the Flutter-pinned `test_api` 0.7.14) and the Flutter `integration_test` SDK package.

## Included commits

| Commit | Subject |
|---|---|
| `e442e1c` | feat(app): add Flutter shell with four destinations |
| `828f341` | feat(domain): add typed identity, instants and event validation |
| `805abca` | feat(data): add durable SQLite store with idempotent operations |
| `45e9ca1` | feat(data): seed default Me, Coffee and Sleep definitions |
| `ace2bf7` | feat(log): add one-tap coffee logging with receipt and retry |
| `4f8244c` | feat(log): add sleep start, process reopen and single end |
| `7e7a4fa` | feat(history): correct a start while keeping the end fixed |

The accumulated chronological version is 0.8.0; the release commit carries 0.8.0+2 because the build number is incremented once by that version commit and is not derived from SemVer.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found. |
| `flutter test` | 44 tests passed. |
| `flutter test integration_test/start_sleep_test.dart -d windows` | Passed. Built `build/windows/x64/runner/Debug/circalog.exe`; the first process used `<system-temp>/circalog-integration/circalog.sqlite`, showed `End sleep` and its elapsed label after one tap, and a second connection found one open Sleep row for Me. |
| `flutter test integration_test/end_sleep_test.dart -d windows` | Passed. A separate process used the same dedicated test path, found the open sleep, ended it once, showed `Closed` and `Me · Sleep ended HH:mm`, corrected only the start through History while the end stayed fixed, and then verified one closed Sleep row, no open sleep, the original end instant, and start 23:00. |
| `flutter test integration_test/end_sleep_test.dart -d windows` (second run) | Passed. No open sleep was found, `Start sleep` and the closed state were shown, and no entry was invented. |
| `flutter build windows --release` | Built `build/windows/x64/runner/Release/circalog.exe`. |
| `flutter devices` | Windows desktop and Edge web only; no Android device or emulator was started. |
| `dart run tool/semver.dart --apply --before-merge` | Seven qualifying features from 0.1.0+1; wrote 0.8.0+2. |
| SHA-256 of the real application-support database before and after two runs of the start and end integration processes | Identical before and after; the tests used only `<system-temp>/circalog-integration/circalog.sqlite`. |

Database integrity in the end process: `PRAGMA integrity_check` returned `ok` and `PRAGMA foreign_key_check` returned no rows after the end and the History correction.

## Journeys proved

- One tap on Coffee commits one instant event and shows `Me · Coffee saved 16:05` above the tiles with no confirmation dialog. A lost response retries the same operation ID and leaves one event. A failed write keeps the original time and offers Retry.
- Start sleep commits one open interval; closing the application and starting a new process finds the same open event with elapsed time and `End sleep`; one end commits at the captured time; a second run finds no open sleep.
- History lists the closed sleep; the editor changes the start from 23:10 to 23:00, keeps the end at 07:10 with its original offset and zone, recomputes 8 h 10, creates a new revision whose parent is the old revision, and never writes an end field. An invalid order shows a field issue and disables Save; a stale revision is reported and writes nothing.
- The store keeps UTC instants with original offsets and optional named zones, uses real transactions, foreign keys, WAL, `synchronous = FULL`, operation receipts and schema version 1.

## Android and other targets

- Android SDK 36 is present, but the required SDK licenses are not accepted. No license was accepted, no check was bypassed, and no Android build or run was attempted. The Android portion of the validation matrix is blocked on that prerequisite.
- iOS, macOS and Linux were not built or run. Chrome is absent and web is not a target.
- No sensor, light, sync, export, profile-switching or background-recorder path exists in M1.

## Limits and process deviations

- The active tile's elapsed label is refreshed when the screen loads or an operation commits; it is not a continuously ticking display in M1.
- The receipt exposes Undo only when a handler is supplied; configurable Undo and recoverable Delete are M2 work. The Log screen's Edit action opens the same editor as History.
- The two integration processes use the real system clock, so exact receipt times are matched as `HH:mm` patterns rather than as fixed wall-clock values.
- The acquisition check discovered that `sqlite3_flutter_libs` became end-of-life before M1. The approved `sqlite3` binding is used in its maintained 3.x form, where the package bundles SQLite itself. This is the same candidate, not a switch to another candidate.
- The Task 1.6 expected red (end test failing before End sleep) was not observed because the interval toggle was implemented with the controller in Task 1.5; Task 1.6 added the process-level proof, elapsed display and lost-acknowledgement test.
- The Task 1.7 tests and implementation were prepared together during the Windows integration build, so the first Task 1.7 test run was green rather than red. The behavior is verified by the named tests.
- The Task 1.6 commit also carried the then-unused editor strings because they were added while preparing Task 1.7. They became active in Task 1.7.
- Windows can briefly lock a just-closed test database while an external scanner releases it; the test cleanup retries for a short period and never changes shipped store behavior.
- The integration tests never touch application-support diary data: they resolve `<system-temp>/circalog-integration/circalog.sqlite` themselves and delete only that path. Production path resolution remains the application-support adapter.

## Stop point

This record stops at the validated milestone branch. No merge, push, tag, deploy or Android license acceptance was performed. Independent review and the classic two-parent merge remain with the lead.

## M2 follow-up

- M2 profiles, type customization, entry details and Undo/Delete build on this slice.
- Decision 0004 records the M2 candidates, commands, journeys, migration proof and the Android blocker.
- M1 data is not rewritten: schema versions 2, 3 and 4 add columns and tables only, and the M2 migration test opens a version 1 database containing a person, type, event, revision and setting.

