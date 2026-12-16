# Decision 0002: authenticated peer transport

**Status:** Chosen · 2026-12-16 · conditional local implementation; device proof and release remain open.

## Decision

Chosen for local implementation in [task 9.1](../superpowers/plans/2026-12-13-circalog.md#task-91-record-the-transport-gate-and-add-pairing-schema): standard `Noise_XX_25519_ChaChaPoly_BLAKE2s` with Snow 0.10.3, binary QR encoding with Dart `qr` 4.0.1 and `meta` 1.19.0, and ZXing Core 3.5.4 compiled from unchanged [publisher source](https://github.com/zxing/zxing/tree/f651b0a0375676e47144f73397dddff8868b0e4c/core/src/main/java). The first-use route is QR; no reviewed short code was selected. Manual entry or comparison of long codes or full fingerprints does not qualify.

## Candidates

- Pinned TLS 1.3: Dart 3.14.3 in Flutter 3.50.3; compare native Android and Windows providers and Rustls 0.23.49.
- Noise: compare Snow 0.10.3, `noise_protocol_framework` 1.2.0 and `torann` 0.3.2 against the reviewed XX pattern. Pattern analysis is not implementation review.
- A relay or account-based service: rejected because the approved first version forbids an account or cloud dependency.
- Portable files: the required fallback when direct pairing cannot be safely used.

## Criteria

- a maintained implementation;
- TLS 1.3 with pinned certificates or a reviewed Noise handshake;
- Android and Windows support;
- no custom cryptographic primitive in application code;
- no account or cloud dependency;
- a documented threat model.

## Evidence

### Independent source review and approval · 2026-12-16

The exact-source review passed for conditional local implementation. Snow 0.10.3 (crate SHA-256 `9cdc2f454d9ede9afabf52b058a4b871c856df58efb1ffa8ea1e67e32c40c42f`) uses `default-features = false` and only `std`, `default-resolver`, `use-curve25519`, `use-chacha20poly1305`, `use-blake2` and `use-getrandom`. The review covered 29 Rust archives for the target configuration; resolver metadata alone is not acquisition approval. Dart `qr` 4.0.1 (archive SHA-256 `f9461594b257c2ec882159fb8100db28408f6aacdba5b21f109708bce2e482b6`) uses the existing pinned `meta` 1.19.0. The approved ZXing source is commit `f651b0a0375676e47144f73397dddff8868b0e4c`: 239 Java files, parent and Core POMs, LICENSE and NOTICE, with no Maven artifact or build plugins. Preserve all upstream notices and attributions. These are reviewed source pins, not proof of formal audit, runtime compatibility, signed provenance or distribution clearance.

The user approved the reviewed dependencies and specifically approved compiling the exact ZXing publisher source after the independent pass. The local approval does not authorize pin changes, additional inputs, a Maven build or distribution. Windows x64 MSVC and Android x86_64/arm64 native builds and protected storage still require direct verification; the prior TLS experiment below does not establish any of these results.

### Public survey · 2026-12-15

The independent-review follow-up below was due before M8. No earlier completed survey was demonstrated in this record's history through `ed186ec` or the [M8 evidence](0010-m8-evidence.md). This late survey precedes 9.1. Dates indicate release activity, not a maintenance guarantee. No candidate package, source, binary or new dependency graph was acquired. The documented handshakes need no account, relay or cloud; network behavior and implementation review coverage beyond the cited material remain unverified.

### TLS 1.3 with a pin for each peer

[RFC 9846](https://www.rfc-editor.org/rfc/rfc9846.html#appendix-F.1) (July 2026, supersedes 8446; Status and F.1) describes a publicly reviewed key exchange against an active network attacker. Client authentication is optional and detailed certificate validation is outside TLS ([§4.5.1.3](https://www.rfc-editor.org/rfc/rfc9846.html#section-4.5.1.3)). Require both identities, independently verified pins and no early diary data ([C.5](https://www.rfc-editor.org/rfc/rfc9846.html#appendix-C.5), [F.5](https://www.rfc-editor.org/rfc/rfc9846.html#appendix-F.5)). This does not certify any build or enrollment procedure.

- **Existing SDK — first proof.** [Flutter 3.50.3](https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json) (2026-12-10, `current_release.stable` → `493b58a7f9`) bundles [Dart 3.14.3](https://storage.googleapis.com/dart-archive/channels/stable/release/3.14.3/VERSION) (2026-12-08), matching [0000](0000-baseline.md). Track [stable security updates](https://docs.flutter.dev/security) and recheck pins and behavior on upgrades. No new package for sockets. [Minimum TLS](https://api.dart.dev/stable/3.14.3/dart-io/SecurityContext/minimumTlsProtocolVersion.html) defaults to 1.2; require [1.3](https://api.dart.dev/stable/3.14.3/dart-io/TlsProtocolVersion-class.html) at both ends. [Bind](https://api.dart.dev/stable/3.14.3/dart-io/SecureServerSocket/bind.html) can require a client certificate. Compare the [actual peer certificate](https://api.dart.dev/stable/3.14.3/dart-io/SecureSocket/peerCertificate.html) in [DER](https://api.dart.dev/stable/3.14.3/dart-io/X509Certificate-class.html) with the approved pin on every connection. [Connect](https://api.dart.dev/stable/3.14.3/dart-io/SecureSocket/connect.html) documents `onBadCertificate` for unverifiable certificates; that callback alone misses valid but unintended peers.
- **Identity gap.** [SecurityContext](https://api.dart.dev/stable/3.14.3/dart-io/SecurityContext-class.html) imports credentials; these APIs do not document issuance or signing via non-exportable handles. On iOS [private keys](https://api.dart.dev/stable/3.14.3/dart-io/SecurityContext/usePrivateKey.html) require PKCS12 with chain, [trust import](https://api.dart.dev/stable/3.14.3/dart-io/SecurityContext/setTrustedCertificates.html) takes one DER certificate and [client authority advertisement](https://api.dart.dev/stable/3.14.3/dart-io/SecurityContext/setClientAuthorities.html) is unsupported. Mutual pinning, certificate naming across address changes and exact SDK/provider review remain unverified.
- **OS providers.** [Android SSLSocket](https://developer.android.com/reference/javax/net/ssl/SSLSocket) (protocol table, `setNeedClientAuth`) supports 1.3 from API 29, excluding M8's API 28 guest. [Schannel](https://learn.microsoft.com/en-us/windows/win32/secauthn/protocols-in-tls-ssl--schannel-) requires Windows 11 on desktop; the [server must validate the client](https://learn.microsoft.com/en-us/windows/win32/secauthn/performing-authentication-using-schannel). These floors do not establish Dart's limits. [Android key generation](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec) and [Windows self-signing](https://learn.microsoft.com/en-us/windows/win32/api/wincrypt/nf-wincrypt-certcreateselfsigncertificate) offer native building blocks, not reviewed enrollment. OS servicing, provider revisions, trust adapters and Apple/Linux equivalents need separate verification; no OS library redistribution proposed.
- **Rustls [0.23.49](https://crates.io/api/v1/crates/rustls/0.23.49)** (2026-12-11). [Configuration](https://docs.rs/rustls/0.23.49/rustls/struct.ConfigBuilder.html) can restrict TLS to 1.3; [peer certificates](https://docs.rs/rustls/0.23.49/rustls/struct.CommonState.html#method.peer_certificates) allow an additional pin check. The [default verifier](https://docs.rs/rustls/0.23.49/rustls/manual/_04_features/index.html) (Non-features) does not support one certificate acting as both CA and endpoint. [Cure53, 2020, p. 3, WP1–2](https://raw.githubusercontent.com/rustls/rustls/v/0.23.49/audit/TLS-01-report.pdf) reviewed then-current Rustls and related libraries, not this release, its default AWS-LC provider or our certificate flow. New [dependencies](https://crates.io/api/v1/crates/rustls/0.23.49/dependencies) include `rustls-webpki` and by default `aws-lc-rs` with [native build requirements and target tables](https://aws.github.io/aws-lc-rs/platform_support.html) covering all five OS families; Android x64 lists build, not tests.

### Noise

[Revision 34 §§7.5, 7.7, 11.2](https://noiseprotocol.org/noise_rev34.html#interactive-handshake-patterns-fundamental) describes XX exchanging both static keys, weaker early payloads and [channel binding](https://noiseprotocol.org/noise_rev34.html#channel-binding). [Noise Explorer's symbolic analysis](https://noiseexplorer.com/) of [XX messages A–E](https://noiseexplorer.com/patterns/XX/) assumes key security and distinguishes handshake from transport guarantees. It does not bind a key to the intended person or review these libraries.

- **Snow [0.10.3](https://crates.io/api/v1/crates/snow/0.10.3)** (2026-12-01, Rust 1.87). [Warning, Specification and Crypto](https://docs.rs/crate/snow/0.10.3): revision 34, explicitly no formal audit. [HandshakeState](https://docs.rs/snow/0.10.3/snow/struct.HandshakeState.html) exposes remote static key and handshake hash. New [provider dependencies](https://crates.io/api/v1/crates/snow/0.10.3/dependencies) include Curve25519, ChaCha20-Poly1305 and randomness with defaults. [Rust targets](https://doc.rust-lang.org/rustc/platform-support.html) exist for all five; Snow support and minimum OS versions unproven. Both Rust options require a maintained [native bridge](https://docs.flutter.dev/platform-integration/bind-native-code), per-ABI packaging and provider updates.
- **[`noise_protocol_framework` 1.2.0](https://pub.dev/api/packages/noise_protocol_framework/versions/1.2.0)** (2026-03-10; [owner change](https://pub.dev/packages/noise_protocol_framework/versions/1.2.0/changelog), weak maintenance evidence). [Pure Dart, five platform tags](https://pub.dev/packages/noise_protocol_framework/versions/1.2.0), but [constructors](https://pub.dev/documentation/noise_protocol_framework/1.2.0/noise_protocol_framework/NoiseProtocol-class.html) document KNpsk0, NKpsk0 and custom, not reviewed XX. Adds `cryptography`, `elliptic` and `pointycastle`; `convert` and `crypto` are already transitive in [the lock](../../pubspec.lock).
- **[`torann` 0.3.2](https://pub.dev/api/packages/torann/versions/0.3.2)** (2026-11-22): [Flutter plugin](https://pub.dev/packages/torann/versions/0.3.2) adds Kotlin and Swift implementations, Android 33+ and iOS 18+ only. No desktop plugin. Published vector tests are not independent review. Neither Dart option demonstrates reviewed peer verification or a persistent protected identity.

### Shared limits and rights

[Flutter 3.50 targets](https://docs.flutter.dev/reference/supported-platforms) include Android 24–37, iOS 15–27, Windows 10/11, macOS 12–27, Debian 10–13 and Ubuntu 20.04–24.04 LTS. Deployment support is not pairing proof. Check [Android network permission at target 37](https://developer.android.com/privacy-and-security/local-network-permission), [Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) (TN3179, outgoing TCP; iOS 14/macOS 15 onward), [sandboxed macOS release entitlements](https://docs.flutter.dev/platform-integration/macos/building) and actual LAN reachability. [Android Keystore](https://developer.android.com/privacy-and-security/keystore) keys are non-exportable; protecting a separate importable key at rest still exposes bytes in memory. Evaluate [Windows user protection](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata), [Apple Keychain](https://developer.apple.com/documentation/security/keychain-services) and [Linux Secret Service](https://specifications.freedesktop.org/secret-service/latest/description.html) availability and reset behavior. Refuse pairing if protection is unavailable.

[GPLv3](../../LICENSE) §§1, 4–7: [Dart](https://raw.githubusercontent.com/dart-lang/sdk/3.14.3/LICENSE) and [Flutter](https://raw.githubusercontent.com/flutter/flutter/3.50.3/LICENSE) use [compatible three-clause BSD terms](https://www.gnu.org/licenses/license-list.html#ModifiedBSD); retain copyright, conditions and disclaimer in source and binary materials; no endorsement. The [MIT option](https://www.gnu.org/licenses/license-list.html#Expat) for [Rustls](https://raw.githubusercontent.com/rustls/rustls/v/0.23.49/LICENSE-MIT) or [Snow](https://raw.githubusercontent.com/mcginty/snow/v0.10.3/LICENSE-MIT) and MIT texts for [the Dart library](https://pub.dev/packages/noise_protocol_framework/versions/1.2.0/license) and [plugin](https://pub.dev/packages/torann/versions/0.3.2/license) appear compatible; retain full notices. Private evaluation is not distribution clearance. Before bundling, check exact transitive, engine, provider and native notices, licenses and corresponding source obligations; no blanket system-library exemption.

### Trust boundary and smallest next proof

Treat discovery, the LAN and remote claims as untrusted. Assume uncompromised endpoints and independent physical or assistive observation. Generate fresh ephemeral keys through Snow and send no diary or trust assertion in the handshake. Freeze the complete finished handshake hash and the actual learned 32-byte remote static key before entering ordered, bounded transport. On reconnect verify the full learned key against the approved pin; an expected key set before XX is insufficient.

The laptop displays the frozen 32-byte hash as one binary version 3-M QR. The intended phone compares the full binding against its own completed session and presents its fresh local result. The laptop operator independently observes that result on the intended phone against the same unchanged session; both devices explicitly approve before sharing, with owner mapping and scope persisted alongside the pin. A copied QR or a remote scan acknowledgment is insufficient. Cancel on mismatch, expiry, replacement, backgrounding, interruption or disconnect. Use current-user Windows DPAPI or Android Keystore-protected wrapping at rest, with no plaintext fallback. Unpair/reset invalidates sessions and approvals and removes scoped trust and key material; it cannot retract delivered copies. No keys in exports or backups.

**Partial Windows SDK feasibility:** the isolated loopback check used the existing Flutter 3.50.3 / Dart 3.14.3 and [.NET 8.0.4](https://raw.githubusercontent.com/dotnet/runtime/v8.0.4/LICENSE.TXT) synthetic fixtures. Both endpoints in one process checked preassigned identities: two markers passed for matching identities and none for a missing client identity or either mismatched pin. Both endpoints requested a TLS 1.3 minimum; the negotiated version and rejection of a TLS 1.2-only peer were not independently verified. This is not first-use, independent-device, protected key storage, revocation or paired sync evidence.

Next proof: compile and verify the exact binary QR path locally, then close the protected identity, durable receipt, retry, revocation and conflict checks before seeking separate authorization for the Android ↔ Windows app proof on an isolated local network. Local logging must continue offline. Show waiting until each recipient commits and acknowledges; after lost acknowledgement retry without duplication ([design](../superpowers/specs/2026-12-13-circalog-design.md#what-makes-the-design-reliable)).

## Fallback

Portable files with the scoped export and staged import defined for M8. They are not a substitute for authenticated pairing and must not be described as one.

Independently eligible **file portions only**: extend M8's staged conflict preservation (rows 9 and W3) for 9.3 entry/definition ancestry, successor and repeat handling, divergent edits, deletion markers, unknown ancestry comparison and both-parent resolution without clock ordering. For 9.4 compare prior and competing values, choose either or edit, preserve both and the draft on Decide later, mark disputed nights and explain exclusion from settled totals. This does not complete the peer routes or 9.5.

## Stop condition

Stop the affected work on a changed pin, missing prerequisite, extra dependency, or a failure to verify the identity or protect its key. Obtain explicit approval before acquiring or inspecting any additional input. No custom cryptography, account or relay. R21 and M9 remain open until the approved paired route is verified; portable files do not complete M9.

### Historical follow-up recorded after the independent review

- Owner: Circalog lead.
- Decision point: before M8 exchange work and before M9 task 9.1.
- Required: survey specific maintained TLS 1.3 with pinned certificates and reviewed Noise implementations from public documentation, without acquisition, and record maintenance, license, Android and Windows support, no-account or cloud dependency and threat-model evidence for each candidate.
- Authorization: obtain explicit user authorization for acquisition and inspection of the exact pinned version before adding any package.
- Status change: change this record from Deferred to Chosen only when the survey and authorization are complete; until then it remains Deferred.
