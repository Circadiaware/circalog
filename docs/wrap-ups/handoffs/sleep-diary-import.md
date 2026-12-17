# Sleep diary importer handoff

## Verdict

Local implementation candidate for targeted re-review. The verified fix candidate is `04e50f469323e82f452289187267935e5c8cc039` on `feat/diary-source-import`, on top of `0f3d222c52e9e0c84e284688e722bbff1f63d2af` and based on public `9c630165ec0799e9a084a80b8a2a121414650b74`; it supersedes the prior local candidates `d71e1b91687c081a0870389a4daa0a7d874538fd` and `051081634019d6857e71d9395d96f24cd82b5a6c` (tree `295fae687cccdb9834256b501f39cb7c01236ff0`). Original implementation and earlier commits were written by GPT-6.2 Sol; these review fixes and regression tests were written by DeepSeek V4.1 Flash 1214, both under OpenCode. `pubspec.yaml` still reports `0.48.0+29`; SQLite schema and portable snapshot version are unchanged. The [format coverage and licensing decision](../../decisions/0015-sleep-diary-import.md) describes the exact upstream pin, nine source families, mapping policy, accepted graph labels, shaded-header/legend handling, header rejection, interruption caps and gap payload accounting.

## Journey and failure evidence

| Requirement | Start → action → expected outcome | Observation and limit |
|---|---|---|
| Detect source and retain its meaning | Select synthetic source bytes → verify decoded boundaries, original offsets, provenance and unsupported fields | Passed in the parser tests. Includes repeated-hour offsets, padded CSV/XLSX samples, typed Excel dates and durations, binary byte order, ZIP integrity/expansion, explicit graph styles, ambiguous tables and owner-bearing JSON. No vendor account or private diary was used. |
| Confirm only the intended owner | More → Data & devices → import ZIP → choose the other person → review → confirm | Passed at 360 × 720 with 150% text and 1120 × 720. Confirmation required a person and preview; the current other diary remained unchanged. The native picker was substituted with actual synthetic bytes. A separate SQLite test proved a new same-name profile is created only on confirmation. |
| Check and correct the saved entry | Switch to the destination → History → open the entry → inspect source rating → correct the note | Passed at both widget sizes; the original end and source details survived the edit. Flutter widget/SQLite evidence on Windows, not native assistive-technology evidence. |
| Preserve conflict, replay and deletion guarantees | Edit locally, reimport the same source, then import a changed stable-ID record; retry after deletion | Passed in the SQLite tests. Exact replay made no change; the amendment was kept as a competing revision; replay did not reopen a deletion. |
| Recover without partial writes | Preview, then force a pre-commit failure → read live rows and recovery → retry | Passed in SQLite. Neither a live entry nor a new recovery copy survived the forced failure. Existing M8 stale-state and cancellation regressions also passed. Physical process interruption during a native import was not exercised. |
| Reject unsafe graph headers and bound gap payloads | Parse synthetic full-day, variant and shaded graph headers in both orientations, malformed/gapped/decreasing headers including malformed shaded cells, Sleepmeter and Sleep as Android gap limits, and near-8 MiB UTF-8 notes with bounded gaps | Passed in focused tests. Full-day, variant and upstream-style shaded headers in both orientations preserve all bands through the next midnight while genuine status legend swatches remain excluded; malformed, non-contiguous or non-increasing headers throw one fixed `FormatException` without source text; the context-dependent `11-midnight` alias receives that same refusal; 513 gaps per record and 21×500 gaps per file throw `SleepImportLimitException`; 512 gaps per record remain accepted; near-8 MiB notes preview without gaps, then 500 bounded gaps make `SleepImport.preview` throw `ReviewRequired` before staging with no live writes or recovery entry. |

## Verification

Windows 11 build 22631, Flutter 3.50.3 / Dart 3.14.3, using the existing worktree-local dependency cache and no package fetch. Flutter was invoked as `C:\src\flutter\bin\flutter.bat` and Dart as `C:\src\flutter\bin\dart.bat` because they are not on `PATH`. `CIRCALOG_PAIRING_DLL` was unset for the full-suite run.

| Command | Result |
|---|---|
| `flutter test --no-pub --reporter expanded test/data/sleep_import_workbook_test.dart test/data/sleep_import_formats_test.dart test/data/sleep_import_test.dart test/features/more/data_screen_test.dart test/data/import_test.dart` | Exit 0, 86 passed. |
| `flutter analyze --no-pub` | Exit 0, no issues. |
| `dart tool/check_decisions.dart` | Exit 0, both existing M0 checks passed. |
| `flutter test --no-pub --reporter expanded` | Exit 1, 427 passed and 4 failed (431 total). The four failures are the documented missing `CIRCALOG_PAIRING_DLL` prerequisite: `native_pairing_test.dart` “native XX exchange, reconnect, lost receipt and protected custody”; `socket_pairing_test.dart` “native Noise exchange over loopback TCP survives lost receipt and reconnect”; `socket_pairing_test.dart` “production runtime reconnect resumes saved approval, retries lost ack and clears vault”; `pairing_test.dart` “Android Keystore vault clear invokes platform custody and surfaces failures”. Each reported that `CIRCALOG_PAIRING_DLL` must name the built native pairing library. This is not a full-suite pass. |

## Known defects and limits

No unresolved product failures in the executed checks; the four full-suite failures remain the documented missing native pairing DLL prerequisite and require `CIRCALOG_PAIRING_DLL` for a full pass. The upstream sample’s `11-midnight` alias remains a documented safe refusal because the pinned parser strips the suffix and reaches 23:00 only through its sequence wrap after `10pm`. Supported source families and unimplemented heuristic variants are listed in the [decision record](../../decisions/0015-sleep-diary-import.md). Large raw arrays are retained in the entry’s source data; the editor summarizes their size rather than plotting a hypnogram. Vendor tags and ratings are source details and do not become app-wide tags or diary questions. When no stable source ID exists, corrected vendor exports can result in a separate entry; identity is never guessed from timestamp overlap.

## Open verification

The receiving lead should independently review the targeted fixes in `04e50f469323e82f452289187267935e5c8cc039` (graph clock/header validation, shaded-header/legend handling and interruption limits/budget) along with parsing and revision identity. Native file dialogs, OS-level accessibility, and device runs on Android, iOS, Windows, macOS and Linux were not part of this bounded run. Review those with synthetic files as listed in [TODO.md](../../../TODO.md#sleep-diary-import-verification); do not treat the widget or in-process tests as native proof. The user’s requested target is a local branch candidate; integration and later version authorization belong to the lead.
