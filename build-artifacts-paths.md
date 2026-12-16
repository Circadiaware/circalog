# Circalog build and test outputs

Paths are relative to the checkout running the build unless specified otherwise. This inventory identifies producers, not permission to remove anything. Check active jobs, the current handoff and release pins first.

| Location | Producer and contents |
| --- | --- |
| `build/` | Flutter and native builds, test assets and ignored local validation receipts. The Windows executable needs its sibling libraries and data. Android integration and application builds can reuse the same APK filename with different entry points. Preserve any pinned review copies and private receipts before replacing outputs or retiring a checkout. Only portable observations belong in tracked evidence. |
| `.superpowers/sdd/` in the assigned checkout | Private milestone workspaces can contain exact Windows bundles, digest-named Android integration packages, test logs and integrity receipts outside `build/`. The active handoff identifies the pins. Keep the synthetic test temporary directory separate from the retained files. |
| `.dart_tool/m9/` in the M9 checkout | Private file-review ledger, runner inputs, invocation logs, hashes and integration pins. Each run has its own `tmp/` child. Preserve pins and receipts separately before any regeneration or retirement of the enclosing tool directory. |
| `.dart_tool/`, `android/.gradle/` and platform ephemeral directories | Package resolution, generated platform files, compiler intermediates and incremental build state for this checkout. |
| Configured package cache and Gradle user home | Shared inputs, including the cached dependencies required for offline checks. The host SDK and emulator disks are not worktree outputs. |
| System temporary directory of the host or test guest | `test/support/temp_database.dart` creates per-test synthetic databases; `integration_test/support.dart` defines the named integration fixtures. Verify the exact test and closed handles before finishing any missed teardown. Never use the application-support diary as scratch. |

For emulator runs, verify ownership in the host allocator, preserve unrelated guest state and check both runtime processes before release. A stopped guest still occupies disk space. Use the allocator record to distinguish a borrowed guest from an owned disposable one.
