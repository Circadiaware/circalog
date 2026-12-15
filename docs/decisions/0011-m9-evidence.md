# Decision 0011: M9 file conflict review

Scope: [9.3 and 9.4](../superpowers/plans/2026-12-13-circalog.md#task-93-apply-one-revision-aware-merge-rule-to-files-and-pairing), file route only. [Direct pairing is Deferred](0002-peer-transport.md). This record gives no credit for enrollment, acknowledgement, revocation, a two-device network session or milestone integration.

## What survives a file exchange

Schema 13 adds an optional second parent to entry and definition revisions. Older files (11 and 12) can still be read; older applications will need an update to open a new file. A file must contain the referenced parents, all for the same record, with no cycle. Independent roots can coexist; when the earlier value cannot be established, compare instead of guessing. Neither the order of the file nor a device clock chooses the result.

Review consumes the two displayed revisions in a transaction. The new revision carries the chosen data and both links; later edits can advance either diary through either parent. Both histories remain in scope. An additional independent edit stays open. Statistics use the same unresolved entry tips as the comparison. A remote restore cannot silently make a locally deleted entry visible. Changing a shared definition for other diaries requires review. Explicitly keeping a deleted question retains its answered cells with the archived prompt outside the live editor.

Time drafts are stored only in the local diary, apart from the portable tables, linked to the competing revision. A newer edit on that branch carries the draft forward for another comparison. Ambiguous draft combinations require local review before import. Resolving removes that draft; resetting the owner cascades through their history. A changed diary invalidates an outstanding comparison.
