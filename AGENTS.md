# exit_reasons

A federated Flutter plugin, one pub workspace: `exit_reasons` (what apps depend on),
`exit_reasons_platform_interface`, `exit_reasons_android` (Kotlin, `ApplicationExitInfo`) and
`exit_reasons_darwin` (iOS and macOS, reports nothing yet and must say so). The example under
`packages/exit_reasons/example` is outside the workspace on purpose, so the copy published inside
`exit_reasons` resolves on its own.

## Code

- **Write current Dart**: switch expressions and patterns over `if`/`is` chains, sealed classes
  for closed sets, records for multi-value returns, `_` for unused bindings. The language version
  is the SDK floor in the pubspecs, so a newer feature means raising that floor in every package
  at once, with a CHANGELOG line.
- **Always brace a control body**, even a one-line `if`. `always_put_control_body_on_new_line`
  with `curly_braces_in_flow_control_structures` enforces it; `dart format` alone would collapse
  an unbraced one back onto one line. A collection-`if` or `-for` takes a spread block,
  `if (x) ...[y]`, which no lint checks.
- **Interpret in Dart, read in Kotlin/Swift.** Native code only reads and stores; mapping and
  parsing live in Dart, where they are tested.
- Every public member has a doc comment. American English everywhere.
- **Privacy**: decode only the crashing thread's frames and the signal name. Never registers,
  memory, the abort message, logs or other threads.

## Checks

```bash
flutter pub get && flutter analyze --fatal-infos
(cd packages/<pkg> && flutter test --enable-impeller)
(cd packages/exit_reasons/example/android && ./gradlew :exit_reasons_android:testDebugUnitTest)
```

Behavior that depends on Android is checked on a device with the example app, not only against
the mocked channel: the S24 showed Android writing one crash as two records.

## Publishing

Only on the owner's word, per release. Bump the version and CHANGELOG of each package that
changed, `dart pub publish --dry-run` until it reports 0 warnings, push first, then publish in
dependency order (platform interface, implementations, `exit_reasons`), waiting for pub.dev to
serve each before the next. A package's CHANGELOG lists only what changed since its last
published version, and never gives a reason for publishing other than the plugin itself.

## Commits

Declarative present tense, no prefix: what was wrong, why this is right, how it was verified.
End with a `Co-Authored-By:` trailer naming the model that wrote it.
