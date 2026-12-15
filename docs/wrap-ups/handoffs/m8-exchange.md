# M8 — Portable exchange, recovery and local reset

**Verdict, 2026-12-15:** Ready for independent re-review on `milestone/m8-exchange`. The tested successor is `346378661fd4fc052397fe7e64896e38925fbc7f` (0.33.0+24, schema 11), based on `9ff559a12f90d8553b392668714fd39ab4cb0a39`. The lead owns the independent review and any subsequent integration. This is a local branch candidate.

The [journey and failure matrix](../../decisions/0010-m8-evidence.md#journey-and-failure-matrix) records the required cases, observed results and limits. In both app runs, Coffee took one tap to save and no extra action to check. The correction survived reopening and transfer. An existing Sleep stayed open, its light observation kept both clocks, and replay did not restore deleted Coffee. A separate backup survived both local resets. All 283 Flutter tests and five app journeys on each of Windows and Android passed with isolated diaries and real local files. The [successor checks](../../decisions/0010-m8-evidence.md#review-corrections-and-successor-results) distinguish file selection from storage, debug execution from release packaging and the emulator from other targets.

## Confirmed defects

Independent review blocked `e341020` on W2, W3, W4 and W6. The successor keeps one relationship with both independent link receipts, shows an answer edit alongside a question deletion, preserves unanswered questions and reviews shared labels through reset and backup, and converts duration tuples with provenance and unknown tag IDs. Each defect failed before its fix and passed afterward. No remaining failure was observed in those cases. Stop integration on a reproducible disclosure, loss, incorrect owner, duplicate, silent revival or hidden correction.

The Android window-sidecar class lookup warning recurred at startup without interrupting the five journeys. Revisit with a scoped launch log if window handling or startup fails on a target.

## Open unknowns

- **Native chooser and access, high priority before claiming native usability.** The app runs supplied paths. Provider grants, cancellation, focus, errors and readback still need a controlled OS interaction on Windows and Android. Budget one save, cancellation and open per target plus a failed readback. A provider may leave an incomplete new file; no verified status should be shown for it.
- **Other targets and packaging, deferred.** Check actual assistive access, iOS, macOS and Linux on the [listed targets](../../../TODO.md#m8-portable-exchange-verification) when hosts are available. Allow one native build and journey per environment. Verify stock Android packaging separately when its original database library is available. The tested emulator used an offline debug-only input.
- **File scale and source format, deferred.** A large household can exceed the 32 MiB backup or recovery limit. Before changing the bound, use a representative synthetic file and measure memory and responsiveness through preview and apply. Manual conversion covers known fields; automatic parsing needs the missing documented layout and a synthetic fixture before an interoperability test is meaningful.
- **Next milestone boundary.** M8 retains divergent versions for review. Actual pairing, key storage, delivery and two-parent resolution require the separate M9 design gates and tests. Do not infer those results from local key-handle fixtures or a successful file replay.
