## 0.1.1

- Requires `exit_reasons_android` 0.1.1, which reports a Java or Kotlin crash
  once rather than twice on devices that record it twice, such as a Galaxy S24
  Ultra on Android 17.
- The README says that one death is one record, and that `acknowledge` is to
  be awaited before `pending` is called again.

## 0.1.0

- First release. On Android 11 (API 30) and later, `ExitReasons.pending()`
  returns how earlier runs ended, from `ApplicationExitInfo`, until
  `ExitReasons.acknowledge` is given them. `ExitReasons.setPhase` records what a
  run is doing, and each record carries the phase and build of the run that
  ended. Needs Flutter 3.44 or later.
- iOS, macOS and every other platform return an empty list.
