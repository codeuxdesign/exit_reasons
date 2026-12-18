# exit_reasons example

Lists how earlier runs of this app ended, and on Android offers ways to end
this one: a Kotlin crash, a native crash (libc `abort`), a hang, and `exit(3)`.
End it one way, open it again, and the record is at the top of the list.
"Acknowledge all" acknowledges every record shown, so they do not come back.

On iOS and macOS the list is always empty, because nothing is implemented
there yet.

```bash
flutter run -d <android device>
```
