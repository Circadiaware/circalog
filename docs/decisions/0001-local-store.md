# Decision 0001: local SQLite binding

**Status:** recorded gate; no package acquired in M0.

## Decision

Chosen candidate: `sqlite3` with `sqlite3_flutter_libs`, used behind the `LocalStore` adapter. This is the plan's minimal direct-SQL preference: no code generator, no second query layer and direct control over transactions, pragmas and migrations.

The choice is conditional. M0 authorizes no package acquisition and no package inspection, so maintenance, license, SDK constraints and platform behavior are not yet verified. The dependency must not be added to `pubspec.yaml` until the acquisition task confirms every criterion for one exact version and records the pin here. No version constraint is written at this gate.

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

M0 records a gate, not an acquisition. The only evidence available now is the plan's candidate set and preference in Task 0.2 and the host inventory in `docs/decisions/0000-baseline.md` (Flutter 3.50.3, Dart 3.14.3, Android SDK 36.0.0, Visual Studio Build Tools 2026). The publication date, license, SDK constraints, Android and Windows support, and the transaction, foreign-key, migration and backup behavior of each candidate were not inspected or tested in M0, and no package was downloaded. These facts remain unverified and must be checked before acquisition; a claim of maintenance or platform support without that check would be fabricated. The chosen candidate follows the plan's stated preference and its smaller dependency and review surface, not an observed package audit.

## Fallback

If the preferred candidate fails any criterion, apply the same list to `drift` + `drift_flutter`; if that also fails, apply it to `sqflite` + `sqflite_common_ffi`. If none passes, stop the store task and report. An in-memory store is a test double only and is never the shipped store.

## Stop condition

Stop before adding a dependency if a criterion cannot be verified for the exact version, if maintenance is stale, if the license is not OSI-approved, if Dart 3 or the current stable Flutter is unsupported, or if Android or Windows support is missing. Do not replace the gate with a custom SQLite binding.
