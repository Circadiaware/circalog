# Decision 0005: M3 stages, interruptions and correction evidence

**Status:** Windows journeys verified; Android blocked by unaccepted SDK licenses; milestone merge pending independent review.

## Candidate and environment

- Host: Windows 11 Pro 23H2, version 10.0.22631.
- Flutter 3.50.3, Dart 3.14.3, Visual Studio Build Tools 2026 18.7.1, Windows SDK 10.0.26100.
- Local store: `sqlite3` 3.9.3 with its bundled native library, as gated in decision 0001. No package was added for M3.
- Paths and UI packages: `path_provider` 2.1.6, `path` 1.9.1 and the existing `material_ui` package.
- Database path class: production still uses `<application-support>/circalog.sqlite`. Every test uses a dedicated temporary database. The M3 Windows journey uses `<system-temp>/circalog-integration-m3-stages/circalog.sqlite` and deletes only that path. The M1 two-process journey uses `<system-temp>/circalog-integration/circalog.sqlite`; the M2 journeys use their own `<system-temp>/circalog-integration-m2-*` paths. No test opens the application-support diary.
- Schema: version 4 from M2 migrates additively through versions 5, 6 and 7. Version 5 adds one unique stage slot per event and kind; version 6 adds the interruption table, including the check that an unknown placement has a duration and no instants; version 7 adds linked sessions. No existing row is rebuilt or removed.

## Included commits

| Commit | Subject |
|---|---|
| `6ba6d7c2ecc8b10a233b99df575896e4f9efdda7` | feat(sleep): add explicit stages without inferred onset |
| `ecabaec2447b404c119772d879eaba829f5eb38c` | feat(sleep): add interruptions and overlap handling |
| `3abe782ca33eda1337a7d4e7b8f1cd0fceaa5973` | fix(correction): preserve endpoints and flag out-of-range gaps |
| the fourth functional commit on this branch | fix(sleep): close an open interruption when the night ends |

The chronological arithmetic from main `ce803a3` (version 0.12.1+4) is two features and two fixes. The release commit after this record carries 0.14.2+6; the build number is incremented once by that version commit and is not derived from SemVer.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found. |
| `flutter test` | 99 tests passed. |
| `flutter test test/data/migration_test.dart` | 2 tests passed: a version 1 database and a version 4 M2 database both migrated to version 7 with every value preserved. |
| `flutter test integration_test/start_sleep_test.dart -d windows` | Passed; the first process started Sleep in its dedicated test database. |
| `flutter test integration_test/end_sleep_test.dart -d windows` | Passed; the second process found the open Sleep, ended it once, corrected only the start and kept the end fixed. |
| `flutter test integration_test/m2_journey_test.dart -d windows` | 2 tests passed; profiles, entry details, Undo and Delete still work after the M3 schema changes. |
| `flutter test integration_test/m3_journey_test.dart -d windows` | 1 test passed; four stages, a dated gap, an unknown placement, an anchored correction with an out-of-range flag, and an end at wake all ran through the Windows UI. |
| `flutter build windows --release` | Built `build/windows/x64/runner/Release/circalog.exe`. |
| `dart run tool/semver.dart --apply --before-merge` | The first pass on the three initial commits computed 0.14.1 and wrote 0.14.1+5. The later integrity fix adds one patch; the second release uses `--base` at the first release commit and writes 0.14.2+6. |
| `dart run tool/semver.dart --check --base` at the first release commit | PASS: 0.14.2 matches the chronological arithmetic; build 6 is independent. |
| SHA-256 of the real application-support database before and after all M3 Windows journeys | `[verified unchanged before and after testing using SHA-256; exact fingerprint omitted]` before and after; exact size omitted and modification time unchanged. |

Database integrity: the M3 journey finishes with `PRAGMA integrity_check` returning `ok` and `PRAGMA foreign_key_check` returning no rows. The migration tests run the same checks after reopening each migrated file. The M1 end process also checks the same database after its correction.

## Journeys proved

