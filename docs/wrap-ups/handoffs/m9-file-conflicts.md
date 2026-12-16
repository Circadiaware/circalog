# M9 — Resolving competing diary changes by file

**Verdict, 2026-12-15:** Independent re-review closed both findings. The lead accepted the **file portions only** of 9.3 and 9.4 (R22/R23) on `milestone/m9-pairing` at `71daa9bca83e2362ae070e4f6e13e15afafc3202`. The tested application is `0a209772f15f5371811efb8a541ebb1f61db59b7` (schema 13, build 0.34.1+26). Only integration test navigation changed in `38134788c094b9438bcc191425ceb66175cb1714`, followed by documentation at the reviewed revision. Direct pairing, integration and full M9 acceptance remain open.

The [journey and failure matrix](../../decisions/0011-m9-evidence.md#file-journeys-and-representative-failures) records F1–F10 and the verification commands. All 338 Flutter tests passed. Windows and Android each passed nine app journeys with synthetic diaries. The deleting diary previewed the kept edit as one update and zero conflicts, could cancel, then converged on the same entry and both parents. A failed draft write retained the typed time through Keep editing; explicit discard reopened the saved draft and the intervening note. Widget checks covered all four exits and both successful and refused retry. Friday’s correction kept its end and interruption, settled once and replayed without replacing recovery. The returned question deletion named the prompt and retained the answer.

## Confirmed defects

None identified as still open in F1–F10 after [independent re-review](../../decisions/0011-m9-evidence.md#independent-review-corrections). Reopen the affected row on any wrong owner, lost value, silent revival, duplicate, hidden branch, draft disclosure or false success.

## Open unknowns

- **Native access and platform coverage, deferred.** The chooser was substituted and native semantics disabled in the integration harness per [decision 0006](../../decisions/0006-m4-evidence.md). Selection, cancellation, provider failures and screen-reader access can differ on real platforms. Run the [native checks](../../../TODO.md#m9-file-conflict-verification) with isolated destinations and supported hosts before making those claims. Allow one save, open, cancel and failed readback per target and one comparison with assistive access. The emulator used an offline database library override. Stock Android packaging needs a separate build when its approved input is available.
- **Interruption and device time, deferred.** The tests inject a pre-commit failure and clock transitions. Real process death, storage exhaustion and changing the system time zone during review remain unmeasured. Use one isolated recovery/reopen case per failure and a repeated-hour draft with changed zone rules before claiming these behaviors. Revisit promptly if a device loses a draft or an occurrence is applied without confirmation.

## First pairing requirement and open gate

First pairing requires **QR or a reviewed short verification code**, with mutual verification before sharing. Long codes and manual full-fingerprint comparison do not meet the requirement. [Decision 0002](../../decisions/0002-peer-transport.md) records the reviewed QR route as **Chosen** for conditional local implementation. Additional dependencies and the isolated two-app network proof require separate authorization. Users can still transfer files and explicitly map the receiving diary; that fallback does not complete R21 or M9.

**Existing Windows SDK check, limited to known identities.** Two endpoints in one process checked each other’s preassigned test identities. They exchanged two synthetic markers with the expected identities and none when the client identity was missing or either pin differed. Both endpoints requested a TLS 1.3 minimum. The negotiated version and rejection of a TLS 1.2-only peer were not independently verified. This check did not establish first-use verification, exchange between independent devices, protected key storage, revocation or paired sync with durable acknowledgement.
