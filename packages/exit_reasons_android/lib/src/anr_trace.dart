import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

/// Reads the main thread's backtrace out of an Android ANR trace.
///
/// `ApplicationExitInfo.getTraceInputStream()` returns an ANR's trace as the
/// text ART writes when it dumps its threads: one block per thread, opening
/// with a line such as `"main" prio=5 tid=1 Native` and ending at a blank
/// line. This keeps the first `"main"` block's frames and nothing else, since
/// the other threads, held locks and the header can name the person's files.
///
/// Returns null when the text has no main thread.
ExitTrace? mainThreadOfAnrTrace(String text) {
  final lines = text.split('\n');
  final start = lines.indexWhere((l) => l.startsWith('"main" '));
  if (start < 0) {
    return null;
  }
  final frames = <ExitFrame>[];
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) {
      break;
    }
    final frame = _frame(line);
    if (frame != null) {
      frames.add(frame);
    }
  }
  return ExitTrace(threadName: 'main', frames: frames);
}

final _javaFrame = RegExp(r'^at (\S+?)\((.*)\)$');

// native: #00 pc 000000000004f1c8  /apex/.../libc.so (syscall+24) (BuildId: ab12)
final _nativeFrame = RegExp(
  r'^native: #\d+ pc ([0-9a-fA-F]+)\s+(\S+)'
  r'(?: \((?!BuildId: )(.+?)\))?'
  r'(?: \(BuildId: ([0-9a-fA-F]+)\))?',
);

ExitFrame? _frame(String line) {
  final java = _javaFrame.firstMatch(line);
  if (java != null) {
    return ExitFrame(symbol: java[1], source: java[2]);
  }
  final native = _nativeFrame.firstMatch(line);
  if (native != null) {
    String? symbol = native[3];
    int? offset;
    if (symbol != null) {
      final plus = symbol.lastIndexOf('+');
      final parsed = plus < 0 ? null : int.tryParse(symbol.substring(plus + 1));
      if (parsed != null) {
        offset = parsed;
        symbol = symbol.substring(0, plus);
      } else {
        offset = 0;
      }
    }
    return ExitFrame(
      module: native[2],
      relativePc: int.parse(native[1]!, radix: 16),
      symbol: symbol,
      symbolOffset: offset,
      buildId: native[4],
    );
  }
  return null;
}
