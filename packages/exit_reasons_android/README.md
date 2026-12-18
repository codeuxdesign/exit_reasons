# exit_reasons_android

The Android implementation of [`exit_reasons`](https://pub.dev/packages/exit_reasons).
It reads `ActivityManager.getHistoricalProcessExitReasons` on Android 11 (API 30)
and later, and returns an empty list on earlier releases.

Apps should depend on `exit_reasons`, which endorses this package, rather than on
this package directly. The reason mapping, the traces and the process state
summary are described in the
[`exit_reasons` README](https://pub.dev/packages/exit_reasons).
