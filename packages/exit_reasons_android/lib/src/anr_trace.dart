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

// What ART's native stack dump prints, one frame a line:
//   native: #00 pc 000000000004f1c8  /apex/…/libc.so (syscall+24) (BuildId: ab12)
//   native: #03 pc 00000000001a2b3c  /data/app/…/base.apk (offset 9d1000) (???) (BuildId: cd34)
// The symbol is always in parentheses, `???` when unknown, and can hold
// parentheses itself, as in `((anonymous namespace)::Run+12)`. A library
// loaded straight from the APK is named by the APK and its offset in it.
final _nativeHead = RegExp(r'^native: #\d+ pc ([0-9a-fA-F]+)\s+');
final _buildIdTail = RegExp(r'\s*\(BuildId: ([0-9a-fA-F]+)\)$');
final _apkOffset = RegExp(r'^ \(offset [0-9a-fA-Fx]+\)');

ExitFrame? _frame(String line) {
  final java = _javaFrame.firstMatch(line);
  if (java != null) {
    return ExitFrame(symbol: java[1], source: java[2]);
  }
  final head = _nativeHead.firstMatch(line);
  if (head == null) {
    return null;
  }
  var rest = line.substring(head.end);
  final buildId = _buildIdTail.firstMatch(rest);
  if (buildId != null) {
    rest = rest.substring(0, buildId.start);
  }
  final moduleEnd = rest.indexOf(' (');
  var module = moduleEnd < 0 ? rest : rest.substring(0, moduleEnd);
  rest = moduleEnd < 0 ? '' : rest.substring(moduleEnd);
  // A mapping whose file is gone, such as `/memfd:jit-cache (deleted)`.
  if (rest.startsWith(' (deleted)')) {
    module = '$module (deleted)';
    rest = rest.substring(' (deleted)'.length);
  }
  final offset = _apkOffset.firstMatch(rest);
  if (offset != null) {
    rest = rest.substring(offset.end);
  }
  rest = rest.trim();
  String? symbol;
  int? symbolOffset;
  if (rest.length > 2 && rest.startsWith('(') && rest.endsWith(')')) {
    final inner = rest.substring(1, rest.length - 1);
    if (inner != '???') {
      final plus = inner.lastIndexOf('+');
      final parsed = plus < 0 ? null : int.tryParse(inner.substring(plus + 1));
      symbol = parsed == null ? inner : inner.substring(0, plus);
      symbolOffset = parsed ?? 0;
    }
  }
  return ExitFrame(
    module: module.isEmpty || module == '???' ? null : module,
    relativePc: int.parse(head[1]!, radix: 16),
    symbol: symbol,
    symbolOffset: symbolOffset,
    buildId: buildId?[1],
  );
}
