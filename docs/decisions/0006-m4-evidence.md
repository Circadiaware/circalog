# Decision 0006: M4 accessibility, Night and responsive evidence

**Status:** Windows and widget-level behaviour verified, including the follow-up Night fix for additional active starts; Android blocked by unaccepted SDK licenses; milestone merge pending independent review.

## Candidate and environment

- Host: Windows 11 Pro 23H2, version 10.0.22631.6199.
- Flutter 3.50.3, Dart 3.14.3. Windows desktop is the available validation target.
- No package was added for M4. The semantics, focus, shortcut and layout work uses Flutter built-ins only: `Semantics`, `FocusNode`, `Focus`, `RovingFocusGroup` as implemented in the app, `CallbackShortcuts`, `PopScope` and `LayoutBuilder`.
- Chrome is absent and web is not a target. No emulator or physical device was used.
- Database path class: production still uses `<application-support>/circalog.sqlite`. Every widget and integration test uses a dedicated temporary database. The M4 journey uses `<system-temp>/circalog-integration-m4-a11y/circalog.sqlite`; the M1 two-process journey uses `<system-temp>/circalog-integration/circalog.sqlite`; the M2 and M3 journeys keep their own paths. No test opens or deletes the application-support diary.
- Schema: unchanged at version 7. The Night setting is one `app_settings` row (`night_mode`), a table that already existed; no migration and no record rewrite were needed.

## Included commits

| Commit | Subject |
|---|---|
| `5f77bf1` | feat(a11y): add equivalent touch, keyboard and screen-reader actions |
| `c4437de` | feat(a11y): add Night mode and enlarged-text reflow |
| `601683c` | feat(layout): add responsive panes with state preservation; this record is part of it |
| `97bc8e4` | fix(a11y): keep additional active tiles dark in Night; the follow-up from independent review |
| this docs commit | docs(decisions): transfer the M5-owned responsive acceptance and record the Night exception |

The three features from main `172a102` (version 0.14.2+6) compute 0.17.0. The first `chore(release)` commit `d80d631` carries 0.17.0+7. The follow-up fix is one patch: from the explicit last-release base `d80d631`, the second accumulated release carries **0.17.1+8**. The build number is incremented once by each version commit and is not derived from SemVer. The eventual milestone merge message must list both release commits and name 0.17.1+8 as the merge candidate.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found, run before each commit and again over the final candidate. |
| `flutter test` | 119 tests passed on the final candidate. |
| `flutter test test/features/accessibility/focus_test.dart test/features/accessibility/semantics_test.dart` | 7 tests passed: 48 by 48 targets, exact spoken label, Tab and arrow traversal, Enter and Space activation, Escape and Back draft guard, live-region receipt. |
| `flutter test test/features/accessibility/night_test.dart test/features/accessibility/text_scale_test.dart` | 8 tests passed: Night text and speech hidden, person/action/status retained, reveal restores, Night setting persists in `app_settings`, two independent open starts both stay dark with a complete End sentence, scale 2.0 reflows at 400 by 800 and 1200 by 800. |
| `flutter test test/features/responsive/resize_test.dart` | 5 tests passed: wide Log recent pane, wide History detail pane, selection, focus, person and changed draft preserved on resize, rail and bar exactly at 840. |
| `flutter test integration_test/m4_journey_test.dart -d windows` | 1 test passed through the Windows build: keyboard-only activation, Night and reveal, narrow and wide Log, wide History selection, resize preservation, Escape and Back draft guard, enlarged text simulated through the binding. |
| `flutter test integration_test/start_sleep_test.dart -d windows` | Passed; the first process started Sleep in its dedicated test database. |
| `flutter test integration_test/end_sleep_test.dart -d windows` | Passed; the second process ended the open Sleep through the Windows UI, corrected only the start through wide History, and kept the end fixed. |
| `flutter test integration_test/m2_journey_test.dart -d windows` | 2 tests passed; profiles, questions, Undo and Delete still work after the M4 layout and focus changes. |
| `flutter test integration_test/m3_journey_test.dart -d windows` | 1 test passed; stages, gaps and the anchored correction still work through the Windows UI. |
| `flutter build windows --release` | Built `build/windows/x64/runner/Release/circalog.exe`. |
| SHA-256 of the real application-support database | `[verified unchanged before and after testing using SHA-256; exact fingerprint omitted]`, exact size omitted, unchanged from the M3 record and after the full M4 Windows batch. |

The M4 journey and the M1, M2 and M3 Windows journeys in the table were rerun on the follow-up fix `97bc8e4`; the results are those reruns. The release build was produced on the same fix candidate.

## Journeys proved

