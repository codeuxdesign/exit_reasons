## 0.1.1

- A death Android records more than once is reported once. On a Galaxy S24
  Ultra running Android 17, a Java or Kotlin crash leaves two records of the
  same pid milliseconds apart, so 0.1.0 reported every such crash twice.
  Records of one pid within ten seconds are now one record, with the first
  record's time and cause and the build and phase of whichever kept them, and
  acknowledging it acknowledges them all.
- `acknowledge` reads the exit history before it stores anything, so a
  `pending` call started before it completes can still return the records.
  Await it first.

## 0.1.0

- First release. Reads `ActivityManager.getHistoricalProcessExitReasons` on
  Android 11 (API 30) and later, returns the exits not yet acknowledged, and
  maps each to the shared reasons. Native crashes (from API 31) carry the
  crashing thread's backtrace from the tombstone, and ANRs the main thread's.
  Build and phase travel in the process state summary.
