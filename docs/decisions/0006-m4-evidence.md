# Decision 0006: M4 accessibility, Night and responsive evidence

**Status:** The final Log semantics fixes are closed. Windows gate green with the adopted test-harness semantics override: analyze, 120 widget tests, all five journeys and the release build pass with no flutter_windows.dll crash and the real diary unchanged. Android recheck passed on API 28, including the final bounded switcher, no body-sized Night node, Night/reveal and the M4 journey. The override suppresses platform accessibility in integration tests, so Windows Narrator/UIA is not exercised; widget tests still cover semantics. API 29+, true rotation and a screen-reader pass remain unrun; milestone merge pending independent review.

## Candidate and environment

- Host: Windows 11 Pro 23H2, version 10.0.22631.6199.
- Flutter 3.50.3, Dart 3.14.3. Windows desktop and one LDPlayer 9 Android guest were used.
- No package was added for M4. The semantics, focus, shortcut and layout work uses Flutter built-ins only: `Semantics`, `FocusNode`, `Focus`, `RovingFocusGroup` as implemented in the app, `CallbackShortcuts`, `PopScope` and `LayoutBuilder`.
- Chrome is absent and web is not a target. No physical device was used.
- Database path class: production still uses `<application-support>/circalog.sqlite`. Every widget and integration test uses a dedicated temporary database. The M4 journey uses `<system-temp>/circalog-integration-m4-a11y/circalog.sqlite`; the M1 two-process journey uses `<system-temp>/circalog-integration/circalog.sqlite`; the M2 and M3 journeys keep their own paths. No test opens or deletes the application-support diary.
- Schema: unchanged at version 7. The Night setting is one `app_settings` row (`night_mode`), a table that already existed; no migration and no record rewrite were needed.

## Included commits

| Commit | Subject |
|---|---|
| `5f77bf1` | feat(a11y): add equivalent touch, keyboard and screen-reader actions |
| `c4437de` | feat(a11y): add Night mode and enlarged-text reflow |
| `601683c` | feat(layout): add responsive panes with state preservation; this record is part of it |
| `97bc8e4` | fix(a11y): keep additional active tiles dark in Night; the follow-up from independent review |
| `9888b07` | docs: transfer the M5 layout acceptance and record the Night fix |
| `6ffdcab` | docs(decisions): record the M4 Android validation and license authorization |
| `333bf4e` | fix(a11y): bound the person switcher semantics node; first review-recheck fix |
| `eea3103` | chore(release): compute and record the M4 semantics-fix version |
| `5ef5107` | fix(a11y): host the person menu on a bounded button; second review-recheck fix |
| `3f09851` | chore(release): compute and record the M4 bounded-menu version; superseded build 9 |
| `afb3cbe` | chore(release): record the M4 bounded-menu build 10; previous release |
| `fe84194` | docs(decisions): record the M4 review-recheck fixes and final evidence |
| `4863b10` | test(integration): disable tester semantics for Windows teardown; did not clear the host assertion alone |
| `7e99e00` | docs(decisions): record the Windows teardown finding and the interim result |
| `5b34846` | test(integration): override platform semantics for Windows teardown; final gate green |
| `ca99d14` | docs(decisions): record the completed Windows teardown workaround |
| `4fe58cf` | fix(a11y): close Night badge and person-switcher semantics splits; final semantic fixes |
| `7dec9e6` | chore(release): compute and record the M4 final semantics version; final release |
| this docs commit | docs(decisions): record the final Log semantics fixes and evidence |

The three features from main `172a102` (version 0.14.2+6) compute 0.17.0. The release sequence is: `d80d631` **0.17.0+7** (three features), `61354d4` **0.17.1+8** (Night fix for additional active starts), `eea3103` **0.17.2+9** (first person-switcher semantics fix), `afb3cbe` **0.17.3+10** (second person-switcher fix, computed from the actual last-release base `eea3103` because build 9 was already consumed), and `7dec9e6` **0.17.4+11** (final Night-badge and person-switcher label fix, computed from `afb3cbe`). `3f09851` wrote 0.17.3+9 by mistakenly using base `61354d4`, which precedes the third release; its commit message says build 10 while its pubspec is +9, so `afb3cbe` and this record are authoritative for that step. It is superseded by 0.17.3+10 and remains in history without rewrite. The build number increments on every version commit and is never derived from SemVer. The eventual milestone merge message must list all five release commits, note the superseded +9, and name **0.17.4+11** (`7dec9e6`) as the merge candidate.

