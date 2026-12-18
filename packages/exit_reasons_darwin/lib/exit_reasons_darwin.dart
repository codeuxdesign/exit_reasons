/// The iOS and macOS implementation of `exit_reasons`, from MetricKit (iOS
/// 14, macOS 12).
///
/// Apps depend on `exit_reasons`, which endorses this package; they do not
/// need to name it.
library;

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/payloads.dart';

/// The iOS and macOS implementation of [ExitReasonsPlatform].
///
/// The Swift side subscribes to MetricKit when the plugin registers, and
/// stores every payload that carries exit counts or crash or hang diagnostics
/// as MetricKit delivers it, because MetricKit delivers each payload once.
/// This class reads them into records, and the Swift side deletes a payload
/// once every record read from it is acknowledged.
class ExitReasonsDarwin extends ExitReasonsPlatform {
  /// Creates the implementation. [channel] is for tests.
  ExitReasonsDarwin({@visibleForTesting MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  /// The method channel's name.
  static const channelName = 'design.codeux.exit_reasons/darwin';

  final MethodChannel _channel;

  /// Which stored payload each record [pending] returned was read from, and
  /// its keys there. Keyed by the record object itself: an [ExitRecord]
  /// carries nothing that names its payload.
  final _origin = Expando<({String payload, List<String> keys})>();

  /// Registers this as [ExitReasonsPlatform.instance]. Called by Flutter's
  /// plugin registrant.
  static void registerWith() {
    ExitReasonsPlatform.instance = ExitReasonsDarwin();
  }

  /// The records of every stored payload that are not acknowledged, newest
  /// payload first.
  ///
  /// A payload that cannot be read is skipped, never fails the call, so it
  /// cannot keep every payload after it from being reported. A record with
  /// any of its keys acknowledged is acknowledged, so an acknowledgement is
  /// never taken back, even by a later version that groups keys differently.
  @override
  Future<List<ExitRecord>> pending() async {
    final s = await _stored();
    return [
      for (final p in s.payloads) ...[
        for (final r in _read(p)) ...[
          if (!r.keys.any(s.acknowledged[p.id]?.contains ?? _none)) ...[
            _remember(r.record, p.id, r.keys),
          ],
        ],
      ],
    ];
  }

  static bool _none(Object? _) => false;

  ExitRecord _remember(ExitRecord record, String payload, List<String> keys) {
    _origin[record] = (payload: payload, keys: keys);
    return record;
  }

  /// The stored payloads, newest first, and the keys acknowledged in each.
  Future<
    ({List<StoredPayload> payloads, Map<String, Set<String>> acknowledged})
  >
  _stored() async {
    final m = await _channel.invokeMapMethod<String, Object?>('payloads');
    final payloads = [
      for (final p in (m?['payloads'] as List<Object?>? ?? const [])) ...[
        if (_envelope(p) case final stored?) ...[stored],
      ],
    ]..sort(_newestFirst);
    final acked = m?['acknowledged'] as Map<Object?, Object?>? ?? const {};
    return (
      payloads: payloads,
      acknowledged: {
        for (final MapEntry(:key, :value) in acked.entries) ...{
          key! as String: {
            for (final k in value! as List<Object?>) ...[k! as String],
          },
        },
      },
    );
  }

  /// The stored payload in [map], or null when it is not stored as this
  /// version stores one, such as a kind only a later version writes. That one
  /// is left out of [pending] and of every acknowledgement, so it stays
  /// stored, and one such file cannot fail every call.
  static StoredPayload? _envelope(Object? map) {
    try {
      return StoredPayload.fromMap(map! as Map<Object?, Object?>);
    } catch (e) {
      debugPrint('exit_reasons: skipping a stored payload: $e');
      return null;
    }
  }

  static int _newestFirst(StoredPayload a, StoredPayload b) {
    final byEnd = b.end.compareTo(a.end);
    return byEnd != 0 ? byEnd : b.id.compareTo(a.id);
  }

  static List<KeyedRecord> _read(StoredPayload p) {
    try {
      return recordsOf(p);
    } catch (e) {
      debugPrint('exit_reasons: cannot read MetricKit payload ${p.id}: $e');
      return const [];
    }
  }

  /// Sends the keys of exactly [records], and with every stored payload the
  /// keys of all the records it holds, read again now. The Swift side adds
  /// the keys to the stored set on its one serial queue and deletes each
  /// payload whose records are then all acknowledged, so acknowledgements
  /// from two engines cannot overwrite each other.
  ///
  /// A record acknowledged by only some of its keys has the rest sent along,
  /// so its payload can go. A payload that holds no records, or cannot be
  /// read, is deleted by the first acknowledgement after it is stored.
  ///
  /// Records are told apart by object, not by their fields, which name no
  /// payload: pass the objects [pending] returned. Throws an [ArgumentError]
  /// for any other record, such as a copy made in another isolate.
  @override
  Future<void> acknowledge(Iterable<ExitRecord> records) async {
    final named = <String, Set<String>>{};
    for (final r in records) {
      final origin =
          _origin[r] ??
          (throw ArgumentError.value(
            r,
            'records',
            'holds a record that pending() did not return',
          ));
      (named[origin.payload] ??= {}).addAll(origin.keys);
    }
    if (named.isEmpty) {
      return;
    }
    final s = await _stored();
    await _channel.invokeMethod<void>('acknowledge', {
      'payloads': [
        for (final p in s.payloads) ...[
          _acknowledgement(p, named[p.id], s.acknowledged[p.id] ?? const {}),
        ],
      ],
    });
  }

  /// What [acknowledge] sends for [p]: the keys [named] in it, the rest of
  /// the keys of each record already [acked] by some of them, and all its
  /// keys.
  static Map<String, Object> _acknowledgement(
    StoredPayload p,
    Set<String>? named,
    Set<String> acked,
  ) {
    final records = _read(p);
    return {
      'id': p.id,
      'keys': {
        ...?named,
        for (final r in records) ...[if (r.keys.any(acked.contains)) ...r.keys],
      }.toList(),
      'all': [
        for (final r in records) ...[...r.keys],
      ],
    };
  }

  /// Checks [phase] and does nothing else: MetricKit has no place for it, so
  /// records on iOS and macOS carry no phase.
  @override
  Future<void> setPhase(String? phase) async {
    checkPhase(phase);
  }
}
