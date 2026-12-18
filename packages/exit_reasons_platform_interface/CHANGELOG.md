## 0.1.1

- Documents what iOS and macOS report: `count` is a day's total for an exit
  count and 0 for a crash or hang diagnostic, `rawReason` and `rawStatus` are
  a crash's exception type and signal, every diagnostic has a `trace`, with
  no frames when MetricKit named no thread, and a frame's `module` is the
  binary's file name with its UUID as `buildId`. No code changes.

## 0.1.0

- First release: `ExitReasonsPlatform`, `NoExitReasons` for platforms with no
  implementation, and the record types `ExitRecord`, `ExitReason`, `ExitSide`,
  `ExitTrace` and `ExitFrame`.
