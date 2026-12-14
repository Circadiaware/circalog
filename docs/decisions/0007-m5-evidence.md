# Decision 0007: M5 graph-as-editor evidence

**Status:** Tasks 5.1-5.5 implemented and validated on Windows and an Android 9 guest. Analyze is clean, 140 widget/unit tests pass, all six Windows journeys pass, the Android M4/M5/M3 journeys and manual portrait/landscape/enlarged-text checks pass, and the Windows release build succeeds. Milestone merge and independent review remain with the lead.

## Candidate and environment

- Branch: `milestone/m5-graph`, created from local `main` at `dd1dbc2` (version 0.17.4+11).
- Host: Windows 11 Pro 23H2, version 10.0.22631.6199; local zone UTC+01:00; Flutter 3.50.3, Dart 3.14.3; Visual Studio Build Tools 2026 18.7.1; Android SDK 36.0.0.
- No new pub package was added. `pubspec.lock` is unchanged and no schema migration was needed; schema stays at version 7. Personal views use one `app_settings` JSON row per person (`graph_view_<personId>`).
- Environment note: the host's shared pub cache had empty directories for three transitive packages already pinned in `pubspec.lock` (`jni` 1.2.1, `path_provider_linux` 2.2.2, `path_provider_windows` 2.3.0), which broke the first Windows build. Dependencies were resolved without changing versions or `pubspec.lock` into a disposable project-scoped `PUB_CACHE`; no host setting or global Git configuration was changed.
- Android target: existing released LDPlayer 9 pool guest `<released-pool-guest>`, index 1, serial `<assigned-emulator>`, Android 9 / API 28, model `2311DRK48C`, `ro.product.cpu.abilist = x86_64,x86,arm64-v8a,armeabi-v7a,armeabi`, display 1280x720 at 240 dpi. It was claimed under the host allocator lock with a fresh exclusive generation after the 4 GiB available-RAM gate (32,258.9 MiB free physical RAM) passed. Guest data was preserved; nothing was wiped or reset. API 28 is below `targetSdk 36`, so no API 29+ scoped-storage or permission behaviour is claimed.
- Dedicated temporary databases only: production still uses `<application-support>/circalog.sqlite`. Widget tests use unique `<system-temp>/circalog_db_*` files. The M5 Windows/Android journey uses `<system-temp>/circalog-integration-m5-graph/circalog.sqlite` and deletes the database files at the end; existing M1-M4 journeys keep their own paths. No test opens or deletes the application-support diary.

## Included commits

| Commit | Subject |
|---|---|
| `dc5d2e1bd77ebc0aafdc6201d4d16bca73c40fd6` | feat(graph): build truthful 24-hour diary rows |
| `d6d3ed70a6a08e5406d5d83abecc82dae05d6a39` | feat(graph): draw and hit-test from one geometry |
| `00e08e47032e763d461a2a90d855b5f36b6a6eff` | feat(graph): edit a plotted start with preview and a fixed end |
| `cf22556faada58bea2aaea4d0aed4b12d29d2517` | feat(graph): add dated drafts, List, filters, saved views and full History editing |
| `eee4a9080739615bea9cabf606422df3cd83b354` | refactor(graph): bound graph header and History filters for enlarged text |
| `75b086c871bb63f605859c25531c1d7e40636910` | test(integration): check graph boundaries and enlarged text on the graph journey |
| `05c2b6515c9c052b5d2e726cb75192ae6183716b` | fix(graph): keep custom boundary dialog controllers until the route closes |
| `1bbd346d5a8128e94e2fe3b01f9eae928404a4cf` | chore(release): compute and commit the M5 version |
| this docs commit | docs(decisions): record M5 evidence and stop point |

## Version computation

