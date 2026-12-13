# Decision 0002: authenticated peer transport

**Status:** recorded gate; Deferred; no package acquired in M0.

## Decision

Deferred. No transport candidate can be shown at M0 to satisfy every criterion: M0 authorizes no package acquisition, no package inspection and no audit of a peer transport implementation. Portable files remain the only exchange path until a candidate passes the complete gate and a later task is explicitly authorized. Pairing work stops at its task boundary while this record says Deferred.

## Candidates

- Platform TLS 1.3 with pinned certificates and a reviewed certificate and identity flow, using platform TLS primitives rather than custom cryptography. It still needs a documented threat model, a maintained implementation and Android and Windows support.
- A reviewed Noise handshake implementation, for example a maintained package with a published protocol description and audit status. It needs the same threat model and platform review.
- A relay or account-based service: rejected because the approved first version forbids an account or cloud dependency.
- Portable files: the required fallback and the only first-version exchange path while this gate is Deferred.

## Criteria

- a maintained implementation;
- TLS 1.3 with pinned certificates or a reviewed Noise handshake;
- Android and Windows support;
- no custom cryptographic primitive in application code;
- no account or cloud dependency;
- a documented threat model.

## Evidence

The design requires direct encrypted pairing only while both apps are open on the same local network, and it forbids custom cryptography. No transport package, protocol audit or threat model is present in the repository. M0 did not acquire a package or inspect package metadata, so no candidate is verified as maintained, platform-compatible or correctly implementing a reviewed handshake. Recording a choice without that evidence would fabricate a result. The Deferred verdict is therefore the only evidence-based outcome at this gate. M9 task 9.1 already defines the stop: if the gate is Deferred, that task stops before adding a package and reports the deferral.

## Fallback

Portable files with the scoped export and staged import defined for M8. They are not a substitute for authenticated pairing and must not be described as one.

## Stop condition

Stop any pairing work before adding a transport dependency while this record says Deferred. Reopen only when a candidate has a published threat model, a maintained implementation, platform support and a review that finds no custom primitive; then record the exact version pin and obtain explicit authorization. No account or cloud relay may be introduced under this gate.

### Follow-up recorded after the independent review

- Owner: Circalog lead.
- Decision point: before M8 exchange work and before M9 task 9.1.
- Required: survey specific maintained TLS 1.3 with pinned certificates and reviewed Noise implementations from public documentation, without acquisition, and record maintenance, license, Android and Windows support, no-account or cloud dependency and threat-model evidence for each candidate.
- Authorization: obtain explicit user authorization for acquisition and inspection of the exact pinned version before adding any package.
- Status change: change this record from Deferred to Chosen only when the survey and authorization are complete; until then it remains Deferred.
- If no candidate passes: the user must explicitly accept removing direct pairing from the first version, or M9 is deferred.
