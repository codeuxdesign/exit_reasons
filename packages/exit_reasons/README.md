# exit_reasons

How your Flutter app's earlier runs ended: a crash, a native crash, a memory
kill, a hang, the person swiping it away, an update. Read at the next launch,
from what the operating system recorded, with no crash-reporting service and no
network access.

**Experimental.**

| Platform | Status |
|---|---|
| Android 11 (API 30) and later | Reports each exit, from `ApplicationExitInfo` |
| Android 10 and earlier | Empty list: the API does not exist there |
| iOS 14 and later, macOS 12 and later | Reports MetricKit's daily exit counts (on macOS from 26) and its crash and hang diagnostics; see [Apple details](#apple-details) |
| Earlier iOS and macOS | Empty list |
| Web, Windows, Linux | Empty list |

The API may change before 1.0. It needs Flutter 3.44 or later.

## Use

```dart
import 'package:exit_reasons/exit_reasons.dart';

Future<void> reportExits() async {
  final exits = await ExitReasons.pending(); // newest first
  for (final exit in exits) {
    myCounter.add('exit/${exit.side.name}/${exit.reason.wireName}', exit.count);
  }
  await myCounter.flush();
  // Only now, so a run that dies before the flush reports them again.
  await ExitReasons.acknowledge(exits);
}
```

`pending()` returns the same records on every call and at every launch until
they are acknowledged. That order matters: an app that is crashing tends to
crash early, and records marked as seen the moment they were read would be lost
with the run that read them.

`acknowledge` takes exactly the records it is given, so acknowledging the whole
list at once, or one record at a time as each is stored, in any order, are both
safe. Await it before calling `pending()` again: a `pending()` that starts
before it completes can return the same records. An acknowledgement is never
taken back. Records are told apart by their time and process id, not by their
order, so an exit recorded after the device's clock was set back is still
reported.

Pass `acknowledge` the record objects `pending()` returned. On iOS and macOS a
record is known by the object itself, because nothing in its fields names the
MetricKit payload it came from: a copy, such as one sent through another
isolate, throws an `ArgumentError` there.

On Android, read and acknowledge exits from one process of the app, and from
one Flutter engine in it. Acknowledgements made in another process are not seen
there and can be undone by it. A second engine in the same process, such as a
background one, gets the same records, so it would count them twice.

Count with `count`, not with the number of records. Android reports each exit
on its own and `count` is always 1 there. MetricKit reports a day's total as one
record per reason and side, and a crash or hang diagnostic as a record with
`count` 0, because the exit it describes is already in the day's total.

To know what a run was doing when it ended, set a phase:

```dart
await ExitReasons.setPhase('export');
// ... the export ...
await ExitReasons.setPhase(null);
```

On Android the record of a run that ends during the export carries
`phase == 'export'`. MetricKit has no place for a phase, so on iOS and macOS
`setPhase` checks its argument and stores nothing. Every record also carries
`build`: the version and build number of the run that ended (`2.4.0+512`),
which after an update is not the one reading it.

## What a record holds

| Field | |
|---|---|
| `reason` | A closed set: `normal`, `crash`, `crash-native`, `memory`, `memory-pressure`, `hang`, `cpu`, `background-time`, `locked-file`, `bad-access`, `illegal-instruction`, `signaled`, `user`, `update`, `abnormal`, `other`. `wireName` gives the string |
| `side` | `foreground` or `background` |
| `timestamp` | When it ended, UTC |
| `count` | How many exits the record stands for |
| `processName` | Which of the app's processes ended, where the platform says |
| `build`, `phase` | As the ended run recorded them; null if it recorded none, as for exits from before the app first ran with this plugin |
| `trace` | The crashing thread's backtrace (native crash) or the main thread's (hang), when the platform kept one |
| `rawReason`, `rawStatus`, `rawImportance`, `description` | The platform's own values, for your log |

## Android details

- **Reasons.** `REASON_LOW_MEMORY` and `REASON_MEMORY_LIMITER` are `memory`,
  `REASON_CRASH` is `crash`, `REASON_CRASH_NATIVE` is `crash-native`,
  `REASON_ANR` is `hang`, `REASON_EXIT_SELF` is `normal`, `REASON_SIGNALED` is
  `signaled`, `REASON_USER_REQUESTED` and `REASON_USER_STOPPED` are `user`, and
  `REASON_PACKAGE_UPDATED` is `update`. Everything else is `other`, including
  `REASON_EXCESSIVE_RESOURCE_USAGE`, because the subreason that would say it
  was the CPU is not public API.
- **A memory kill can arrive as a signal.** Not every device reports
  low-memory kills. Where `lowMemoryKillReported` is false, one arrives as
  `signaled` with `signal == 9`. Read the two together.
- **User and update are one reason before Android 14.** Up to API 33 Android
  reports an update as `REASON_USER_REQUESTED`, so there `user` may be an
  update, and `userIncludesUpdate` is true.