`dart run tool/semver.dart --check --before-merge` correctly failed before the version commit because the working version was still 0.17.4. `dart run tool/semver.dart --apply --before-merge` read base `dd1dbc2` (0.17.4+11) and **five** qualifying commits: the four `feat(graph)` commits plus the real validation fix `05c2b65` (`fix(graph)`). The computed result is **0.21.1+12** (one minor per feature resetting patch, then one patch for the fix; build number incremented once from 11 to 12 and independent of SemVer). This is a deviation from the stated expectation of 0.21.0+12 based on four features, because chronological SemVer must count the fix that was actually needed. Release commit `1bbd346` wrote `version: 0.21.1+12`; `dart run tool/semver.dart --check --before-merge` then passed with exit 0 ("0.21.1 matches the chronological arithmetic; build 12 is independent"). The non-qualifying refactor, test, docs and chore commits do not change the arithmetic.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found on the final code candidate `05c2b65` and release candidate `1bbd346`. |
| `flutter test` | 140 tests passed: 120 inherited M1-M4 tests plus 20 M5 tests. |
| `flutter test test/domain/graph_model_test.dart` | 8 tests passed: 11 December noon-to-noon column, day-boundary single record, skipped/repeated zone hours with zone label, repeated local time occurrence choice, open end, interruption cuts and labelled unknown gap, overlap lanes, midnight/custom windows. |
| `flutter test test/features/graph/hit_test.dart` | 4 tests passed: midnight-crossing sleep rect, overlap lane centres, day-boundary split selecting one event with matching List, range/zoom/pan controls. |
| `flutter test test/features/graph/graph_edit_test.dart` | 2 tests passed: select + two nudges + Save with four actions and fixed end; narrow full editor with neighbouring-days preview and preservation of person, draft, range, selection and focus across 400x800 and 1200x800. |
| `flutter test test/features/graph/draft_test.dart` | 5 tests passed: dated draft at 14:00 with one-hour suggestion, +Add from today and List/filter/Show-all equivalence, dense chooser, personal views per person and long-press legend settings, editor Undo/Redo + independent date/time + Now per field + invalid-order flag. |
| `flutter test test/features/history/search_filter_test.dart` | 1 test passed: History search, date grouping, type/tag/answer filters and Show all. |
| `flutter test integration_test/start_sleep_test.dart -d windows` | 1 passed; first-process sleep start in its dedicated database. |
| `flutter test integration_test/end_sleep_test.dart -d windows` | 1 passed; second process ended the open sleep, corrected only the start and kept the end fixed. |
| `flutter test integration_test/m2_journey_test.dart -d windows` | 2 passed; profiles, questions, Undo and Delete still work. |
| `flutter test integration_test/m3_journey_test.dart -d windows` | 1 passed; stages, gaps and anchored correction still work. |
| `flutter test integration_test/m4_journey_test.dart -d windows` | 1 passed; accessibility, Night and responsive panes still work. |
| `flutter test integration_test/graph_edit_test.dart -d windows` | 1 passed; four-action receipt, fixed end, durable store, History refresh, noon/midnight/custom 21:30 boundaries, simulated 2.0 text scale in narrow/wide Graphs. |
| `flutter build windows --release` (release candidate `1bbd346`) | Built `build/windows/x64/runner/Release/circalog.exe`, 90,624 bytes, SHA-256 `6957D477DEDAEB200353BADDB9F895C803E8C8172233CBFC3B22D44C218DD3EC`. |
| `flutter test integration_test/graph_edit_test.dart -d <assigned-emulator>` | 1 passed on Android 9 (Gradle 61.5 s, install 2.6 s, test 5 s); includes boundaries, narrow editor with neighbouring preview, wide pair, durable store check and `PRAGMA integrity_check = ok` / empty foreign-key check. |
| `flutter test integration_test/m4_journey_test.dart -d <assigned-emulator>` | 1 passed (Gradle 23.1 s, install 2.8 s, test 9 s); logcat had no FATAL or RenderFlex overflow lines. |
| `flutter test integration_test/m3_journey_test.dart -d <assigned-emulator>` | 1 passed (Gradle 21.9 s, install 2.6 s, test 5 s); logcat had no FATAL or RenderFlex overflow lines. |
| `flutter build apk --debug` | Built `build/app/outputs/flutter-apk/app-debug.apk`, 189,449,324 bytes, SHA-256 `8278709387D5CEBEC80066A39D496C6DA2D390CA84AB04C2580718B7C5273424` (code candidate `05c2b65`, before the version-only release commit). |
| `adb -s <assigned-emulator> install -r app-debug.apk` | `Success`; `adb -s <assigned-emulator> shell am start -W -n org.circalog.circalog/.MainActivity` reported `Status: ok`, `TotalTime: 2997`. |
| Manual Android debug checks | Tapped Start sleep, Log coffee and End sleep through the UI; opened Graphs; exercised Midnight, Custom dialog with 21/30 and restored Noon; checked portrait-shaped viewport `wm size 720x1280`, simulated system `font_scale 2.0` with relaunch, and wide viewport `wm size 1920x1080` showing plot beside editor placeholder. Logcat had no FATAL/RenderFlex overflow lines; XML dumps and screenshots are in the host evidence directory `circalog-m5-android-evidence`. |
| SHA-256 of the real application-support database before and after all validation | `[verified unchanged before and after testing using SHA-256; exact fingerprint omitted]`, exact size omitted, modification time unchanged. |

