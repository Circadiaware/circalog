# M7 — Optional measured light

**Verdict, 2026-12-15:** `milestone/m7-light` is ready for independent review. The tested application commit is `aa0cbaf49fea98bb3a6cb38c330a3bbea8bbc5af` (0.27.1+19, schema 8), based on `f30a3ff56c7875e5c0bd9008c4ab2d1cd520a426`. This is a local branch candidate. The lead owns the independent review and any subsequent integration.

The [journey and failure matrix](../../decisions/0009-m7-evidence.md) records the [approved tasks](../../superpowers/plans/2026-12-13-circalog.md#m7-optional-measured-light), commands, version arithmetic and capability limits. The core check is Log → read confirmation → correct Start → reopen in History. One Coffee tap needs no separate action to check the save. Sleep takes one tap to start and one to end after reopening. The controlled overnight case kept the 23:10 sample and 07:10 end when Start moved to 23:00. Both native runners passed the light and analysis journeys. The emulator returned a positive virtual measurement; the desktop reported unavailable with no lux value.

## Confirmed defects

- **Current product:** none outstanding in the required cases. The chart previously denied that readings existed even when a session had a measured zero. The regression in `test/features/analysis/views_test.dart` now checks both the duration-only axes and the route to the original 0 lx entry. Reopen if another view treats missing as zero or changes the observation after correction.
- **Deferred test maintenance, low priority:** the two existing empty database leftovers described in the [M6 handoff](m6-analysis.md#confirmed-defects) recurred in the full suite. After writer exit their empty synthetic contents were verified and removed. The next fixture-maintenance pass should check teardown at the source.

## Open unknowns

- **Required before integration:** independent review against the pinned base. Check attribution when two taps complete out of order or a person changes, retry after a lost acknowledgement, migration rollback, cancellation on opt-out or backgrounding and the different meanings of sampled, received and unavailable. Return a failing case against this candidate if any invariant does not hold.
- **Deferred, high priority before claiming physical measurements:** verify changes in actual illumination on an authorized phone and a sensor-equipped desktop. Budget one short start/end and correction run per device. The virtual callback establishes neither calibration nor physical response.
- **Deferred platform and packaging checks:** follow the [native checklist](../../../TODO.md#m7-measured-light-verification) when the named tools, targets and pinned inputs are available. Budget one build and focused run per target first. The Linux service path is source-only; the Apple targets have no native light adapter in this candidate. Manual logging remains available. Check native accessibility separately before making assistive-technology claims.
