# M6 — Wake views and analysis

**Verdict, 2026-12-15:** candidate `f9d9dd8164e1704384d330eea446e7e53a8369b8` (0.24.10+17) on `milestone/m6-analysis` is ready for independent re-review. It supersedes `28401fe`, which failed three additional cases after the first six corrections. The lead owns review and integration. Keep the superseded evidence history local.

The [journey and failure matrix, version record and verification limits](../../decisions/0008-m6-evidence.md) cover all nine review areas. The [approved M6 plan](../../superpowers/plans/2026-12-13-circalog.md#m6-wake-views-and-analysis) and [core values](../../../CORE_VALUES.md) define the scope. The key check is Log → Graphs → filter → Analysis → compare wakes → edit a contributing start → return and reopen. Both native runners showed the corrected duration, preserved the end and retained the other sleep. The populated phone test verifies direct access with doubled text.

Eight new tests first failed, then passed with the fixes. A corrected start no longer changes which record supplied the final wake. A filter may remove a contribution, but cannot settle a linked night with a hidden conflict or open branch. Separate sleep spans at the same local time on either side of a rollback occupy distinct rings. The final suite passed 213 tests and three native M6 cases per target.

## Confirmed defects

- **Current M6 product:** none outstanding from the reviewed cases. Reopen if independent checks disagree with the matrix, including the graph window, link visibility, staged wake or plotted time coordinates.
- **Historical evidence:** the superseded local file contained private diagnostics. The current record is sanitized; the history is not. Any future publication needs a separate history and privacy decision before sharing.
- **Deferred test maintenance, low priority:** two pre-existing seed tests close their stores but omit removal of their unique temporary databases. Both verified disposable leftovers were removed after this run. At the next fixture-maintenance pass, register teardown after closing both stores and check that the focused run leaves no scratch.

## Open unknowns

- **Required for integration:** independent review of this successor is pending with the lead. Recheck the contributing wake and endpoints after reopening, the visible and hidden branches under tag and date filters, and the painted radii, sweeps and wake marker at the rollback boundary. Use the expected outcomes in the matrix; the previous failure logs establish only the earlier behavior.
- **Deferred native checks:** see [project TODO](../../../TODO.md#m6-native-verification). The integration binding cannot establish OS-level accessibility, real rotation or the experience on other native targets. Revisit with a short populated entry and correction run per available target before making those claims.
- Ambient measurements and resolving conflicting revisions remain separate M7 and M9 work. The current views distinguish an absent light reading from zero and exclude disputed records from settled statistics.