All Windows and Android integration files use the documented Flutter 3.50.3 test-harness workaround: `binding.platformDispatcher.semanticsEnabledTestValue = false` after `ensureInitialized` and `testWidgets(..., semanticsEnabled: false)`. `graph_edit_test.dart` follows that pattern. This suppresses platform accessibility during integration tests, so Windows Narrator/UIA is not exercised; widget tests still cover semantics, and Android TalkBack remains unrun.

## Journeys proved

- **Truthful graph rows.** The default noon-to-noon window, midnight boundary and custom boundary align UTC instants with local labels and graph zone metadata; a 23:10-07:10 sleep sits in the 11 December column; intervals crossing the noon boundary remain one record with segments on both sides; skipped and repeated local hours are marked with the zone label and repeated local time requires an occurrence choice; open ends have no invented end; known dated interruptions cut only the fill and unknown placements remain a labelled duration; overlapping intervals occupy separate lanes; marker labels are at most two characters.
- **One geometry.** `GraphGeometry` produces the rectangles used by `GraphPainter` and `hitTest`; tapping the middle of midnight-crossing sleep, overlap lanes or either side of a day boundary selects the owning EventId, and the accessible List exposes the same filtered IDs and gaps with Edit actions.
- **Graph edit receipt.** From Graphs: select the 23:10 bar, press Start −5 min twice, preview the fixed end and Save. The recorded controller actions are exactly `select`, `nudge -5`, `nudge -5`, `save`; stored start becomes 23:00, the end stays 07:10 with its offset and zone, History refreshes, and selection, zoom and pan survive Save. Save issues `CorrectStart` with the expected revision; integration also verified the durable SQLite result and integrity checks.
- **Responsive Graphs.** At or above 840 logical pixels the plot sits beside the shared editor; below it the full editor opens with a neighbouring-days preview. Crossing the breakpoint preserves person, changed draft, range/boundary, selection and focus; the narrow header is a bounded horizontal strip so enlarged text cannot consume plot height. Night and the existing M4 Log/History journeys still pass.
- **Drafts and dense marks.** Tapping empty plot space opens a dated draft at the selected local hour; +Add without a selected date starts from today's date; interval drafts receive a one-hour end suggestion; saving writes StartEvent and EndEvent durably. Multiple overlapping point marks open a chooser whose choices select their own record.
- **Filters, List and Show all.** Graph type/tag/highlight filters update the plot and List from the same model; List shows the same filtered records plus known and uncertain gaps; Show all clears filters and the view highlight tag. History adds search, date grouping, type/tag/answer filters and Show all while preserving row/detail editor navigation.
- **Personal views.** Endpoint markers, durations, points, labels, colour and highlight tag are saved per person in `app_settings`; reopening a controller reads the saved view, another person keeps the default view, and long-pressing a legend item opens the same settings.
- **Full editor.** Undo/Redo covers start edits, date and time are independent fields with a Now action per field, an invalid start/end order is flagged and disables Save, and no date, endpoint or interruption is shifted silently.

