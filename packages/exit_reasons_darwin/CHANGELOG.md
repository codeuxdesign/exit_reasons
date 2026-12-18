## 0.2.0

- Reports exits on iOS 14 and later and macOS 12 and later, from MetricKit:
  the daily exit counts as one record per reason and side with `count` set,
  and each crash and hang diagnostic as a record with `count` 0 and a trace of
  the attributed thread's frames, with none when MetricKit named no thread.
  Payloads are kept on disk until every record in them is acknowledged.
- A frame's `relativePc` is the offset into its binary's text segment, also
  from releases that sent the load address in MetricKit's offset field.
- `setPhase` still stores nothing: MetricKit has no place for a phase.

## 0.1.0

- First release. Reports nothing yet: every call on iOS and macOS returns an
  empty list or does nothing, until the MetricKit implementation exists.
