# exit_reasons_darwin

The iOS and macOS package of [`exit_reasons`](https://pub.dev/packages/exit_reasons),
from MetricKit. Apps depend on `exit_reasons`, which endorses this package.
iOS and macOS share one Swift source (`sharedDarwinSource`).

## What it reads

The plugin subscribes to MetricKit when it registers, on iOS 14 and later and
macOS 12 and later. Earlier releases build and return an empty list.

- **Daily exit counts** (`MXAppExitMetric`): one record per reason and side,
  with `count` set to the day's total and `timestamp` at the end of the day.
  `cumulativeNormalAppExitCount` is `normal`, `MemoryResourceLimit` is
  `memory`, `MemoryPressure` is `memory-pressure`, `CPUResourceLimit` is
  `cpu`, `BadAccess` is `bad-access`, `IllegalInstruction` is
  `illegal-instruction`, `Abnormal` is `abnormal`, `AppWatchdog` is `hang`,
  `SuspendedWithLockedFile` is `locked-file` and
  `BackgroundTaskAssertionTimeout` is `background-time`. A key MetricKit adds
  later is `other`. `description` names the keys a record counts. MetricKit
  delivers these about once a day, and on macOS only from macOS 26. A
  record is acknowledged under MetricKit's own key names, so a later version
  that maps a key differently does not report it again.
- **Crash diagnostics** (`MXCrashDiagnostic`): one record each, with the
  crashing thread's frames as `trace` and the signal's name (`SIGSEGV`), or
  without a signal the exception type's (`EXC_BAD_ACCESS`), as
  `trace.signalName`. `EXC_BAD_ACCESS` is `bad-access`, `EXC_BAD_INSTRUCTION`
  is `illegal-instruction`, and every other crash is `crash-native`.
  `rawReason` is the Mach exception type, `rawStatus` the signal, `pid` the
  process's (iOS 17, macOS 14), and `description` MetricKit's termination
  reason.
- **Hang diagnostics** (`MXHangDiagnostic`): one `hang` record each, with the
  main thread's frames and the hang's duration as `description` (`2.5 sec`).

Every diagnostic has a `trace` and no exit count has one, so `trace != null`
tells them apart. When MetricKit attributes a diagnostic to no thread, which
real payloads have shown, its trace has no frames and still carries the
signal's name.

A frame is `module` (the binary's file name, never a path), `buildId` (the
binary's UUID) and `relativePc` (the offset into the binary's text segment),
which symbolicate against the build's dSYMs. The offset is the same on every
launch: `atos -o` the binary in the dSYM, `-l 0x100000000`, given
`0x100000000` plus the offset, names the function. Older releases sent the
binary's load address in place of that offset, and the plugin computes the
offset from such a frame's address; a frame they sent without an address has
no `relativePc`. Only the thread MetricKit attributes the diagnostic to is
read: never other threads, the Objective-C exception's message, or the memory
region description.

## Counts

**A diagnostic record has `count` 0.** It is the detail of an exit, not one more
exit: a crash it describes is also in that day's exit counts, and a hang it
describes may have passed without ending the app. Summing `count` over every
record counts each exit once. On macOS before 26 there are no daily counts, so
only the diagnostics arrive, and they count nothing.

MetricKit says neither which side a diagnostic's app was on nor what phase it
was in: diagnostic records are `foreground`, and every record's `phase` is
null. `setPhase` checks its argument and stores nothing. `build` is the
version and build number MetricKit reports (`2.4.0+512`), and null for a day
that ran more than one version.

## Keeping payloads

MetricKit delivers each payload once. The plugin writes each one that carries
exit counts or crash or hang diagnostics to the app's Application Support
directory, excluded from backups, before it returns from the delivery. A
payload stays there until every record read from it is acknowledged, or until
it is one of more than 100 stored, when the oldest go. A payload that holds no
records, or cannot be parsed, is removed by the next acknowledgement. One that
cannot be read at the moment, as before the first unlock after a restart, is
skipped and kept.

`acknowledge` takes the record objects `pending` returned: nothing in a
record's fields names the payload it came from, so it is known by the object,
and a copy throws an `ArgumentError`.

The timestamps in MetricKit's JSON are local time without an offset, so the
plugin stores each payload's begin and end as instants beside the JSON, and
every `timestamp` is in UTC.

Payloads MetricKit delivered before the app first ran with the plugin are not
read.