## Commands and results

| Command | Result |
|---|---|
| `flutter analyze` | No issues found, run before each commit and again over the final candidate. |
| `flutter test` | 120 tests passed on the final candidate. |
| `flutter test test/features/accessibility/focus_test.dart test/features/accessibility/semantics_test.dart` | 8 tests passed: 48 by 48 targets, exact spoken labels, the bounded person-switcher node, Tab and arrow traversal, Enter and Space activation, Escape and Back draft guard, live-region receipt. |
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

**Windows teardown finding and adopted workaround (2026-12-14):** the Flutter 3.50.3 Windows integration teardown flips platform semantics true after the tester-owned `SemanticsHandle` is disposed, tripping the `SemanticsHandle` assertion and a `flutter_windows.dll` access violation (`0xc0000005` at `0x3d116`); `flutter drive` fails identically. A bare probe with `semanticsEnabled: false` and no semantics tree passed with no transition, and the verifier's separate prototype of the platform override at `7e99e00` passed all five journeys. The failure reproduced with the unchanged `6ffdcab` file, confirming it is a host/toolchain issue rather than the person-switcher fix. Narrowing only the tester side (`4863b10`) did not clear it in this semantics-rich app. The adopted fix `5b34846` sets `platformDispatcher.semanticsEnabledTestValue = false` after `ensureInitialized` in all five integration files, in addition to `semanticsEnabled: false` on every `testWidgets` call; no assertion, step, driver or product code changed.

**Windows results after `5b34846`:** `flutter analyze` clean; `flutter test` **120 passed**; the M4, M1 start, M1 end, M2 (2 tests) and M3 journeys **all pass** on Windows; `flutter build windows --release` builds; **zero** `circalog.exe` or `flutter_windows.dll` Application Error (event 1000) records since the batch start; real application-support database SHA-256 unchanged.

**Suppression limitation:** the integration journeys no longer exercise real Windows platform accessibility/UIA enablement or Narrator. Semantics behaviour remains covered by the 120 widget tests, but the Windows Narrator/UIA pass and the Android TalkBack pass remain unrun. Revisit this workaround when Flutter fixes the Windows integration semantics teardown; Task 10.2 remains the full matrix owner. The change is test-only and non-qualifying for SemVer; the final version after the Log semantics fix is 0.17.4+11.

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

## Android validation

**Authorization and licenses.** On 2026-12-14 the user explicitly authorized accepting the Android SDK licenses on this host. `flutter doctor --android-licenses` was fed `y` non-interactively; the output ended `All SDK package licenses accepted`. The two new or updated license hashes were `android-googlexr-license` and `microxr-sysimage-license` (written 2026-12-14 18:08:53 local time). `flutter doctor -v` now reports `[√] Android toolchain - develop for Android devices (Android SDK version 36.0.0)`. The only remaining Android note is the pre-existing `Multiple adb binaries found` warning (the SDK platform-tools adb and a second copy on the host PATH); it is non-blocking and no server was killed. No other Android prerequisite is missing.

**Target.** The existing released LDPlayer 9 pool guest `<released-pool-guest>` was reused under the host allocator lock; its user data was preserved and nothing was reset or cleared. LDPlayer `v9.5.39.0`; index 1; serial `<assigned-emulator>`; Android 9 / API 28; model `2311DRK48C`; `ro.product.cpu.abilist = x86_64,x86,arm64-v8a,armeabi-v7a,armeabi`; display 1280x720 at 240 dpi. The APK has `minSdk 24` and `targetSdk 36`; API 28 is below the target, so no API 29+ scoped-storage or permission behaviour is validated here. The M4 layout, focus, Night and draft paths do not depend on API 29+ behaviour.

