# Decision 0001: local SQLite binding

**Status:** acquisition check recorded on 13 December 2026; `sqlite3` 3.9.3 pinned for M1. `sqlite3_flutter_libs` is end-of-life and is not acquired.

## Decision

Chosen candidate: `sqlite3` 3.9.3, used behind the `LocalStore` adapter. This is the plan's minimal direct-SQL preference: no code generator, no second query layer and direct control over transactions, pragmas and migrations.

The acquisition check required by this gate passed for `sqlite3` 3.9.3. The named companion `sqlite3_flutter_libs` was found end-of-life at version `0.6.0+eol`, published 15 February 2026 with the description “Not used anymore, update to version 3.x of package:sqlite3 instead”. Since `sqlite3` 3.x bundles the prebuilt native library itself through Dart hooks, the companion package is not added; adding it would duplicate the native library and follow a retired path. This is the maintained form of the same approved candidate, not a switch to another candidate.

Path packages: `path_provider` 2.1.6 and `path` 1.9.1 are pinned for the application-support directory and path joins. Both passed the acquisition check below.

## Candidates

- `sqlite3` 3.9.3 alone (chosen): direct SQL over FFI; the package's own Dart hook bundles a prebuilt SQLite for Android, iOS, macOS, Linux and Windows, verified by sha256 and published as immutable GitHub release assets with SLSA level 3 attestations since 3.5.2.
- `sqlite3` + `sqlite3_flutter_libs` (retired): the companion is end-of-life and no longer required by `sqlite3` 3.x.
- `drift` + `drift_flutter` (first fallback, not needed): typed query API, migration helpers and generated code; adds build_runner, a generator and a larger review surface.
- `sqflite` + `sqflite_common_ffi` (legacy fallback, not needed): long-established mobile API; the desktop path depends on a separate FFI shim, which makes Android and Windows behaviour less uniform.

## Candidates

- `sqlite3` + `sqlite3_flutter_libs` (preferred): direct SQL over FFI, bundled native SQLite libraries, fewest layers, no generated code; the store adapter owns transactions, foreign keys and migrations.
- `drift` + `drift_flutter` (first fallback): typed query API, migration helpers and generated code; adds build_runner, a generator and a larger review surface.
- `sqflite` + `sqflite_common_ffi` (legacy fallback): long-established mobile API; the desktop path depends on a separate FFI shim, which makes Android and Windows behaviour less uniform.

## Criteria

- maintained within the last 12 months;
- an OSI-approved license;
- Dart 3 and the current stable Flutter;
- Android and Windows support;
- real transactions;
- foreign keys;
- schema migrations;
- file snapshot or backup;
- no telemetry;
- no custom cryptography.

## Evidence

The acquisition-time check was performed on 13 December 2026 from the public package metadata, the package changelog, README and hook documentation, and the source repository. No application code existed yet; the runtime check follows in the M1 store task.

| Item | `sqlite3` 3.9.3 | `path_provider` 2.1.6 | `path` 1.9.1 |
|---|---|---|---|
| Published | 6 December 2026 | 15 June 2026 | 17 October 2024 |
| Maintained within 12 months | yes, releases through 6 December 2026 | yes, Flutter team package through 15 June 2026 | yes by repository activity: `dart-lang/core` path changes on 17 November 2026, 3 September 2026 and 13 February 2026; the last pub release is older than 12 months |
| License | MIT (OSI-approved); bundled SQLite is public domain | BSD-3-Clause (OSI-approved) | BSD-3-Clause (OSI-approved) |
| SDK constraints | Dart `>=3.10.0 <4.0.0`; satisfied by Dart 3.14.3 | Dart `^3.10.0`, Flutter `>=3.38.0`; satisfied by Flutter 3.50.3 | Dart `^3.4.0`; satisfied by Dart 3.14.3 |
| Android support | prebuilt `armv7a`, `aarch64`, `x86`, `x64` | endorsed `path_provider_android` implementation | pure Dart |
| Windows support | prebuilt `x64`, `x86`, `aarch64` | endorsed `path_provider_windows` implementation | pure Dart |
| Telemetry | none; the build hook downloads the pinned artifact from the package's GitHub releases | none | none |
| Custom cryptography | none | none | none |

Store behavior, verified from the package API and SQLite itself:

- transactions: `BEGIN IMMEDIATE`, `COMMIT` and `ROLLBACK` are exposed directly on the database handle and are used for every write;
- foreign keys: SQLite enforces them when `PRAGMA foreign_keys = ON`, set on every connection;
- migrations: the adapter owns `PRAGMA user_version` plus a `schema_meta` table; no generator is involved;
- snapshot or backup: SQLite supports `VACUUM INTO` for a consistent file snapshot and the online backup API; M8 export will use a consistent snapshot;
- durable file store: a real on-disk file with WAL and `synchronous = FULL`, not an in-memory store.

Supply-chain note: the `sqlite3` hook downloads prebuilt binaries from the package's GitHub releases and checks them against sha256 hashes published in the package, with SLSA level 3 attestations since 3.5.2. Builds therefore need network access to GitHub on first resolution. This is a build-time dependency of the approved package, not runtime telemetry. The local store must report the actual SQLite version at runtime so a silent fallback to a system library is visible.

## Pinned versions

- `sqlite3: 3.9.3`
- `path_provider: 2.1.6`
- `path: 1.9.1`

`sqlite3_flutter_libs` is deliberately absent: version `0.6.0+eol` is retired and `sqlite3` 3.x provides the native library.

## Fallback

If the preferred candidate fails any criterion, apply the same list to `drift` + `drift_flutter`; if that also fails, apply it to `sqflite` + `sqflite_common_ffi`. If none passes, stop the store task and report. An in-memory store is a test double only and is never the shipped store.

## Stop condition

Stop before adding a dependency if a criterion cannot be verified for the exact version, if maintenance is stale, if the license is not OSI-approved, if Dart 3 or the current stable Flutter is unsupported, or if Android or Windows support is missing. Do not replace the gate with a custom SQLite binding.
