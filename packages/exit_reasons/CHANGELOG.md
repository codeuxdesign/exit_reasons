## 0.1.1

- Requires `exit_reasons_android` 0.1.1, which reports a Java or Kotlin crash
  on Android 17 once rather than twice.
- The README says what one process only means on Android, and that one death
  is one record.

## 0.1.0

- First release. On Android 11 (API 30) and later, `ExitReasons.pending()`
  returns how earlier runs ended, from `ApplicationExitInfo`, until
  `ExitReasons.acknowledge` is given them. `ExitReasons.setPhase` records what a
  run is doing, and each record carries the phase and build of the run that
  ended. Needs Flutter 3.44 or later.
- iOS, macOS and every other platform return an empty list.
