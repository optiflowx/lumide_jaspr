import 'dart:async';
import 'dart:convert';

import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/line_buffer.dart';
import 'package:lumide_jaspr/src/services/log_service.dart';
import 'package:lumide_jaspr/src/services/plugin_files.dart';
import 'package:lumide_jaspr/src/services/process_hub.dart';
import 'package:lumide_jaspr/src/services/sdk_manager.dart';

/// A parsed event from the Jaspr daemon JSON protocol.
class JasprDaemonEvent {
  const JasprDaemonEvent({
    required this.name,
    this.params = const {},
  });

  final String name;
  final Map<String, dynamic> params;

  /// The name given to replies to requests sent to the daemon, such as
  /// `daemon.shutdown`. Their params are the whole reply.
  static const String response = 'daemon.response';

  factory JasprDaemonEvent.log(String message) {
    return JasprDaemonEvent(
      name: 'daemon.log',
      params: {'message': message},
    );
  }
}

/// Parses a single stdout/stderr line from `jaspr daemon`.
///
/// Lines that are JSON arrays like `[{event, params}]` become structured
/// events; everything else becomes a `daemon.log` event.
JasprDaemonEvent? parseDaemonLine(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) return null;

  if (trimmed.startsWith('[{') && trimmed.endsWith('}]')) {
    try {
      final json = jsonDecode(trimmed);
      if (json is List && json.isNotEmpty) {
        final first = json.first;
        if (first is Map) {
          final map = Map<String, dynamic>.from(first);
          final eventName = map['event']?.toString();
          if (eventName == null && map.containsKey('id')) {
            return JasprDaemonEvent(
              name: JasprDaemonEvent.response,
              params: map,
            );
          }
          if (eventName != null && eventName.isNotEmpty) {
            final params = map['params'];
            return JasprDaemonEvent(
              name: eventName,
              params: params is Map
                  ? Map<String, dynamic>.from(params)
                  : const {},
            );
          }
        }
      }
    } catch (_) {}
  }

  return JasprDaemonEvent.log(trimmed);
}

typedef JasprDaemonEventHandler = Future<void> Function(JasprDaemonEvent event);

/// Spawns and manages a `jaspr daemon` process.
///
/// The daemon runs through Lumide's shell, so the plugin's shell
/// permissions apply. Stopping asks the daemon to shut down, which ends its
/// server, build_runner and Chrome, and only then ends the whole process
/// tree, so nothing is left holding the ports.
///
/// It runs under `bin/supervise.dart`, which stops it when Lumide goes away
/// without deactivating the plugin, such as when it crashes.
class ServeDaemonService {
  ServeDaemonService({
    required this.sdkManager,
    required this.logService,
    required this.processHub,
    this.escalateAfter = const Duration(seconds: 2),
    this.killTimeout = const Duration(seconds: 5),
    Future<String?> Function()? findSupervisor,
  }) : _findSupervisor = findSupervisor ?? _findSupervisorScript;

  static Future<String?> _findSupervisorScript() => pluginFile(scriptSupervise);

  final SdkManager sdkManager;
  final LogService logService;
  final ProcessHub processHub;

  /// How long an interrupted daemon gets before its children are
  /// interrupted too.
  final Duration escalateAfter;

  /// How long an interrupted daemon gets before its whole process tree is
  /// killed.
  final Duration killTimeout;

  /// The request that asks the daemon to stop its server, build and
  /// browser, and exit.
  static const String shutdownRequest =
      '[{"method":"daemon.shutdown","id":"shutdown"}]\n';

  final Future<String?> Function() _findSupervisor;
  Future<String?>? _supervisor;

  HostProcess? _process;
  bool get isRunning => _process != null;

  /// Requests sent with [request] that have no reply yet, by id.
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  int _nextRequestId = 0;

  JasprDaemonEventHandler? onEvent;
  void Function(int? exitCode)? onExit;

  Future<void> start({
    required String workingDirectory,
    List<String> args = const [],
    Map<String, String>? environment,
  }) async {
    if (isRunning) {
      throw StateError('Jaspr daemon is already running');
    }

    final cmd = await sdkManager.getJasprCommand();
    final processArgs = [...cmd.sublist(1), 'daemon', ...args];

    logService.info(
      'Starting: ${cmd.first} ${processArgs.join(' ')} (cwd: $workingDirectory)',
    );

    final supervisor = await _supervisorScript();
    final dart = switch (supervisor) {
      null => const <String>[],
      _ => await sdkManager.getDartCommand(),
    };
    final process = await processHub.spawn(
      switch (supervisor) {
        null => cmd.first,
        _ => dart.first,
      },
      [
        if (supervisor != null) ...[
          ...dart.sublist(1),
          supervisor,
          cmd.first,
        ],
        ...processArgs,
      ],
      workingDirectory: workingDirectory,
      environment: environment,
    );
    _process = process;

    final stdoutLines = LineBuffer();
    final stderrLines = LineBuffer();
    final output = Future.wait([
      process.stdout.forEach(
        (chunk) => stdoutLines.add(chunk).forEach(_handleLine),
      ),
      process.stderr.forEach(
        (chunk) => stderrLines.add(chunk).forEach(_handleLine),
      ),
    ]);
    unawaited(
      process.exitCode.then((code) async {
        await output;
        [...stdoutLines.close(), ...stderrLines.close()].forEach(_handleLine);
        _finish(process, code);
      }),
    );
  }

