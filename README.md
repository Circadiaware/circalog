<p align="center">
  <a href="https://github.com/Circadiaware/circalog/releases/latest">
    <img src="https://img.shields.io/badge/Download-Latest%20Release-2ea44f?style=for-the-badge&logo=github&logoColor=white" alt="Download the latest Circalog release">
  </a>
</p>

<p align="center">
  <img src="docs/circalog-logo.svg" width="96" alt="Circalog logo">
</p>

<h1 align="center">Circalog</h1>

<p align="center"><strong>One tap now. A diary you can correct later.</strong></p>

<p align="center">A local-first diary for effortless circadian and periodic event logging.</p>

<p align="center">
  <a href="https://github.com/Circadiaware/circalog/releases/latest">Download the latest release</a>
  ·
  <a href="docs/superpowers/specs/2026-12-13-circalog-design.md">Design</a>
  ·
  <a href="docs/circalog-format-spec.md">Format specification</a>
  ·
  <a href="#license">License</a>
</p>

## Overview

Circalog is a Flutter and Dart application for recording daily and periodic events without friction. Tap **Log coffee** to save a point event, tap **Start sleep** to record an open interval, and close the app knowing that the start was saved durably on the device. When the day changes or something was logged late, correct the entry from Log, History, or the Graph without silently moving the other endpoint.

The design is deliberately local-first: also working without an account, telemetry, cloud service, background recorder, online AI service, or network connection. Records live in a local SQLite database, portable snapshot files and conflict-aware import/export preserve ownership of the diary, and optional direct pairing between two apps on the same local network transports encrypted snapshots without a relay. Optional ambient-light capture records a separate observation when a supported sensor is present; a missing reading is never treated as zero.

Circalog is a self-tracking and diary tool, not a medical device or a diagnostic service. It can be used for personal sleep, light, medication, symptom, or routine tracking and for structured self-study, while keeping observations distinct from estimates.

## Features

- **Effortless capture:** One-tap Coffee logging and one-tap Sleep start/end, including ending an open interval after restarting the app. Active tiles show elapsed time and next actions, offline retries preserve the original tap time, and Undo is configurable with an explicit difference preview when an entry changed. Optional save haptics fire once only after a durable local commit on platforms that provide a haptic capability.
- **Rich event types:** Point and interval event types with pins, stages, interruptions, unknown-duration gaps, overlapping activities, labels, colours, and custom ordering. Configure sleep stages, interruptions, and explicit session links without filling the gap between linked sessions. Day milestones render as whole-day bands or flags.
- **Corrections and history:** Log long-press duplicates Edit on saved entries and receipts. The shared editor offers independent dates, times, Now actions, undo/redo, a fixed-end preview for start corrections, and explicit invalid-order and DST-occurrence guards. History supports search, grouping, type/tag/answer filters, recoverable delete, and direct entry editing.
- **Graphs and analysis:** A 24-hour by-date diary graph doubles as an editor with previews, nudges, fit/zoom/pan, saved views, filters, list access, and adjacent-day context. Daily wake-time, sleep-clock, duration, light-session, and tagged comparisons include explicit exclusions for open or disputed entries; statistics show counts, means, medians, and spread without hiding contributing records.
- **Questions, tags, and notes:** Ordered questions for each type can be asked on edit, after start, after end, or at the next start of that type. Entries support searchable alphabetical tags, notes, links, and clearable ratings, Yes/No, or text answers. Save the tap first and mark missing required answers as Incomplete instead of blocking capture.
- **Privacy and control:** Profiles are stored locally with a device-local selected person; switching a profile is not a security lock. Export/import supports scoped SQLite snapshots, CSV analysis output, and previewed legacy conversion. Reset scopes distinguish one participant on this device from a full local reset, with warnings, backup options, and scoped cleanup of records, pending changes, links, and credentials.
- **Conflict-aware exchange:** Revision ancestry and operation receipts allow independent devices to merge compatible changes, ignore repeats, and keep divergent edits or edit-versus-delete conflicts for explicit review. Both versions, the original and unsaved draft remain visible while a decision is pending, and unresolved entries are excluded from settled totals.
- **Optional direct pairing:** Two open apps on the same local network can use a reviewed Noise XX encryption profile, a binary QR binding compared locally in full, explicit dual approval, owner mapping, encrypted snapshot exchange, durable receipt/retry, conflict review, and Unpair. Windows uses current-user DPAPI custody and Android uses Keystore AES-GCM wrapping; no relay, account, or custom cryptography is used.
- **Accessible, responsive UI:** Portrait and landscape layouts, wide multi-pane desktop views, 48 × 48 logical-pixel touch targets, keyboard focus with arrow/Enter/Space/Escape behaviour, visible focus rings, spoken semantic labels with one live-region announcement, Night mode, and reflow at enlarged text scales. Automated checks cover these paths while manual OS screen-reader and hardware-device sessions remain listed as named blockers.
- **Optional ambient light:** A sensor-equipped target may capture a fresh ambient-light observation automatically without delaying the local entry. The reading keeps its own sampling time even if the event is corrected later, and unavailable, stale, denied, or missing states remain distinct from a measured value.

