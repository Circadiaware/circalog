# Sleep source import implementation plan

> **For agentic workers:** Use `executing-plans` for inline execution and `test-driven-development` for each product change. Independent review is the receiving lead’s responsibility.

**Goal:** Import the pinned upstream diary formats through a local, reviewed transfer to the explicitly selected Circalog diary.

**Architecture:** Bounded Dart readers emit normalized session records plus source details and diagnostics. An isolated SQLite snapshot reuses the established M8 import transaction, conflicts, and recovery workflow.

**Tech stack:** Flutter, Dart, SQLite, existing native file selection channels; already-cached XML and hashing packages.

**Spec:** [Sleep source import design](../specs/2026-12-17-sleep-source-import-design.md).

## Global constraints

Keep 0.48.0+29 unchanged. Do not download dependencies or run platform builds. No network-based device access or original-user fixtures. Preserve timestamps with their source semantics. Keep changes in the dedicated worktree.

## Review focus

- Repeated clock hour: a recording with an epoch and different start/end offsets must retain both offsets.
- Wake duration without positions: the preview and stored entry must not show fictional gaps.
- Archive with oversized or corrupt members: refuse before allocating or applying unbounded records.
- Workbook with unknown style semantics: refuse or disclose the skipped cells; do not infer sleep from colors.
- Retry after an edit or deletion: preserve both versions or ignore an exact replay, never silently replace the live edit.

## Steps

- [x] Write and run failing byte-to-record tests in `test/data/sleep_import_formats_test.dart`; implement `readSleepDiary` in `lib/data/sleep_import/` for the text and binary formats plus bounded ZIP members. Confirm each format using synthetic, hand-checked times.
- [x] Write and run failing workbook fixtures using small synthetic XML workbooks; implement the workbook, table and graph paths. Verify date system, transpose, explicit labels, and missing offsets.
- [x] Write and run failing app and SQLite tests for explicit owner selection, replacement conflicts, replay and rollback; stage via `SleepImport.preview` and reuse M8’s existing preview and transaction in `DataScreen`. Display per-entry source details without exposing private data as shared definitions.
- [x] Check the full Flutter suite and analyzer without fetching packages, record exact commands and limitations, and hand the branch to the lead for independent review. See the [handoff](../../wrap-ups/handoffs/sleep-diary-import.md).