  /// The script the daemon runs under; null to run it directly when the
  /// script is missing.
  Future<String?> _supervisorScript() async {
    final script = await (_supervisor ??= _findSupervisor());
    if (script == null) {
      logService.warn(
        'Cannot find $scriptSupervise; the Jaspr daemon keeps running if '
        'Lumide quits without stopping it.',
      );
    }
    return script;
  }

  /// Hands the event on [line] to [onEvent], and a reply to the [request]
  /// waiting for it. Events are not awaited one after the other, so a
  /// debugger attaching does not hold up output, and a failing handler is
  /// logged rather than ending the plugin.
  void _handleLine(String line) {
    final event = parseDaemonLine(line);
    if (event == null) {
      return;
    }

    if (event.name == JasprDaemonEvent.response) {
      final id = event.params['id']?.toString();
      _pending.remove(id)?.complete(event.params);
    }

    final handler = onEvent;
    if (handler == null) {
      return;
    }

    unawaited(
      Future.sync(() => handler(event)).catchError((Object e, StackTrace st) {
        logService.error('Failed to handle daemon event ${event.name}', e, st);
      }),
    );
  }

  /// Reports the end of [process], unless a newer daemon replaced it.
  void _finish(HostProcess process, int? code) {
    if (!identical(_process, process)) {
      return;
    }

    _process = null;
    for (final reply in _pending.values) {
      reply.completeError(StateError('The Jaspr daemon exited'));
    }
    _pending.clear();
    onExit?.call(code);
  }

  /// Sends [method] with [params] to the daemon, and returns its reply:
  /// `result` or `error`, as the daemon answers. Throws when the daemon is
  /// not running, exits first, or does not answer within [timeout].
  Future<Map<String, dynamic>> request(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final process = _process;
    if (process == null) {
      throw StateError('The Jaspr daemon is not running');
    }

    final id = 'lumide.${_nextRequestId++}';
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    final line = jsonEncode([
      {'method': method, 'id': id, 'params': params},
    ]);
    if (!await process.write('$line\n')) {
      _pending.remove(id);
      throw StateError('Could not send $method to the Jaspr daemon');
    }

    try {
      return await reply.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      rethrow;
    }
  }

  /// Requests a graceful daemon shutdown, and ends the daemon's process tree
  /// when it is still running after [timeout].
  Future<void> shutdown({Duration timeout = const Duration(seconds: 5)}) async {
    final process = _process;
    if (process == null) return;

    final sent = await process.write(shutdownRequest);
    if (!sent) {
      logService.warn('Failed to write daemon.shutdown');
    }

    if (await _exitsWithin(process, timeout)) {
      return;
    }

    logService.warn('Jaspr daemon did not shut down; stopping its processes');
    await _stopTree(process, escalateAfter, killTimeout);
  }

  /// Ends the daemon's whole process tree without waiting for it to shut
  /// down.
  Future<void> kill() async {
    final process = _process;
    if (process == null) return;

    await _stopTree(
      process,
      const Duration(milliseconds: 500),
      const Duration(seconds: 1),
    );
  }

  Future<void> _stopTree(
    HostProcess process,
    Duration escalateAfter,
    Duration timeout,
  ) async {
    await process.stop(escalateAfter: escalateAfter, timeout: timeout);

    // Lumide may report the exit late, or not at all for a process it lost.
    if (!await _exitsWithin(process, const Duration(milliseconds: 300))) {
      _finish(process, null);
    }
  }

  Future<bool> _exitsWithin(HostProcess process, Duration duration) async {
    try {
      await process.exitCode.timeout(duration);
      return true;
    } on TimeoutException {
      return false;
    }
  }

  /// Stops the daemon within about four seconds: Lumide waits five for a
  /// plugin to deactivate.
  Future<void> dispose() async {
    final process = _process;
    if (process != null) {
      await process.write(shutdownRequest);
      if (!await _exitsWithin(process, const Duration(milliseconds: 1500))) {
        await _stopTree(
          process,
          const Duration(milliseconds: 500),
          const Duration(milliseconds: 1500),
        );
      }
    }
    processHub.dispose();
  }
}
