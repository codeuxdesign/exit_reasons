# exit_reasons

A Flutter plugin that tells an app how its earlier runs ended: a crash, a
native crash, a memory kill, a hang, the person swiping it away, an update. It
reads what the operating system recorded and needs no crash-reporting service.

**Experimental.** Android 11 (API 30) and later report each exit from
`ApplicationExitInfo`. iOS 14 and later and macOS 12 and later report
MetricKit's daily exit counts and its crash and hang diagnostics.

The full documentation is the
[`exit_reasons` package README](packages/exit_reasons/README.md).

## Layout

One [pub workspace](https://dart.dev/tools/pub/workspaces) holding a federated
plugin:

| Package | |
|---|---|
| [`packages/exit_reasons`](packages/exit_reasons) | What apps depend on, with the [example app](packages/exit_reasons/example) |
| [`packages/exit_reasons_platform_interface`](packages/exit_reasons_platform_interface) | The contract each platform implements |
| [`packages/exit_reasons_android`](packages/exit_reasons_android) | Android, from `ApplicationExitInfo` |
| [`packages/exit_reasons_darwin`](packages/exit_reasons_darwin) | iOS and macOS, from MetricKit, one shared source |

## Develop

```bash
flutter pub get
flutter analyze --fatal-infos
(cd packages/exit_reasons_android && flutter test)
(cd packages/exit_reasons/example/android && ./gradlew :exit_reasons_android:testDebugUnitTest)
```

The Gradle line runs the Kotlin side's unit tests, and needs the example's
`flutter build apk` to have run once.

The example app sits outside the workspace, so that the copy published inside
`exit_reasons` resolves on its own; its `pubspec_overrides.yaml` points it at
the sources here. Run `flutter pub get` in `packages/exit_reasons/example` too.

The example app has buttons that end it as a Kotlin crash, a native crash, a
hang and `exit(3)`. Open it again to see the record.

## License

MIT
