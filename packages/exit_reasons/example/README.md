# exit_reasons example

Lists how earlier runs of this app ended, and offers ways to end this one. End
it one way, open it again, and the record is at the top of the list. "Acknowledge
all" acknowledges every record shown, so they do not come back.

On Android: a Kotlin crash, a native crash (libc `abort`), a hang, and
`exit(3)`.

On iOS and macOS: `abort()`, a ten-second hang of the thread Dart runs on (the
main thread, where Flutter runs Dart on it), and `exit(3)`. MetricKit delivers
a crash or hang diagnostic at the next launch (with the daily payload on iOS
14), not at once, and the day's exit counts about once a day, so a record can
take a launch or a day to appear. Run the app without the debugger attached:
the debugger catches a crash before MetricKit sees it.

```bash
flutter run -d <device>
```
