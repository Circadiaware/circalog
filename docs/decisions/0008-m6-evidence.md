# Decision 0008: M6 wake views and analysis evidence

## Initial candidate — superseded

`4db0239` (0.24.0+15) added Daily and Episodes, statistics, four views and integration coverage. `flutter analyze`, 179 Flutter tests, 11 Windows integration cases (start, end, M2–M4, graph editing and M6), the Windows release build and two Android API 28 M6 integration cases passed. Tests used dedicated synthetic databases. The production diary integrity check was unchanged. These results establish the earlier test coverage only.

Review blocked `430760e`: the initial tests missed reversed or truncated clock changes, sleep stages and interruptions, a linked night still in progress, misleading chart coordinates, and phone access and date scope. The previous visual checks of empty screens did not establish the accuracy of populated plots. The original task 6.3 missing-chart check was reproduced after implementation rather than run test-first. The initial evidence also included private operational details; this replacement corrects the current file only. Keep earlier history local.

No schema or dependency changes. Divergent revisions are an exclusion signal, not a conflict-resolution workflow. Full conflict resolution belongs to M9. Measured light belongs to M7; missing readings must remain distinguishable from measured zero.
