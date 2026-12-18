import 'dart:convert';
import 'dart:typed_data';

import 'package:exit_reasons_android/src/tombstone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('takes the crashing thread, its frames and the signal name', () {
    final tombstone = _message([
      _varintField(5, 4000), // pid
      _varintField(6, 4011), // tid: the crashing thread
      _bytesField(
          10,
          _message([
            _varintField(1, 11),
            _stringField(2, 'SIGSEGV'),
            _stringField(4, 'SEGV_MAPERR'),
            _fixed64Field(9, 0xdead), // a field to skip, wire type 1
          ])),
      _stringField(14, 'abort: /data/user/0/a.b/files/secret.txt'),
      _bytesField(16, _threadEntry(4000, 'main', [_frame(0x10, 'idle', 4)])),
      _bytesField(
          16,
          _threadEntry(4011, 'ui', [
            _frame(0x1234, 'crash_here', 8,
                file: '/data/app/~~x==/a.b-y==/lib/arm64/libapp.so',
                buildId: 'abc123'),
            _frame(0x5678, null, 0, file: '/apex/libc.so'),
          ])),
      _fixed32Field(22, 4096), // page_size as a fixed32, to skip wire type 5
    ]);

    final trace = crashingThreadOfTombstone(tombstone)!;
    expect(trace.threadName, 'ui');
    expect(trace.signalName, 'SIGSEGV');
    expect(trace.frames, hasLength(2));
    final top = trace.frames.first;
    expect(top.relativePc, 0x1234);
    expect(top.symbol, 'crash_here');
    expect(top.symbolOffset, 8);
    expect(top.module, '/data/app/~~x==/a.b-y==/lib/arm64/libapp.so');
    expect(top.moduleName, 'libapp.so');
    expect(top.buildId, 'abc123');
    final second = trace.frames[1];
    expect(second.symbol, isNull, reason: 'proto3 empty string is absent');
    expect(second.symbolOffset, isNull);
    expect(second.buildId, isNull);
  });

  test('a tombstone without the crashing thread gives no trace', () {
    final tombstone = _message([
      _varintField(6, 99),
      _bytesField(16, _threadEntry(1, 'main', [_frame(1, 'f', 0)])),
    ]);
    expect(crashingThreadOfTombstone(tombstone), isNull);
  });

  test('truncated bytes are a FormatException, not a wrong answer', () {
    final tombstone = _message([
      _varintField(6, 1),
      _bytesField(16, _threadEntry(1, 'main', [_frame(1, 'f', 0)])),
    ]);
    final cut = Uint8List.sublistView(tombstone, 0, tombstone.length - 3);
    expect(() => crashingThreadOfTombstone(cut), throwsFormatException);
  });

  test('a length that would wrap past 2^63 is a FormatException', () {
    final bytes = Uint8List.fromList([
      (10 << 3) | 2, // field 10, length-delimited
      0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f, // ~2^63
    ]);
    expect(() => crashingThreadOfTombstone(bytes), throwsFormatException);
  });

  test('a deprecated group wire type is a FormatException', () {
    expect(
      () => crashingThreadOfTombstone(Uint8List.fromList([(7 << 3) | 3])),
      throwsFormatException,
    );
  });
}

// A minimal protobuf writer, enough to build tombstones in the shape of
// tombstone.proto.

Uint8List _message(List<List<int>> fields) =>
    Uint8List.fromList([for (final f in fields) ...f]);

List<int> _varint(int v) {
  final out = <int>[];
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.add(v);
  return out;
}

List<int> _varintField(int field, int v) =>
    [..._varint(field << 3), ..._varint(v)];

List<int> _bytesField(int field, List<int> bytes) =>
    [..._varint((field << 3) | 2), ..._varint(bytes.length), ...bytes];

List<int> _stringField(int field, String s) =>
    _bytesField(field, utf8.encode(s));

List<int> _fixed64Field(int field, int v) => [
      ..._varint((field << 3) | 1),
      for (var i = 0; i < 8; i++) (v >> (8 * i)) & 0xff,
    ];

List<int> _fixed32Field(int field, int v) => [
      ..._varint((field << 3) | 5),
      for (var i = 0; i < 4; i++) (v >> (8 * i)) & 0xff,
    ];

List<int> _frame(
  int relPc,
  String? function,
  int offset, {
  String? file,
  String? buildId,
}) =>
    _message([
      _varintField(1, relPc),
      _varintField(2, relPc + 0x7000000000), // pc
      _varintField(3, 0x7ff0000000), // sp
      if (function != null) _stringField(4, function),
      _varintField(5, offset),
      if (file != null) _stringField(6, file),
      if (buildId != null) _stringField(8, buildId),
    ]);

List<int> _threadEntry(int id, String name, List<List<int>> frames) =>
    _message([
      _varintField(1, id),
      _bytesField(
          2,
          _message([
            _varintField(1, id),
            _stringField(2, name),
            _bytesField(
                3, _message([_stringField(1, 'x0'), _varintField(2, 7)])),
            for (final f in frames) _bytesField(4, f),
            _bytesField(5, _message([_stringField(1, 'x0')])), // memory_dump
          ])),
    ]);
