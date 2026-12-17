# Sleep diary importer handoff

## Verdict

Local implementation candidate for independent review. The verified implementation is `051081634019d6857e71d9395d96f24cd82b5a6c` (tree `295fae687cccdb9834256b501f39cb7c01236ff0`) on `feat/diary-source-import`, based on public `9c630165ec0799e9a084a80b8a2a121414650b74`. `pubspec.yaml` still reports `0.48.0+29`; SQLite schema and portable snapshot version are unchanged. The [format coverage and licensing decision](../../decisions/0015-sleep-diary-import.md) describes the exact upstream pin, nine source families, mapping policy and format boundaries.

## Journey and failure evidence

| Requirement | Start → action → expected outcome | Observation and limit |
|---|---|---|
| Detect source and retain its meaning | Select synthetic source bytes → verify decoded boundaries, original offsets, provenance and unsupported fields | Passed in the parser tests. Includes repeated-hour offsets, padded CSV/XLSX samples, typed Excel dates and durations, binary byte order, ZIP integrity/expansion, explicit graph styles, ambiguous tables and owner-bearing JSON. No vendor account or private diary was used. |
| Confirm only the intended owner | More → Data & devices → import ZIP → choose the other person → review → confirm | Passed at 360 × 720 with 150% text and 1120 × 720. Confirmation required a person and preview; the current other diary remained unchanged. The native picker was substituted with actual synthetic bytes. A separate SQLite test proved a new same-name profile is created only on confirmation. |
| Check and correct the saved entry | Switch to the destination → History → open the entry → inspect source rating → correct the note | Passed at both widget sizes; the original end and source details survived the edit. Flutter widget/SQLite evidence on Windows, not native assistive-technology evidence. |
| Preserve conflict, replay and deletion guarantees | Edit locally, reimport the same source, then import a changed stable-ID record; retry after deletion | Passed in the SQLite tests. Exact replay made no change; the amendment was kept as a competing revision; replay did not reopen a deletion. |
| Recover without partial writes | Preview, then force a pre-commit failure → read live rows and recovery → retry | Passed in SQLite. Neither a live entry nor a new recovery copy survived the forced failure. Existing M8 stale-state and cancellation regressions also passed. Physical process interruption during a native import was not exercised. |

## Verification

Windows 11 build 22631, Flutter 3.50.3 / Dart 3.14.3. The full suite used the unchanged retained native pairing library (`SHA-256 f1735d3d0134b7d85e9626559636d09eddf1579b9e58e2d3d4c37ed100378f02`). Dependency resolution ran in a worktree-local cache copied from existing local packages; no packages were fetched.

| Command | Result |
|---|---|
| `flutter pub get --offline` | Exit 0 after populating the private cache; promoted locked `crypto`, resolved cached `xml` and `petitparser`. |
| `flutter test --no-pub --reporter expanded test/data/sleep_import_formats_test.dart test/data/sleep_import_workbook_test.dart test/data/sleep_import_test.dart test/features/more/data_screen_test.dart test/data/import_test.dart` | Exit 0, 74 passed. |
| `flutter analyze --no-pub` | Exit 0, no issues. |
| `flutter test --no-pub --reporter expanded` | Exit 0, 419 passed. |
| `dart tool/check_decisions.dart` | Exit 0, both existing M0 checks passed. |

## Known defects and limits

No unresolved failures in the executed checks. Supported source families and unimplemented heuristic variants are listed in the [decision record](../../decisions/0015-sleep-diary-import.md). Large raw arrays are retained in the entry’s source data; the editor summarizes their size rather than plotting a hypnogram. Vendor tags and ratings are source details and do not become app-wide tags or diary questions. When no stable source ID exists, corrected vendor exports can result in a separate entry; identity is never guessed from timestamp overlap.

## Open verification

The receiving lead should independently review parsing and revision identity first. Native file dialogs, OS-level accessibility, and device runs on Android, iOS, Windows, macOS and Linux were not part of this bounded run. Review those with synthetic files as listed in [TODO.md](../../../TODO.md#sleep-diary-import-verification); do not treat the widget or in-process tests as native proof. The user’s requested target is a local branch candidate; integration and later version authorization belong to the lead.