## Data safety

- No new package and no schema change; existing version 7 databases open unchanged.
- All tests use dedicated temporary databases; the graph edit journey finishes with `PRAGMA integrity_check` returning `ok` and `PRAGMA foreign_key_check` returning no rows.
- The real application-support diary was not opened or modified: SHA-256 `[verified unchanged before and after testing using SHA-256; exact fingerprint omitted]`, exact size omitted, before and after all Windows and Android validation; the release build does not open the diary.
- Android cleanup: `adb uninstall org.circalog.circalog` succeeded, package list contains no Circalog package, `font_scale` restored to 1.0 and `wm size` reset to physical 1280x720; our named `/sdcard/m5-*.xml` dumps were removed; other guest data was preserved. The guest was stopped under the allocator lock (`ldconsole quit --index 1`): `isrunning` reported `stop`, `list2` showed the row stopped, captured player/VM process identities (dnplayer <local-pid> and Ld9BoxHeadless <local-pid>, with start times) were verified exited, and the ownership record was marked `stopped-released` with `shutdown_verified=true` and `evidence_saved=true`; `allocation-owner.json` was released and the lock removed. Instance 0 was untouched and stopped.

## Limits, deviations and unrun rows

- **Version deviation:** 0.21.1+12 rather than 0.21.0+12 because the validation fix `05c2b65` qualifies chronologically; see Version computation above. No history was rewritten and no release commit was collapsed.
- **Task 5.2 Red step:** the hit-test test was authored after its implementation rather than as a separate failing run; Tasks 5.1, 5.3 and 5.4 had failing Red runs before implementation. An unused-import analyzer warning in the 5.2 commit was removed by the 5.3 commit; final analyze is clean.
- **Test-harness keyboard/semantics limits:** Windows integration keyboard events and surface resizes and the 2.0 text scale were driven through the Flutter test binding, not physical OS input/display settings; the documented semantics override means Windows Narrator/UIA is not exercised on Windows. Android TalkBack is not installed, so a real Android screen-reader pass is unrun.
- **True Android rotation:** LDPlayer did not support framework rotation in M4; portrait was checked through a portrait-shaped `wm size 720x1280` viewport and wide layout through `wm size 1920x1080`; true OS rotation state preservation remains unrun on this guest.
- **Other targets:** iOS, macOS and Linux were not built or run. Android release APK signing/distribution was not built; Android validation used the debug APK and integration-test debug build on API 28. API 29+ permission/scoped-storage behaviour is unrun.
- **Android manual UX evidence:** the manual debug session exercised Log -> Sleep/Coffee -> Graphs and the Noon/Midnight/Custom 21:30 steps through adb taps and UI dumps; exact controller assertions for boundaries and simulated 2.0 scale were made by the Android `graph_edit_test.dart` run. The wide-pair check on the 1920x1080 override showed the plot beside the empty editor placeholder; selection/editing in the wide pair was exercised by the widget and Windows journeys and by the Android graph edit test's binding-driven wide surface check.
- **Storage audit:** after Windows and Android builds the worktree ignored `build/` tree measured 2,552,257,940 bytes across 1,167 files and host C: free space was 16.85 GiB, below the 20 GiB review floor; build outputs are regenerable and were retained for review rather than deleted, with exact artifact hashes recorded above. Host temp evidence directory `circalog-m5-android-evidence` (25 files: XML dumps and screenshots) and test scratch directories under system temp remain outside the repository and are reported for cleanup.
- **Known defects:** none identified in the covered M5 journeys. **Untested paths:** true Android rotation, API 29+, TalkBack, iOS/macOS/Linux, and real sensor/light paths which belong to later milestones.

## Stop point

This record stops at branch `milestone/m5-graph`, release commit `1bbd346` (version **0.21.1+12**) plus this evidence docs commit, with local `main` unchanged at `dd1dbc2` and root checkout immutable. All commits remain intact; no push, tag, history rewrite or merge was performed. The lead owns independent review and the classic two-parent merge.
