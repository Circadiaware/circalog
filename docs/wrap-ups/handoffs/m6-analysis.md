# M6 — Wake views and analysis

**Verdict, 2026-12-15:** corrective candidate `b9411f0b3f3741aeb113790972424c814f39d486` (0.24.7+16) is ready for independent re-review on `milestone/m6-analysis`. The lead owns the review and integration decision. This handoff records branch evidence only. Keep the superseded evidence history local.

The [journey and failure matrix, version record and verification limits](../../decisions/0008-m6-evidence.md) cover the six review areas. The [approved M6 plan](../../superpowers/plans/2026-12-13-circalog.md#m6-wake-views-and-analysis) and [core values](../../../CORE_VALUES.md) define the scope. The key check is Log → Graphs → filter → Analysis → compare wakes → edit a contributing start → return and reopen. Both native runners showed the corrected duration, preserved the end and retained the other sleep. The populated phone test verifies direct access with doubled text.

## Confirmed defects

- **Current M6 product:** none outstanding from the reviewed cases. Reopen if independent checks disagree with the matrix, including the graph window, link visibility, staged wake or plotted time coordinates.
- **Historical evidence:** the superseded local file contained private diagnostics. The current record is sanitized; the history is not. Any future publication needs a separate history and privacy decision before sharing.
- **Deferred test maintenance, low priority:** two pre-existing seed tests close their stores but omit removal of their unique temporary databases. Both verified disposable leftovers were removed after this run. At the next fixture-maintenance pass, register teardown after closing both stores and check that the focused run leaves no scratch.

## Open unknowns

- **Required for integration:** independent review of the corrected candidate is pending with the lead. Compare real rendered geometry, the populated phone path and stored data against the matrix. Do not reuse the original review’s failing-state assertions as acceptance criteria.
- **Deferred native checks:** see [project TODO](../../../TODO.md#m6-native-verification). The integration binding cannot establish OS-level accessibility, real rotation or the experience on other native targets. Revisit with a short populated entry and correction run per available target before making those claims.
- Ambient measurements and resolving conflicting revisions remain separate M7 and M9 work. The current views distinguish an absent light reading from zero and exclude disputed records from settled statistics.
