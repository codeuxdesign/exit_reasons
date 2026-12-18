import 'dart:ffi';
import 'dart:io';

import 'package:exit_reasons/exit_reasons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const ExampleApp());
}

/// Lists how earlier runs ended and offers ways to end this one.
class ExampleApp extends StatelessWidget {
  /// Creates the app.
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'exit_reasons',
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: const ExitsPage(),
  );
}

/// The page: the pending exits, and the buttons.
class ExitsPage extends StatefulWidget {
  /// Creates the page.
  const ExitsPage({super.key});

  @override
  State<ExitsPage> createState() => _ExitsPageState();
}

class _ExitsPageState extends State<ExitsPage> {
  static const _endings = MethodChannel('exit_reasons_example/endings');

  List<ExitRecord>? _exits;
  String? _phase;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final exits = await ExitReasons.pending();
    setState(() => _exits = exits);
  }

  Future<void> _acknowledge() async {
    final exits = _exits;
    if (exits == null || exits.isEmpty) {
      return;
    }
    await ExitReasons.acknowledge(exits);
    await _load();
  }

  Future<void> _setPhase(String? phase) async {
    await ExitReasons.setPhase(phase);
    setState(() => _phase = phase);
  }

  /// Calls libc's `abort`, which Android records as a native crash with a
  /// tombstone, and MetricKit as a crash diagnostic with `SIGABRT`.
  void _crashNative() {
    DynamicLibrary.process().lookupFunction<Void Function(), void Function()>(
      'abort',
    )();
  }

  @override
  Widget build(BuildContext context) {
    final exits = _exits;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Earlier runs'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (Platform.isIOS || Platform.isMacOS) ...[
            const Text(
              'MetricKit delivers a crash or hang diagnostic at the next '
              'launch (iOS 15 and later, macOS 12 and later; with the daily '
              'payload on iOS 14), with a count of 0, and the day\'s exit '
              'counts about once a day (on macOS from 26). Records appear '
              'after the delivery: open the app again, then refresh.',
            ),
          ] else if (!Platform.isAndroid) ...[
            const Text(
              'This platform reports nothing: the list is always empty.',
            ),
          ],
          if (exits == null) ...[
            const Center(child: CircularProgressIndicator()),
          ] else if (exits.isEmpty) ...[
            const Text('No unacknowledged exits.'),
          ] else ...[
            for (final exit in exits) ...[_ExitTile(exit)],
          ],
          const Divider(height: 32),
          FilledButton(
            onPressed: exits == null || exits.isEmpty ? null : _acknowledge,
            child: const Text('Acknowledge all'),
          ),
          const SizedBox(height: 16),
          Text('Phase: ${_phase ?? 'none'}'),
          Wrap(
            spacing: 8,
            children: [
              for (final phase in ['export', 'import', null]) ...[
                OutlinedButton(
                  onPressed: () => _setPhase(phase),
                  child: Text(phase ?? 'clear'),
                ),
              ],
            ],
          ),
          if (Platform.isAndroid) ...[
            const Divider(height: 32),
            const Text('End this run, then open the app again:'),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _endings.invokeMethod<void>('crash'),
                  child: const Text('Kotlin crash'),
                ),
                OutlinedButton(
                  onPressed: _crashNative,
                  child: const Text('Native crash'),
                ),
                OutlinedButton(
                  onPressed: () => _endings.invokeMethod<void>('hang'),
                  child: const Text('Hang (then tap)'),
                ),
                OutlinedButton(
                  onPressed: () => exit(3),
                  child: const Text('exit(3)'),
                ),
              ],
            ),
          ] else if (Platform.isIOS || Platform.isMacOS) ...[
            const Divider(height: 32),
            const Text(
              'End this run, or stall it, then open the app again. Run it '
              'without the debugger, which catches the crash first:',
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _crashNative,
                  child: const Text('abort()'),
                ),
                OutlinedButton(
                  onPressed: () => sleep(const Duration(seconds: 10)),
                  child: const Text('Hang 10 s'),
                ),
                OutlinedButton(
                  onPressed: () => exit(3),
                  child: const Text('exit(3)'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ExitTile extends StatelessWidget {
  const _ExitTile(this.exit);

  final ExitRecord exit;

  @override
  Widget build(BuildContext context) {
    final trace = exit.trace;
    final details = [
      '${exit.side.name} · ${exit.timestamp.toLocal()} · count ${exit.count}',
      'build ${exit.build ?? '?'} · phase ${exit.phase ?? 'none'}',
      'raw ${exit.rawReason}/${exit.rawStatus}/${exit.rawImportance}'
          '${exit.signal == null ? '' : ' · signal ${exit.signal}'}',
      if (exit.description != null) ...[exit.description!],
      if (trace != null) ...[
        '${trace.signalName ?? trace.threadName ?? ''}: '
            '${trace.frames.length} frames\n'
            '${trace.frames.take(5).join('\n')}',
      ],
    ];
    return ListTile(
      title: Text(exit.reason.wireName),
      subtitle: Text(details.join('\n')),
      isThreeLine: true,
    );
  }
}
