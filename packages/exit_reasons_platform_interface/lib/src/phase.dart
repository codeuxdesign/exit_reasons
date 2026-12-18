import 'dart:convert';

/// The longest phase `setPhase` accepts, in UTF-8 bytes.
///
/// Android keeps the phase in a process state summary capped at 128 bytes,
/// which it shares with the build.
const maxPhaseBytes = 64;

/// Throws an [ArgumentError] when [phase] is not one `setPhase` accepts on
/// every platform: empty (pass null to clear it instead), longer than
/// [maxPhaseBytes] in UTF-8, or holding a control character.
void checkPhase(String? phase) {
  if (phase == null) {
    return;
  }
  if (phase.isEmpty) {
    throw ArgumentError.value(phase, 'phase', 'is empty; pass null instead');
  }
  if (phase.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
    throw ArgumentError.value(phase, 'phase', 'holds a control character');
  }
  if (utf8.encode(phase).length > maxPhaseBytes) {
    throw ArgumentError.value(
      phase,
      'phase',
      'is longer than $maxPhaseBytes bytes in UTF-8',
    );
  }
}
