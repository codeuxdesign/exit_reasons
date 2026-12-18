# exit_reasons_darwin

The iOS and macOS package of [`exit_reasons`](https://pub.dev/packages/exit_reasons).

**It does not report anything yet.** Every call returns an empty list or does
nothing. The MetricKit implementation is planned and not written. Until it is, an
empty list on iOS or macOS means "not implemented", not "no exits".

It exists so that apps depending on `exit_reasons` build on iOS and macOS today,
and pick up the implementation when it ships. iOS and macOS share one Swift
source (`sharedDarwinSource`).
