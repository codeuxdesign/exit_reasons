## 0.1.0

- First release. Reads `ActivityManager.getHistoricalProcessExitReasons` on
  Android 11 (API 30) and later, returns the exits past the acknowledged one,
  and maps each to the shared reasons. Native crashes (from API 31) carry the
  crashing thread's backtrace from the tombstone, and ANRs the main thread's.
  Build and phase travel in the process state summary.
