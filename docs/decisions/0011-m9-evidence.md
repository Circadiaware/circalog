# Decision 0011: M9 file conflict review

Scope: [9.3 and 9.4](../superpowers/plans/2026-12-13-circalog.md#task-93-apply-one-revision-aware-merge-rule-to-files-and-pairing), file route only. [Direct pairing is Deferred](0002-peer-transport.md). This record gives no credit for enrollment, acknowledgement, revocation, a two-device network session or milestone integration.

## What survives a file exchange

Schema 13 adds an optional second parent to entry and definition revisions. Older files (11 and 12) can still be read; older applications will need an update to open a new file. A file must contain the referenced parents, all for the same record, with no cycle. Independent roots can coexist; when the earlier value cannot be established, compare instead of guessing. Neither the order of the file nor a device clock chooses the result.

Review consumes the two displayed revisions in a transaction. The new revision carries the chosen data and both links; later edits can advance either diary through either parent. Both histories remain in scope. An additional independent edit stays open. Statistics use the same unresolved entry tips as the comparison. A remote restore cannot silently make a locally deleted entry visible. Changing a shared definition for other diaries requires review. Explicitly keeping a deleted question retains its answered cells with the archived prompt outside the live editor.

Time drafts are stored only in the local diary, apart from the portable tables, linked to the competing revision. A newer edit on that branch carries the draft forward for another comparison. Ambiguous draft combinations require local review before import. Resolving removes that draft; resetting the owner cascades through their history. A changed diary invalidates an outstanding comparison.

## Compare a disputed night

Open **More → Data & devices → Review conflicts** and choose the person and entry. History marks the disputed entry; Graphs → Analysis explains its exclusion. Compare the previous start, both alternatives and their own ends, interruptions, notes and answers. The file identifies the two sides as **This device** and **File**. Only show device names when actually known. A deleted version is identified as a deletion. Changing a shared definition requires confirming the scope before choosing either side.

Choose either version or **Enter another time**. The editor identifies which version supplies the remaining details and shows the fixed end, retained gaps and any outside the new interval. Use a full local date and time to cross midnight. A skipped clock time is invalid. If the time happens twice, select the occurrence; the draft remembers the instant and only reuses it if it is still a match. **Decide later**, Back or Escape leaves both versions intact. A saved draft reappears when the comparison is reopened. Confirming a choice makes the entry eligible for settled analysis once all branches are resolved. Send a new scoped backup to return the decision.