- Default two-tap night: one tap starts Sleep, one later tap ends it, and the store contains only the two endpoints. No sleep-start stage is inferred from the start.
- Four explicit stages: in bed, sleep start, wake and out of bed each store their own UTC instant, original offset, zone and source. They survive closing and reopening the store and are never rewritten by an event-type edit.
- Late stage insertion: a missed in-bed stage is accepted when its order is valid; a sleep start after the recorded wake is rejected with a stage issue while the stored rows and the event revision stay unchanged.
- Open bedtime-only event: an in-bed stage can be stored without inventing a sleep start; a wake or out-of-bed stage on an open event is rejected because no end exists yet.
- Known interruption: a 02:00 to 02:20 gap is dated, ordered, and cut from the night, leaving 7 h 40 of an 8 h night.
- Unknown placement: "about 20 min" is stored as a labelled duration with null start and end. It is reported separately as uncertain and is never drawn as a notch or subtracted by guessing its position.
- Interruption actions: Start interruption, Resume sleep and End at wake act on the selected event ID. End at wake closes the night and every still-open interruption at the same wake instant without inventing a resume. A normal End while an interruption is open also closes that interruption at the end instant, so no closed night keeps a dangling gap.
- Fix after the first Windows validation: the dedicated M3 journey proved the end-at-wake path, but the ordinary End path was not covered. The follow-up test now proves that a normal end closes an open interruption at the end instant and leaves no dangling row; this is why the accumulated version has a second fix and a second release commit.
- Ordering and overlap: interruptions added out of order are ordered by start on read; a meal overlapping Sleep does not end or merge either record; two independent open starts both remain, and ending one leaves the other open.
- Manual entry: a closed manual Sleep entry does not close a running Sleep tile.
- Anchored correction: moving the start ten minutes earlier changes only the start. The end and the dated 02:00 to 02:20 gap keep their exact instants. Without the explicit anchor flag, a correction on an event with dated gaps is refused and writes nothing.
- Out-of-range gap: moving the start to 02:30 flags the 02:00 to 02:20 gap as outside the corrected interval in the committed issues and in the editor, while the gap keeps its recorded instants.
- Relative gap import: relative start and end offsets convert to UTC instants with the named zone and the recorded offset; a relative gap without its named zone is flagged instead of guessed.
- Linked sessions: two linked Sleep sessions remain two events with their 30-minute gap. The link row records the relationship and creates no event in the gap.
- Person isolation: every new operation checks the person before writing; the M2 isolation regression test still passes.

## Migration and data safety

- The version 4 M2 fixture contains a person, an interval type with a day milestone and stage labels, a closed event with zone metadata and a note, its revision, an in-bed stage, a tag and link, a labelled URL link, a required rating question and answer, a deleted event with a tombstone, and the selected-person setting. After migration to version 7 every value is read back through the production store and both integrity checks pass.
- The version 1 M1 fixture still migrates through the same production path to version 7 with its event, revision and setting preserved.
- The M2 URL links table is not reused for session links. Session relationships use the additive `event_session_links` table, so existing labelled URL rows and their foreign keys remain untouched.
- The real application-support database was hashed before and after the M3 Windows validation and was not modified. All integration tests resolve their own dedicated paths.

## Android and other targets

- Android SDK 36 is present, but the required SDK licenses remain unaccepted. No license was accepted, no check was bypassed, and no Android build or run was attempted. The Android portion of the M3 validation is blocked on that prerequisite.
- iOS, macOS and Linux were not built or run. Chrome is absent and web is not a target.
- No sensor, light, sync, export or pairing path was added by M3.

## Limits and process deviations

- **Session link table name:** the plan names `event_links` with `earlierId` and `laterId`. In the implemented M2 schema, `event_links` already stores labelled user URLs. Reusing it would mix unrelated rows and break the M2 data contract, so session links use `event_session_links`. This is an additive naming correction, not a second link model.
- **M3 journey placement:** the plan lists modifications to `integration_test/start_sleep_test.dart` and `end_sleep_test.dart`. Those two files remain the process-level M1 proof and were rerun unchanged. The M3 stages, interruptions and correction journey is `integration_test/m3_journey_test.dart`; overloading the two M1 processes would have made the original reopen proof depend on M3 UI state.
- **Open-event stage rule:** the plan says an open event may carry only inBed. The implementation allows inBed and sleepStart on an open event but rejects wake and outOfBed until an end exists. This preserves the approved four-tap flow (In bed, Mark sleep start, Woke up, Out of bed) while still never inferring onset from bedtime.
- **End at wake and stages:** End at wake records the event end and closes open interruptions at the supplied wake instant. It does not create a wake stage, because a stage is an explicit observation and the action itself is only an end choice.
- **No delete actions in M3:** the editor can add or update a stage and the tile can add interruptions, but M3 has no delete-stage or delete-interruption action. Clearing a stage field keeps the stored stage rather than deleting it silently.
- **Linked sessions are not yet edited in the UI:** the link operation and read model are implemented and tested; a screen for choosing linked sessions belongs with the later graph and wake views.
- **Missing zone:** the missing-zone flag applies to relative gap imports, where a named zone is required to convert the offsets. An absolute UTC instant with its original offset remains valid without a zone, as the design permits.
- **Uncertain totals:** an unknown placement is reported separately and is not subtracted from the sleep duration or counted as a settled break.
- The `--before-merge` build-number edge remains a known M10 Task 10.1 concern. On this branch it produced the expected build 5 because the branch starts at the last release on main; no explicit `--base` was needed.
- The integration tests use the real system clock, so receipt times are matched as patterns rather than fixed wall-clock values.
- The Android blocker is the only unverified target row. Nothing in this record claims an Android result.

## Stop point

This record stops at the validated branch `milestone/m3-stages`. No merge, push, tag, deploy or Android license acceptance was performed. Independent review and the classic two-parent merge remain with the lead.
