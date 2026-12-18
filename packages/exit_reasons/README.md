# exit_reasons

How your Flutter app's earlier runs ended: a crash, a native crash, a memory
kill, a hang, the person swiping it away, an update. Read at the next launch,
from what the operating system recorded, with no crash-reporting service and no
network access.

**Experimental. Android only so far.**

| Platform | Status |
|---|---|
| Android 11 (API 30) and later | Reports exits, from `ApplicationExitInfo` |
| Android 10 and earlier | Empty list: the API does not exist there |
| iOS, macOS | **Empty list. Nothing is implemented yet.** A MetricKit implementation is planned; until it ships, an empty list on Apple platforms means "not implemented", not "no exits" |
| Web, Windows, Linux | Empty list |

The API may change before 1.0.

## Use

```dart
import 'package:exit_reasons/exit_reasons.dart';

Future<void> reportExits() async {
  final exits = await ExitReasons.pending(); // newest first
  for (final exit in exits) {
    myCounter.add('exit/${exit.side.name}/${exit.reason.wireName}');
  }
  await myCounter.flush();
  // Only now, so a run that dies before the flush reports them again.
  if (exits.isNotEmpty) {
    await ExitReasons.acknowledge(exits.first);
  }
}
```

`pending()` returns the same records on every call and at every launch until
`acknowledge` covers them. Acknowledging a record covers it and everything
older. That order matters: an app that is crashing tends to crash early, and a
watermark moved as soon as the records were read would lose them.

To know what a run was doing when it ended, set a phase:

```dart
await ExitReasons.setPhase('export');
// ... the export ...
await ExitReasons.setPhase(null);
```

The record of a run that ends during the export carries `phase == 'export'`.
Every record also carries `build`: the version and build number of the run that
ended (`2.4.0+512`), which after an update is not the one reading it.

## What a record holds

| Field | |
|---|---|
| `reason` | A closed set: `normal`, `crash`, `crash-native`, `memory`, `memory-pressure`, `hang`, `cpu`, `background-time`, `locked-file`, `bad-access`, `illegal-instruction`, `signaled`, `user`, `update`, `abnormal`, `other`. `wireName` gives the string |
| `side` | `foreground` or `background` |
| `timestamp` | When it ended, UTC |
| `build`, `phase` | As the ended run recorded them; null if it recorded none |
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

## Privacy

The plugin sends nothing anywhere. It hands records to your Dart code, and what
leaves the device is your decision. Two fields deserve care if you send them:

- `description` is free text written by the system. Log it locally.
- A frame's `module` is a full path, and on Android an app's own libraries sit
  under a directory that is random per install. `moduleName` gives the file
  name alone.

The plugin reads only the crashing thread's frames and the signal name out of a
tombstone, and only the main thread's frames out of an ANR trace. It never
reads registers, memory, the abort message, logs or other threads.

## Packages

This is a federated plugin. Apps depend on `exit_reasons` only.

- [`exit_reasons`](https://pub.dev/packages/exit_reasons): the API apps use
- [`exit_reasons_platform_interface`](https://pub.dev/packages/exit_reasons_platform_interface): the contract
- [`exit_reasons_android`](https://pub.dev/packages/exit_reasons_android): Android
- [`exit_reasons_darwin`](https://pub.dev/packages/exit_reasons_darwin): iOS and macOS, not implemented yet
