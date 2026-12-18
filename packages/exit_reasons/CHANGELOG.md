## 0.1.0

- First release. On Android 11 (API 30) and later, `ExitReasons.pending()`
  returns how earlier runs ended, from `ApplicationExitInfo`, until
  `ExitReasons.acknowledge` is given them. `ExitReasons.setPhase` records what a
  run is doing, and each record carries the phase and build of the run that
  ended. Needs Flutter 3.44 or later.
- iOS, macOS and every other platform return an empty list.
