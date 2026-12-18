import 'package:exit_reasons_android/src/anr_trace.dart';
import 'package:flutter_test/flutter_test.dart';

const _trace = '''
----- pid 12345 at 2026-12-18 10:00:00.000000000+0100 -----
Cmd line: design.codeux.example
Build fingerprint: 'google/x/y:14/AP1A/1:user/release-keys'

DALVIK THREADS (3):
"Signal Catcher" daemon prio=10 tid=4 Runnable
  | group="system" sCount=0 ucsCount=0 flags=0 obj=0x12c80000 self=0xb400
  native: #00 pc 00000000005a1234  /apex/com.android.art/lib64/libart.so (art::DumpNativeStack+100) (BuildId: aa11)

"main" prio=5 tid=1 Sleeping
  | group="main" sCount=1 ucsCount=0 flags=1 obj=0x72a9f000 self=0xb400
  | sysTid=12345 nice=-10 cgrp=top-app sched=0/0 handle=0x7b
  | held mutexes=
  native: #00 pc 000000000004f1c8  /apex/com.android.runtime/lib64/bionic/libc.so (syscall+24) (BuildId: 4e8e)
  native: #01 pc 0000000000123abc  /data/app/~~r4nd==/design.codeux.example-x==/lib/arm64/libapp.so (BuildId: beef)
  native: #02 pc 0000000000000abc  [anon:dalvik-jit-code-cache]
  at java.lang.Thread.sleep(Native method)
  - sleeping on <0x0b3ea3a8> (a java.lang.Object)
  at design.codeux.example.MainActivity.onCreate(MainActivity.kt:20)
  - locked <0x01234567> (a /data/user/0/design.codeux.example/files/note.txt)

"main" prio=5 tid=1 Native
  at a.second.process.Dump(Dump.java:1)
''';

void main() {
  test('takes the first main thread and only its frames', () {
    final trace = mainThreadOfAnrTrace(_trace)!;
    expect(trace.threadName, 'main');
    expect(trace.frames.map((f) => f.toString()), [
      'pc 000000000004f1c8  /apex/com.android.runtime/lib64/bionic/libc.so '
          '(syscall+24) (BuildId: 4e8e)',
      'pc 0000000000123abc  /data/app/~~r4nd==/design.codeux.example-x==/lib/'
          'arm64/libapp.so (BuildId: beef)',
      'pc 0000000000000abc  [anon:dalvik-jit-code-cache]',
      'at java.lang.Thread.sleep(Native method)',
      'at design.codeux.example.MainActivity.onCreate(MainActivity.kt:20)',
    ]);
  });

  test('reads a native frame into its parts', () {
    final frame = mainThreadOfAnrTrace(_trace)!.frames.first;
    expect(frame.relativePc, 0x4f1c8);
    expect(frame.module, '/apex/com.android.runtime/lib64/bionic/libc.so');
    expect(frame.moduleName, 'libc.so');
    expect(frame.symbol, 'syscall');
    expect(frame.symbolOffset, 24);
    expect(frame.buildId, '4e8e');
  });

  test('a native frame with no symbol has neither symbol nor offset', () {
    final frame = mainThreadOfAnrTrace(_trace)!.frames[1];
    expect(frame.symbol, isNull);
    expect(frame.symbolOffset, isNull);
    expect(frame.buildId, 'beef');
    expect(frame.moduleName, 'libapp.so');
  });

  test('reads a Java frame into its method and source', () {
    final frame = mainThreadOfAnrTrace(_trace)!.frames.last;
    expect(frame.symbol, 'design.codeux.example.MainActivity.onCreate');
    expect(frame.source, 'MainActivity.kt:20');
    expect(frame.module, isNull);
  });

  test('a trace with no main thread gives none', () {
    expect(mainThreadOfAnrTrace('"Signal Catcher" daemon prio=10\n'), isNull);
    expect(mainThreadOfAnrTrace(''), isNull);
  });
}