## Download and current release

**[Download the latest release](https://github.com/Circadiaware/circalog/releases/latest)** — release assets, checksums, build types, signing status, and target-specific limitations are listed on the GitHub Release page.

**Current release:** `0.48.0+29` (version `0.48.0`, build `29`).

| Platform / file | Release asset | Notes |
| --- | --- | --- |
| Windows x64 | `Circalog-0.48.0+29-windows-x64.zip` | Portable archive containing the executable, required DLLs, data, README, and LICENSE. Extract the archive and run `circalog.exe`. No installer or administrator setup is required. |
| Android | `Circalog-0.48.0+29-android.apk` | APK built from this repository. The current Android Gradle configuration signs its release build type with debug keys, so the APK is not Play Store production-signed; see the release notes for the exact build type, ABI, and runtime-validation status. |
| Checksums | `SHA256SUMS.txt` | SHA-256 checksums for the release assets. Verify downloaded files before installing. |

Release files are built from the tagged release commit. If a target is not attached to a release, that target was not built for that release; macOS, iOS, and Linux are not buildable on this project's current Windows release host and are listed as unverified rather than promised.

## Supported platforms and honest limitations

| Platform | Current status | Notes and limitations |
| --- | --- | --- |
| Windows x64 | **Validated on Windows for the current candidate** | The full Flutter suite, static analysis, action-count tests, and nine standalone Windows integration entry points (25/25 tests) pass on the validation candidate. The Windows debug runner reports native ambient light as unavailable on the test host and Windows/Linux haptics are capability-unavailable by design. A Windows x64 portable release build is prepared from the release commit. Windows Narrator/UIA, manual OS scaling, and physical hardware checks remain manual blockers rather than claimed passes. |
| Android | **Source and build path present; runtime verification remains a named blocker** | Android contains the Flutter app plus QR scanner, Keystore custody, ambient-light, haptics, file exchange, and Rust pairing native paths. The release workflow produces an APK, but the current validation host had no owned compatible Android emulator/device; Android runtime integration journeys, live camera QR capture, real TalkBack, physical rotation/scaling, and two-process Windows↔Android pairing were not verified in the M10 block. Android release builds use debug signing in `android/app/build.gradle.kts` and are not Play Store-signed. |
| iOS and macOS | **Not built or verified on this host** | Source and platform folders exist, and native Swift haptic channels are present but uncompiled on Windows. Do not treat iOS/macOS support as verified until built and exercised on Apple toolchains and hardware. |
| Linux (GNOME/KDE X11 and Wayland) | **Not built or verified on this host** | The Linux runner folder exists, but no Linux desktop build or runtime validation was performed on the Windows host. |
| Web | **Not provided** | This repository does not ship a web target. |

Additional named blockers and limits from the current validation matrix:

- Android integration/APK runtime, real Android sensor/TalkBack journeys, and live two-process pairing remain unrun or blocked until an owned compatible Android target and reviewed runtime procedure are available.
- Manual rows V10–V13 remain explicit named blockers: physical portrait/landscape rotation, OS-level font scaling, human keyboard ergonomics, and real Android TalkBack/Windows Narrator or UIA sessions are not replaced by automated widget, viewport, text-scale, or integration-binding evidence.
- Physical real-light sensor accuracy and hardware haptic/quiet-mode behaviour remain unverified. The Windows native ambient-light channel reports unavailable on the test host; missing readings are never reported as zero.
- The full Flutter test suite's four native pairing tests require `CIRCALOG_PAIRING_DLL` to point to a compiled pairing DLL. In-process native/socket tests passing with that DLL are not a substitute for a live two-device pairing journey.
- The current candidate remains pre-1.0. Data formats, schemas, and UI details may evolve between releases; keep backups before upgrades and do not rely on this project as a medical device or sole clinical record.

## Getting started

### Use a release build

1. Open the [latest release](https://github.com/Circadiaware/circalog/releases/latest) and download the asset for your platform plus `SHA256SUMS.txt`.
2. Verify the SHA-256 checksum of the downloaded asset against `SHA256SUMS.txt`.
3. On Windows, extract the portable ZIP and run `circalog.exe` from the extracted folder, keeping the DLLs and `data` directory alongside it. On Android, install the APK using your device's normal package installer; the release notes state the exact build type and signing status.
4. Create or select the local person, use the Log tiles to record events, and open History, Graphs, and More to correct entries, configure types/questions, export backups, or manage devices. No account or network connection is required for local logging.

### Bring in a sleep diary

In source builds containing the importer, open **More → Data & devices → Import a sleep diary**. Choose a local file, choose the person whose diary it belongs to, then review and confirm. For Sleep as Android, select the backup ZIP or `sleep-export.csv`. A recording shows the source’s tracking window; only explicitly reported sleep enters sleep totals. Open an imported entry in History to inspect its original source details. The [supported file list and limits](docs/decisions/0015-sleep-diary-import.md#evidence) also cover other wearable and diary sources.

### Development prerequisites

- **Flutter and Dart:** Flutter stable compatible with Dart SDK `^3.14.3` (validated with Flutter 3.50.3 stable and Dart 3.14.3). The app uses Flutter's Material UI package and native platform folders for Windows, Android, iOS, macOS, and Linux.
- **Windows desktop:** Visual Studio with the Desktop development with C++ workload for Flutter's Windows runner, plus a Rust toolchain with Cargo for `native/pairing`. The Windows CMake build compiles the `circalog_pairing` crate in release mode with `--locked --offline`; provide an approved Cargo registry cache or pre-populated `CARGO_HOME` when building offline.
- **Android:** Android SDK and NDK compatible with the Flutter version, JDK 17 or newer, and the repository's Gradle wrapper/properties. SQLite 3.9.3 supplies native libraries through Dart hooks; a first resolution on a clean machine may need to fetch package-approved prebuilt SQLite binaries, while this project's offline release procedure uses already-verified cached native inputs for the x86_64 review build. Do not edit app code, dependencies, version, or `pubspec.lock` just to force an offline build.
- **General:** Network access is not needed at runtime for local diaries. Package and toolchain acquisition is a separate developer action and must respect the repository's dependency and privacy decisions.

### Clone and verify

```bash
git clone https://github.com/Circadiaware/circalog.git
cd circalog
flutter pub get
dart tool/check_decisions.dart
dart run tool/semver.dart --check
flutter analyze --no-pub
flutter test --no-pub
```

- For the full pairing-enabled test gate, compile `native/pairing` for the host and set `CIRCALOG_PAIRING_DLL` to the resulting native pairing library path before running `flutter test --no-pub`. Without it, the four native pairing tests report the missing environment prerequisite.
- Run Windows integration entry points individually with `flutter test -d windows integration_test/<entry>.dart`, for example `start_sleep_test.dart`, `end_sleep_test.dart`, `export_import_test.dart`, `graph_edit_test.dart`, `m2_journey_test.dart`, `m3_journey_test.dart`, `m4_journey_test.dart`, `m6_analysis_test.dart`, and `m7_light_test.dart`.
- `integration_test/pairing_test.dart` is a coordinated two-process host/join journey that needs an Android join target in addition to the Windows host.

### Build release artifacts

```bash
# Windows x64 portable release runner
flutter build windows --release

# Android APK (target-platform selects the packaged ABI; check local SDK/NDK setup)
flutter build apk --release --target-platform android-x64 --no-pub
```

- Tagged release assets are produced from the exact public release commit, with the repository's approved offline toolchains, caches, and offline SQLite/native packaging procedure when required. Release notes record the exact command, build type, signing state, tool versions, and checksums for that release.
- `flutter build windows --release` invokes Cargo for `native/pairing` and installs `circalog_pairing.dll` beside the runner executable. Keep the `data` directory and all DLLs beside `circalog.exe` when repackaging the portable archive.
- Android release signing in `android/app/build.gradle.kts` currently points to the debug signing configuration and requires a real release keystore setup before store distribution. The local release procedure does not modify repository code, dependencies, version, or `pubspec.lock` just to produce an artifact.
- Version math is chronological and per-commit; `tool/semver.dart` is the sole calculator and `--apply --before-merge` must not be reused for a second release on a branch that already contains a release commit. Use an explicit `--base` for later releases and rely on `dart tool/check_decisions.dart` plus the project tests.

## Project structure and architecture

```text
android/                Android Gradle app, Camera2 QR scanner, Keystore, light, haptics
ios/                    iOS Runner and platform folders (not built on Windows)
linux/                  Linux runner folder (not built on Windows)
macos/                  macOS Runner and native folders (not built on Windows)
windows/                Windows C++ runner, ambient-light channel, CMake pairing integration
native/pairing/         Locked Rust Snow Noise XX transport and platform custody bridge
third_party/zxing/      Reviewed canonical QR decoding sources with license/notice
lib/
  app/                  App shell, theme, strings, responsive layout, semantics helpers
  data/                 SQLite store, migrations, portable exchange, pairing, settings
  domain/               Event/type/person models, instants, graph geometry, operations
  features/             Log, History, Graphs, Analysis, Editor, More, pairing, light
  platform/             Capability-gated native platform adapters
test/                   Unit, widget, data, accessibility, action-count and regression tests
integration_test/       Windows/Android end-to-end journeys and pairing entry points
tool/                   Decision and chronological SemVer tooling
docs/                   Design, plan, format specification, decisions and handover records
```

Circalog separates UI rendering from shared Dart diary logic and a transactional local SQLite store. Flutter owns responsive screens, accessible controls, focus, drafts, and rendering; shared Dart code owns validation, stage transitions, time arithmetic, graph geometry, and analysis; SQLite owns durable records, revisions, operation receipts, migrations, and per-person scoping. The graph painter and hit testing share one geometry source, and the accessible List uses the same filtered record IDs as the plot.

Time is stored as UTC instants plus the original offset and named zone where available so elapsed durations survive offsets, midnight crossings, and daylight-saving transitions. Changing a start time preserves the end unless explicitly changed, repeated local wall-clock occurrences require a choice instead of a silent shift, and missing or unknown values remain unknown instead of being fabricated. Manual logging works without sensors, services, or models; optional light readings and user-applied estimates remain distinct from recorded events.

## Documentation

- [Approved product design](docs/superpowers/specs/2026-12-13-circalog-design.md) — interaction model, screens, visual and accessibility direction.
- [Implementation plan](docs/superpowers/plans/2026-12-13-circalog.md) — milestones, acceptance criteria and verification approach.
- [Circalog format specification](docs/circalog-format-spec.md) — portable diary format, schema concepts and compatibility direction.
- [Local store decision](docs/decisions/0001-local-store.md) — SQLite 3.9.3 and native asset acquisition boundaries.
- [Peer transport decision](docs/decisions/0002-peer-transport.md) — reviewed Noise XX transport and first-use verification profile.
- [Chronological SemVer decision](docs/decisions/0012-semver.md) — per-commit version arithmetic, build-number independence and release protocol.
- [Validation matrix](docs/decisions/0013-validation-matrix.md) — action counts, platform/evidence matrix and named blockers.
- [Final evidence summary](docs/decisions/0014-final-evidence.md) — verification results, known defects, untested paths and deferred items.
- [Core values](CORE_VALUES.md) and [contributor instructions](AGENTS.md) — product principles and repository working guidance.

## Roadmap and project status

Circalog is at **0.48.0+29**, an early pre-1.0 release under active development. The 0.48 line includes the M0–M10 implementation and release-validation work: local diary capture and correction, customizable types and questions, graphs and analysis, optional ambient light, scoped exchange/conflict review, direct encrypted pairing, save haptics, long-press edit, session links, day milestones, the three-action Log missed-entry route, and chronological SemVer tooling and validation records.

Near-term priorities are verification and hardening rather than hidden feature expansion: Android runtime/device integration and stock packaging, live two-process pairing and camera QR verification, manual accessibility sessions on Windows and Android, native Apple/Linux builds and runtime checks, and physical light/haptic hardware validation. These are recorded as explicit named blockers or untested paths until completed on suitable targets.

Deferred and intentionally not implemented in this release include cloud/relay background sync, automatic sleep/onset estimators and estimate views, on-device semantic models or external AI/ACP integrations, continuous location or phone-use tracking, home-screen/lock-screen widgets, OS quiet-mode control, and automatic legacy conversion beyond the documented previewed compatibility paths. Portable files and optional direct local-network pairing keep exchange local-first while these remain outside scope.

## Contributing and feedback

Issues and constructive feedback are welcome through the [GitHub issue tracker](https://github.com/Circadiaware/circalog/issues). Include the Circalog version (`0.48.0+29` or the version shown in the app), platform and OS version, clear reproduction steps, expected and actual behaviour, and synthetic or redacted examples. Do not attach real diary databases, export files, QR codes, pairing keys, Keystore/DPAPI vault files, personal health details, or other private data to public issues; use minimal synthetic fixtures and describe environment details abstractly.

For code or documentation contributions, read `AGENTS.md`, `CORE_VALUES.md`, the approved design, and the relevant decision records before changing behaviour. Preserve local-first/privacy guarantees, named blockers, accessibility and layout invariants, and the chronological SemVer protocol. Run `flutter analyze --no-pub`, `flutter test --no-pub`, `dart tool/check_decisions.dart`, and the relevant integration/action-count checks before proposing a change. Do not assert a hardcoded current release version in tests, add telemetry or undocumented network calls, fetch dependencies without authorization, or include private paths, identifiers, personal data, or secrets in tracked files, commits, or fixtures.

## License

Circalog is distributed under the **GNU General Public License v3.0**. See [LICENSE](LICENSE) for the full license text.

Bundled third-party components retain their own notices, including [ZXing](third_party/zxing/NOTICE) and [Sleep Diary Core](third_party/sleepdiary_core/LICENSE). Preserve those notices when redistributing or repackaging builds.