- **One death, one record.** Android can record one death more than once: on
  a Galaxy S24 Ultra running Android 17, a Java or Kotlin crash leaves two
  records of the same pid milliseconds apart, the second without a state
  summary. Records of one pid within ten seconds are reported as one, with
  the first record's time and cause and the build and phase of whichever kept
  them, and acknowledging it acknowledges them all.
- **Every process of the app.** An app with a service in its own process
  (`:remote`) gets that process's exits too; `processName` tells them apart.
- **The first launch with the plugin** reports what Android still holds from
  before, up to its buffer's size, with `build` and `phase` null.
- **Foreground** is `IMPORTANCE_FOREGROUND` and
  `IMPORTANCE_FOREGROUND_SERVICE`. Everything else is background. Background
  exits are mostly the system reclaiming cached processes, which is routine.
- **Traces.** A native crash's tombstone exists from API 31, in a buffer
  shared with every other app's crashes, so it may already be gone. A Java or
  Kotlin crash comes with no trace. An ANR's trace is the main thread's
  frames.
- **The process state summary.** `build` and `phase` travel in
  `ActivityManager.setProcessStateSummary`, which the plugin writes at startup
  and on every `setPhase`. An app that also writes its own summary will
  overwrite it.

## Apple details

- **Daily exit counts.** MetricKit's `MXAppExitMetric` arrives about once a
  day, on macOS only from macOS 26, as one record per reason and side with
  the day's total in `count` and the end of the day as `timestamp`. Normal
  exits are `normal`, memory limit `memory`, memory pressure
  `memory-pressure`, CPU limit `cpu`, bad access `bad-access`, illegal
  instruction `illegal-instruction`, abnormal `abnormal`, the watchdog `hang`,
  a file lock held while suspended `locked-file`, and a background task that
  ran out of time `background-time`. `build` is null for a day that ran more
  than one version.
- **Diagnostics count 0.** Each crash diagnostic and each hang diagnostic is
  one record with `count` 0 and a `trace`, which has no frames when
  MetricKit named no thread but always has one: the exit a crash diagnostic
  describes is already in the day's counts, and a hang may have passed
  without ending the app. On macOS before 26 only diagnostics arrive, so
  nothing is counted there.
- **Diagnostic reasons.** `EXC_BAD_ACCESS` is `bad-access`,
  `EXC_BAD_INSTRUCTION` is `illegal-instruction`, every other crash is
  `crash-native`, and a hang diagnostic is `hang`. `trace.signalName` is the
  signal (`SIGSEGV`), or without one the exception type (`EXC_BAD_ACCESS`).
  `rawReason` is the exception type and `rawStatus` the signal. MetricKit does
  not say which side a diagnostic's app was on, so it is `foreground`.
- **Delivery.** MetricKit delivers a diagnostic at the next launch on iOS 15
  and later and macOS 12 and later, and with the daily payload on iOS 14,
  never at the crash. It delivers each payload once. The plugin stores every
  payload it reports from in the app's Application Support directory until
  each record in it is acknowledged, keeping at most the newest 100. Payloads
  delivered before the app first ran with the plugin are not seen.
- **Frames.** A frame's `module` is the binary's file name (`MyApp`, `App`,
  `libsystem_kernel.dylib`), `buildId` its UUID, and `relativePc` the offset
  into its text segment, which symbolicate against the build's dSYMs. The
  offset does not change between launches, also on older iOS releases that
  sent a load address in its place.

## Privacy

The plugin sends nothing anywhere. It hands records to your Dart code, and what
leaves the device is your decision. Two fields deserve care if you send them:

- `description` is free text written by the system. Log it locally.
- A frame's `module` is a full path on Android, where an app's own libraries
  sit under a directory that is random per install. `moduleName` gives the
  file name alone. MetricKit reports the file name only.

Android hands over a tombstone or an ANR trace whole. The plugin decodes only
the crashing thread's frames and the signal name from a tombstone, and only the
main thread's frames from an ANR trace. It never decodes registers, memory, the
abort message, logs or other threads, and nothing it does not decode reaches
your code.

MetricKit hands over a diagnostic whole, and the plugin keeps it on the device
until it is acknowledged. It reads only the attributed thread's frames, the
exception type, the signal, the termination reason, the version and the pid.
It never reads other threads, the Objective-C exception's message or the
memory region description into a record.

## Packages

This is a federated plugin. Apps depend on `exit_reasons` only.

- [`exit_reasons`](https://pub.dev/packages/exit_reasons): the API apps use
- [`exit_reasons_platform_interface`](https://pub.dev/packages/exit_reasons_platform_interface): the contract
- [`exit_reasons_android`](https://pub.dev/packages/exit_reasons_android): Android
- [`exit_reasons_darwin`](https://pub.dev/packages/exit_reasons_darwin): iOS and macOS, from MetricKit
