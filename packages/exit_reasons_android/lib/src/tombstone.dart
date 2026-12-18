import 'dart:convert';
import 'dart:typed_data';

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

/// Reads the crashing thread's backtrace out of an Android tombstone.
///
/// From API 31 `ApplicationExitInfo.getTraceInputStream()` returns a native
/// crash's tombstone as a protobuf in the schema of AOSP's
/// `system/core/debuggerd/proto/tombstone.proto`. This reads only what it
/// needs from it: the crashing thread's id, the signal's name, and that
/// thread's frames. Registers, memory, the abort message, log buffers and
/// every other thread are skipped without being decoded, because they can hold
/// text the person typed and paths naming their files.
///
/// Returns null when the tombstone has no thread with the crashing id. Throws
/// a [FormatException] when the bytes are not a well-formed protobuf.
ExitTrace? crashingThreadOfTombstone(Uint8List bytes) {
  final r = _ProtoReader(bytes);
  int? tid;
  String? signalName;
  final threads = <int, Uint8List>{};
  while (!r.done) {
    final (field, wire) = r.tag();
    switch ((field, wire)) {
      case (6, 0): // uint32 tid
        tid = r.varint();
      case (10, 2): // Signal signal_info
        signalName = _signalName(r.lengthDelimited());
      case (16, 2): // map<uint32, Thread> threads
        final entry = _ProtoReader(r.lengthDelimited());
        int? key;
        Uint8List? value;
        while (!entry.done) {
          final (f, w) = entry.tag();
          switch ((f, w)) {
            case (1, 0):
              key = entry.varint();
            case (2, 2):
              value = entry.lengthDelimited();
            default:
              entry.skip(w);
          }
        }
        if (key != null && value != null) {
          threads[key] = value;
        }
      default:
        r.skip(wire);
    }
  }
  final thread = tid == null ? null : threads[tid];
  if (thread == null) {
    return null;
  }
  return _thread(thread, signalName);
}

String? _signalName(Uint8List bytes) {
  final r = _ProtoReader(bytes);
  String? name;
  while (!r.done) {
    final (field, wire) = r.tag();
    if (field == 2 && wire == 2) {
      name = r.string();
    } else {
      r.skip(wire);
    }
  }
  return name;
}

ExitTrace _thread(Uint8List bytes, String? signalName) {
  final r = _ProtoReader(bytes);
  String? name;
  final frames = <ExitFrame>[];
  while (!r.done) {
    final (field, wire) = r.tag();
    switch ((field, wire)) {
      case (2, 2): // string name
        name = r.string();
      case (4, 2): // repeated BacktraceFrame current_backtrace
        frames.add(_frame(r.lengthDelimited()));
      default:
        r.skip(wire);
    }
  }
  return ExitTrace(threadName: name, signalName: signalName, frames: frames);
}

ExitFrame _frame(Uint8List bytes) {
  final r = _ProtoReader(bytes);
  int? relPc;
  String? function;
  int? functionOffset;
  String? file;
  String? buildId;
  while (!r.done) {
    final (field, wire) = r.tag();
    switch ((field, wire)) {
      case (1, 0):
        relPc = r.varint();
      case (4, 2):
        function = r.string();
      case (5, 0):
        functionOffset = r.varint();
      case (6, 2):
        file = r.string();
      case (8, 2):
        buildId = r.string();
      default:
        r.skip(wire);
    }
  }
  return ExitFrame(
    module: file,
    buildId: buildId,
    relativePc: relPc ?? 0,
    symbol: function,
    symbolOffset: function == null ? null : (functionOffset ?? 0),
  );
}

/// A reader for the protobuf wire format, enough to walk a message and skip
/// what it does not want.
class _ProtoReader {
  _ProtoReader(this._bytes) : _end = _bytes.length;

  final Uint8List _bytes;
  final int _end;
  int _pos = 0;

  bool get done => _pos >= _end;

  (int, int) tag() {
    final key = varint();
    final field = key >> 3;
    if (field == 0) {
      throw FormatException('field number 0 at byte $_pos');
    }
    return (field, key & 7);
  }

  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (_pos >= _end) {
        throw FormatException('truncated varint at byte $_pos');
      }
      final b = _bytes[_pos++];
      result |= (b & 0x7f) << shift;
      if (b & 0x80 == 0) {
        return result;
      }
      shift += 7;
      if (shift >= 70) {
        throw FormatException('varint too long at byte $_pos');
      }
    }
  }

  Uint8List lengthDelimited() {
    final length = varint();
    // Compared as a remainder, not as a sum: a length near 2^63 would wrap
    // the sum negative and pass.
    if (length < 0 || length > _end - _pos) {
      throw FormatException('length $length past the end at byte $_pos');
    }
    final view = Uint8List.sublistView(_bytes, _pos, _pos + length);
    _pos += length;
    return view;
  }

  /// A string field, with the empty string (proto3's default) read as null.
  String? string() {
    final s = utf8.decode(lengthDelimited(), allowMalformed: true);
    return s.isEmpty ? null : s;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        _advance(8);
      case 2:
        lengthDelimited();
      case 5:
        _advance(4);
      default:
        throw FormatException('wire type $wire at byte $_pos');
    }
  }

  void _advance(int n) {
    if (n > _end - _pos) {
      throw FormatException('truncated field at byte $_pos');
    }
    _pos += n;
  }
}
