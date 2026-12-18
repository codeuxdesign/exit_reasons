# exit_reasons_platform_interface

The common platform interface for [`exit_reasons`](https://pub.dev/packages/exit_reasons).

A platform implementation extends `ExitReasonsPlatform` (never `implements` it)
and sets `ExitReasonsPlatform.instance` when it registers. A platform with no
implementation gets `NoExitReasons`, which returns an empty list rather than
throwing.

Apps should depend on `exit_reasons`, not on this package.