| Android command | Result |
|---|---|
| `flutter build apk --release` | Built `build/app/outputs/flutter-apk/app-release.apk` (54.0 MB) in 621.8 s. Only the routine Material icon tree-shaking message; no error. |
| `flutter build apk --debug` | Built `app-debug.apk` in 80.9 s; used for the manual device checks and debug overflow logging. |
| `adb -s <assigned-emulator> install -r app-release.apk` | `Success`; package `org.circalog.circalog`, versionCode 8, versionName 0.17.1, minSdk 24, targetSdk 36. |
| `adb -s <assigned-emulator> shell am start -W -n org.circalog.circalog/.MainActivity` | `Status: ok`, `TotalTime: 1546`, resumed activity, app PID <local-pid>, no fatal exception in logcat. |
| `flutter test integration_test/m4_journey_test.dart -d <assigned-emulator>` | **1 passed**: Gradle 99.1 s, install 2.6 s, test 9 s. Keyboard activation, Night and reveal, narrow and wide layouts, History selection, Escape and Back draft guard, and simulated scale 2.0 ran on the Android device. |
| `flutter test integration_test/start_sleep_test.dart -d <assigned-emulator>` | **Passed** after one retry (Gradle 22.0 s, install 2.6 s, test 1 s). The first attempt hung in the Flutter tool for over 30 minutes after the previous test and was stopped as an own process; the retry started, installed and passed normally. |
| `flutter test integration_test/end_sleep_test.dart -d <assigned-emulator>` | **Failed as a harness limit, not an app defect.** Each `flutter test -d` reinstalls the app and clears its private data; logcat shows `PACKAGE_REMOVED` for `org.circalog.circalog`. The second process therefore saw no open Sleep and no closed Sleep, and the no-open branch failed at `find.textContaining('Closed ')`. The M1 two-process Android journey is unrun. |
| `flutter test integration_test/m2_journey_test.dart -d <assigned-emulator>` | **2 passed** (17 s). |
| `flutter test integration_test/m3_journey_test.dart -d <assigned-emulator>` | **1 passed** (5 s). |
| `adb shell wm size 720x1280` | Portrait-shaped 720x1280 viewport: stacked tiles and bottom navigation bar, no RenderFlex overflow in logcat; screenshot `portrait-size.png`. Restored with `wm size reset`. |
| `adb shell settings put system font_scale 2.0` plus force-stop and relaunch | Enlarged text reflowed with no overflow or RenderFlex line; Night was still active and no clock appeared; screenshot `scale-2.0-portrait.png`. Restored to 1.0. |
| `adb shell input keyevent 61` (Tab), `20` (DPAD_DOWN), `66` (Enter) | The first three Tabs and Enter focused and enabled the Night toggle: `ui-after-enter.xml` and `keys-enter.png` show Night enabled and focused while `Start sleep` is still inactive. A later DPAD_DOWN plus Enter started Sleep; `ui-night-active.xml` and `night-active.png` show the active `End sleep` tile, no `since` or clock and the visible focus ring. Reveal then restored `Me · Sleep saved 19:13` and `0 h since 19:13` (`night-revealed.png`). |
| `adb shell pm list packages` and `settings get secure enabled_accessibility_services` | No TalkBack or other accessibility service is installed (`enabled_accessibility_services = null`). No account or package was installed for this check. A real screen-reader pass is **unrun**. |

**Rotation and state.** LDPlayer refused framework rotation: with `accelerometer_rotation=0` and `user_rotation=1`, `dumpsys window displays` still reported `mCurrentOrientation=0` and the physical display stayed 1280x720; the screenshot was unchanged. True portrait/landscape rotation is therefore unrun on this guest. The portrait-shaped viewport above exercises the same layout code at a portrait size, and the M4 journey on the device exercised the binding-driven 400x800/1200x800 resize with a changed draft and a selected entry. Real-rotation state preservation (draft and selection across an OS rotation) remains unverified.

## Person-switcher recheck (first pass, superseded by `4fe58cf`)

The independent live Android dump of 0.17.1+8 showed `android.widget.Button [Me, switch person.]` bounds `[122,120][1280,720]` landscape and `[0,120][720,1160]` portrait, containing the Night toggle and tiles; in portrait the Night badge merged into the sentence.