- **Equivalent actions.** Each tile has one spoken sentence in the approved form, for example `Inez, Sleep, started Friday 23:10, End sleep.` The visible title and subtitle are excluded from the merged label, so the button speaks one complete sentence and keeps its own tap action. Interruption actions, End at wake, the person switcher, receipt Edit, Undo and Retry carry their own person and type sentences.
- **Targets.** Every checked Log action is at least 48 by 48 logical pixels: person switcher, both tiles, the four sleep actions, receipt Edit and Undo. The theme sets the minimum for text, filled, outlined and icon buttons; the tile keeps its 220 by 112 minimum and grows with text.
- **Focus groups.** Tab reaches the person switcher, the Night toggle, the tiles and the receipt actions in reading order. Inside the tile group, the arrow keys, Home and End move focus; Tab leaves the group at its single active member. The receipt and sleep-action groups use the same roving rule. A three-pixel ring is painted over the focused control without changing its size.
- **Activation.** Enter and Space activate the focused tile through the real button action; the proof started an interruption with Enter and logged coffee with Space.
- **Escape and Back.** Escape opens the discard question for a changed editor draft; Back (the platform pop route) opens the same question. Keep editing returns to the draft; Discard closes the editor without saving. An unchanged editor closes immediately, without a question.
- **Night.** Night paints the ink surface and hides clock and elapsed text and their speech on Log. The primary tile becomes `Inez, Sleep, End sleep.`; the receipt becomes `Inez · Coffee saved`; the person, the next action and the save status stay. Reveal restores the times and the `started Friday 23:10` speech; Hide removes them again. Leaving Night restores the day labels. The setting is stored in `app_settings` and read on the next start; reveal is deliberately not persisted.
- **Additional active starts.** Two independent open Sleep starts appear as the primary tile and one compact additional tile. In Night neither shows elapsed or clock text, and no semantics carries a time; the additional End action speaks `Me, Sleep, End sleep.`; reveal restores the elapsed text and both clocks; ending the additional start closes only that event and leaves the other open.
- **Enlarged text.** At text scale 2.0 the tile grows instead of clipping its wrapped title and subtitle, the header wraps, and the receipt and action groups wrap. No overflow was reported at 400 by 800 or 1200 by 800 on Log or the four-destination shell.
- **Wide and narrow.** The breakpoint is 840 logical pixels. Wide Log puts the recent entries beside the tiles and each row opens the shared editor; narrow Log removes that pane. Wide History selects a row into a detail pane with Edit, Delete or Restore; narrow History opens the full editor directly. The body keeps one element path whether or not the rail is present, so crossing 840 preserves the person, the selected entry, the changed draft and the focused tile. Save and Cancel remain visible in the narrow full editor.
- **Resize proof.** The widget test changes 400 by 800 to 1200 by 800 and back with a changed draft and a selected entry; the Windows journey repeats the selection and draft checks and adds the shell rail transition.

## Data safety

- No schema change was required. Night uses the existing `app_settings` table; M1, M2 and M3 databases open on the unchanged schema version 7.
- The idempotent operations, revisions, person isolation and fixed-end correction paths are unchanged. The M1, M2 and M3 journeys were rerun on Windows after the M4 changes and still pass.
- The real application-support database was not opened or modified. All tests resolve a dedicated temporary path, and the release build does not open the diary.

## Android and other targets

- Android SDK 36 is present, but the required SDK licenses remain unaccepted. No license was accepted, no check was bypassed, and no Android build or run was attempted. The Android portion of the M4 validation is blocked on that prerequisite.
- iOS, macOS and Linux were not built or run.
- The Windows keyboard events were sent through the Flutter test binding, not by physical key presses. The Windows surface resizes were driven through the binding. The enlarged text was simulated through the platform text-scale test hook, not by changing the Windows display setting. These are the available Windows evidence, not a claim about every operating-system input path.

## Limits and process deviations

- **Wide Graphs plot and the narrow editor preview transferred to M5:** M4 Task 4.3 named the wide Graphs pairing and the narrow editor neighbouring-days preview, but both depend on M5's plot and day windows. The transfer is now explicit in **Task 5.3** of `docs/superpowers/plans/2026-12-13-circalog.md`, whose **owner is the M5 implementer**: at or above 840 logical pixels Graphs pairs the plot with its editor; below it the full editor opens with a neighbouring-days preview; person, draft, range, selection and focus survive a resize. M4 provides the breakpoint and the `ResponsivePanes` primitive that Log and History already use; the plot itself remains M5's. Task 5.3's Red and Green now carry this acceptance.
- **Changed-entry Undo difference in Night (deliberate safety exception):** when Undo last step would write against an entry that changed, Night still shows the difference confirmation, which can name the changed field and a time. This is intentional and must not be suppressed: withholding the difference would hide the consequence of the write and defeat the safety check. Night withholds routine time labels, not the evidence a person needs to decide a write.
- **Range preservation:** there is no graph range control before M5. Person, selection, draft and focus are preserved; a range is not applicable until Task 5.3 delivers it.
- **M1, M2 and M3 journey adjustments:** wide History now selects a row into the detail pane, so the journeys open the editor through `history-detail-edit` when the row tap selected instead of navigating, and they wait for the `editor-start` key rather than the duplicate `Edit entry` label that now also exists in the detail pane. The assertions and the corrected data are unchanged.
- **New file:** `lib/app/responsive.dart` holds the breakpoint and the two-pane primitive; the plan listed only `navigation_shell.dart` among the shell files. The primitive is shared by Log and History and is directly related to task 4.3.
- **Widget tests versus the real shell:** the Log focus test builds Log without a Night setting, so its Tab order is person then tiles. In the real application the Night controls add stops; the Windows journey tabs until the first tile actually holds focus instead of assuming a fixed count.
- **Night receipt wording:** for an interruption status, Night shows `Interruption saved` instead of the day text, which names the interrupted or resumed moment. The outcome is kept; the clock is not.
- The `--before-merge` build-number edge remains a known M10 Task 10.1 concern. On this branch the base is the last release on main and three feature commits compute 0.17.0 with build 7.

## Stop point

This record stops at the validated branch `milestone/m4-accessibility`. No merge, push, tag or Android license acceptance was performed. Independent review and the classic two-parent merge remain with the lead, after the Android license question is resolved.