- **First fix `333bf4e`:** the label became a container node. The bounded label appeared, but the Android re-dump still showed a body-sized `Switch person` button `[0,120][720,1160]` containing the Night controls and tiles, so the defect was not closed.
- **Second fix `5ef5107`:** the person menu is hosted on a bounded button instead of the popup host that carried the tooltip semantics into the body. The final Android dump (`semantics-portrait-final.xml`, portrait 720x1280) shows the switcher button and its `Me, switch person.` label at `[72,132][145,204]`, the `Night mode` toggle at `[157,132][229,204]`, the Sleep tile `Me, Sleep, Start sleep.` at `[24,228][354,396]`, the Coffee tile at `[24,414][354,582]`, and the four navigation destinations as separate nodes. The Night badge is not part of the label. The person menu still opens (`person-menu-android.xml` has the Me entry and Manage people); Night with Reveal still hides the clock (`semantics-night-final.xml`, `night-final-android.png`); no overflow or fatal exception was logged.
- **Test:** `semantics_test.dart` asserts the exact `Inez, switch person.` label, the label node and the button node each smaller than 250 by 120, the Night toggle as a separate node with tooltip `Night mode`, and the exact Night tile label `Inez, Sleep, End sleep.`.

## Final Log semantics recheck (2026-12-14)

The independent recheck found two remaining Log defects: a body-sized `Night` node from the visual badge, and the person-switcher label split into an unlabeled clickable button plus a non-clickable child view.

- **Night badge:** the visual badge is now wrapped in `ExcludeSemantics`; the Night toggle already exposes `Night mode` and its state. No `Night` label remains and the Log body sentence never absorbs it.
- **Person switcher:** the label container inside the button was removed, so the exact `Me, switch person.` sentence merges into the bounded actionable button node. The popup menu and the 48-pixel target are unchanged.
- **Tests:** the widget test now requires the button node to carry both the exact label and the tap action with bounded bounds, no duplicate label-only node, the Night toggle tooltip, no `Night` label, a body label without Night, and the exact Night tile label. Count remains 120.
- **Windows after `4fe58cf`:** `flutter analyze` clean; `flutter test` 120 passed; M1 start/end, M2 (2), M3 and M4 all pass; release build succeeds; real database hash unchanged.
- **Android after `4fe58cf`:** `final-normal.xml` shows `Button [Me, switch person.]` clickable at `[72,132][145,204]` with no child label; `final-night.xml` has no body-sized Night node, the same bounded switcher, and separate Night/Reveal/Sleep/navigation nodes; `final-active-night.xml` shows the active End sleep tile with no clock; `final-reveal.xml` restores the clock and shows Hide time; `final-menu.xml` confirms the menu opens; no overflow or fatal exception. The Android M4 journey **passed** on this run (Gradle 31.9 s, install 2.9 s, test 9 s). Evidence is under the existing temp evidence directory (`final-normal.xml`, `final-night.xml`, `final-active-night.xml`, `final-reveal.xml`, `final-menu.xml`, `final-night.png`, `final-reveal.png`).
- **Commit and version:** the coherent fix is `4fe58cf`; the release is `7dec9e6`, version **0.17.4+11**. Both `--check --base afb3cbe` and `--check --before-merge` PASS.

## Other targets

- iOS, macOS and Linux were not built or run. Windows Narrator was not run; Windows accessibility evidence is the widget semantics tests and the Android TalkBack check remains unrun.
- The Windows keyboard events were sent through the Flutter test binding, not by physical key presses. The Windows surface resizes were driven through the binding. The enlarged text was simulated through the platform text-scale test hook, not by changing the Windows display setting. These are the available Windows evidence, not a claim about every operating-system input path.
- The Android TalkBack pass, true framework rotation and the M1 two-process journey remain unrun for the reasons above. The Android text scale was a real system `font_scale` setting, restored to 1.0 afterwards.
- The Android M4 journey was run successfully earlier in the session on 0.17.1+8. The final re-run on the review-fix candidate hung in the Flutter tool twice (including after the clean rebuild) and was stopped as an own process; the fixed build was instead verified directly with the portrait accessibility dump above. This is a harness hang, not a test failure.
- The app was uninstalled after the batch (`adb uninstall`); the package list is empty and no Circalog app-private database or settings remain on the guest. The guest itself was stopped with `ldconsole quit --index 1`; the player/VM processes from the final claim (dnplayer <local-pid>, Ld9BoxHeadless <local-pid>) were verified exited after the stop, and its other user data was preserved with no reset.

## Limits and process deviations

- **Wide Graphs plot and the narrow editor preview transferred to M5:** M4 Task 4.3 named the wide Graphs pairing and the narrow editor neighbouring-days preview, but both depend on M5's plot and day windows. The transfer is now explicit in **Task 5.3** of `docs/superpowers/plans/2026-12-13-circalog.md`, whose **owner is the M5 implementer**: at or above 840 logical pixels Graphs pairs the plot with its editor; below it the full editor opens with a neighbouring-days preview; person, draft, range, selection and focus survive a resize. M4 provides the breakpoint and the `ResponsivePanes` primitive that Log and History already use; the plot itself remains M5's. Task 5.3's Red and Green now carry this acceptance.
- **Changed-entry Undo difference in Night (deliberate safety exception):** when Undo last step would write against an entry that changed, Night still shows the difference confirmation, which can name the changed field and a time. This is intentional and must not be suppressed: withholding the difference would hide the consequence of the write and defeat the safety check. Night withholds routine time labels, not the evidence a person needs to decide a write.
- **Range preservation:** there is no graph range control before M5. Person, selection, draft and focus are preserved; a range is not applicable until Task 5.3 delivers it.
- **M1, M2 and M3 journey adjustments:** wide History now selects a row into the detail pane, so the journeys open the editor through `history-detail-edit` when the row tap selected instead of navigating, and they wait for the `editor-start` key rather than the duplicate `Edit entry` label that now also exists in the detail pane. The assertions and the corrected data are unchanged.
- **New file:** `lib/app/responsive.dart` holds the breakpoint and the two-pane primitive; the plan listed only `navigation_shell.dart` among the shell files. The primitive is shared by Log and History and is directly related to task 4.3.
- **Widget tests versus the real shell:** the Log focus test builds Log without a Night setting, so its Tab order is person then tiles. In the real application the Night controls add stops; the Windows journey tabs until the first tile actually holds focus instead of assuming a fixed count.
- **Night receipt wording:** for an interruption status, Night shows `Interruption saved` instead of the day text, which names the interrupted or resumed moment. The outcome is kept; the clock is not.
- **Two fixes for one finding:** the first container-label fix was insufficient on the real Android dump because the popup host still produced a body-sized button around the Night controls and tiles. A second production change was required, so chronological SemVer from `61354d4` applies two patches: 0.17.1+8 -> 0.17.2+9 (`eea3103`) -> 0.17.3. The build number is 10 (`afb3cbe`), computed from the actual last release `eea3103`; the intermediate `3f09851` wrote 0.17.3+9 from the older base and is superseded. This is a deviation from the lead's expected single-fix 0.17.2+9; no history was rewritten and no arithmetic was collapsed.
- **Windows teardown workaround adopted:** Flutter 3.50.3 flips platform semantics true after the integration tester handle is disposed on Windows, causing the `SemanticsHandle` assertion and a `flutter_windows.dll` access violation. The adopted test-only fix in `5b34846` disables the tester handle (`semanticsEnabled: false`) and sets `platformDispatcher.semanticsEnabledTestValue = false` after `ensureInitialized` in all five files. It changes no assertion, step or product code. The full Windows gate is green after it. The limitation is deliberate: these journeys no longer exercise real Windows platform accessibility/UIA enablement or Narrator; the 120 widget tests still cover semantics, and the Windows Narrator/UIA pass remains unrun. Revisit when Flutter fixes the teardown bug; Task 10.2 remains the full matrix owner.
- The `--before-merge` build-number edge remains a known M10 Task 10.1 concern. On this branch the accumulated arithmetic is 0.17.3 and the final build is 10.

## Stop point

This record stops at the branch `milestone/m4-accessibility`, version **0.17.4+11**, final merge candidate `7dec9e6`, with the final Log semantics fix `4fe58cf` and this documentation commit after it. No merge, push or tag was performed. The Android SDK licenses were accepted on 2026-12-14 with the user's explicit authorization; the Android build, install, launch, M4/M2/M3 journeys, portrait-sized viewport, text scale, real adb key events and the final person-switcher/Night accessibility dumps are recorded above. All prior commits remain intact, including the superseded `3f09851`. The full Windows gate — analyze, 120 widget tests, M1 start/end, M2, M3, M4 and the release build — passes with zero flutter_windows.dll crash events and an unchanged real diary; the Android M4 journey also passed on the final fix. The M1 two-process Android journey, true framework rotation, API 29+ behaviour, TalkBack and Windows Narrator/UIA remain unrun for the named reasons; the integration semantics override means real Windows platform accessibility enablement is not exercised. Task 10.2 remains the full matrix owner. Independent review and the classic two-parent merge remain with the lead.
