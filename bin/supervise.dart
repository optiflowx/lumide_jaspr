/// Runs `jaspr daemon` for the Jaspr plugin, and stops it when Lumide goes
/// away.
///
/// Usage: `dart supervise.dart <executable> [arguments...]`
///
/// Lines written to this process's stdin go on to the daemon, which reads
/// its requests there. However Lumide ends (quitting, crashing or being
/// force quit), the system closes that pipe, and the daemon is asked to shut
/// down; if it does not, its whole process tree is ended. SIGINT and
/// SIGTERM stop it the same way.
///
/// Uses `dart:io` only, so it runs on its own, without the plugin's
/// packages.
library;

import 'dart:async';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln('Usage: dart supervise.dart <executable> [arguments...]');
    exit(64);
  }

  final Process daemon;
  try {
    daemon = await Process.start(
      arguments.first,
      arguments.sublist(1),
      runInShell: Platform.isWindows,
    );
  } on ProcessException catch (error) {
    stderr.writeln(error.message);
    exit(127);
  }
  final forwarding = Future.wait([
    stdout.addStream(daemon.stdout),
    stderr.addStream(daemon.stderr),
  ]);

  final supervisor = _Supervisor(daemon);
  ProcessSignal.sigint.watch().listen((_) => supervisor.stop());
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen((_) => supervisor.stop());
  }
  stdin.listen(
    supervisor.forward,
    onDone: supervisor.stop,
    onError: (_) => supervisor.stop(),
  );

  final exitCode = await daemon.exitCode;
  await forwarding;
  exit(exitCode);
}

/// Stops the daemon the way the plugin would: a shutdown request first,
/// then an interrupt, then the whole process tree.
class _Supervisor {
  _Supervisor(this._daemon) {
    _daemon.stdin.done.catchError((Object _) {
      // The daemon exited and closed its input.
    });
  }

  final Process _daemon;
  bool _stopping = false;

  static const _shutdownRequest =
      '[{"method":"daemon.shutdown","id":"supervisor"}]\n';

  /// How long the daemon gets to stop its server, build and browser.
  static const _gracePeriod = Duration(seconds: 5);

  /// pub's `jaspr` launcher is a shell script that does not pass signals
  /// on, so its children are interrupted after this long.
  static const _escalateAfter = Duration(seconds: 2);
  static const _timeout = Duration(seconds: 5);

  void forward(List<int> data) {
    if (_stopping) {
      return;
    }

    try {
      _daemon.stdin.add(data);
    } catch (_) {
      // The daemon already exited.
    }
  }

  Future<void> stop() async {
    if (_stopping) return;
    _stopping = true;

    try {
      _daemon.stdin.write(_shutdownRequest);
      await _daemon.stdin.flush();
      await _daemon.stdin.close();
    } catch (_) {
      // The daemon already exited.
    }
    if (await _exitsWithin(_gracePeriod)) return;

    if (Platform.isWindows) {
      await _run('taskkill', ['/PID', '${_daemon.pid}', '/T', '/F']);
      return;
    }

    _daemon.kill(ProcessSignal.sigint);
    for (final child in await _childrenOf(_daemon.pid)) {
      Process.killPid(child, ProcessSignal.sigint);
    }
    if (await _exitsWithin(_escalateAfter)) return;

    // Collected before anything dies: an orphaned process moves to a new
    // parent and is no longer found below this one.
    final tree = await _descendantsOf(_daemon.pid);
    for (final process in tree.reversed) {
      Process.killPid(process, ProcessSignal.sigkill);
    }
    _daemon.kill(ProcessSignal.sigkill);
    await _exitsWithin(_timeout - _escalateAfter);
  }

  Future<bool> _exitsWithin(Duration duration) async {
    try {
      await _daemon.exitCode.timeout(duration);
      return true;
    } on TimeoutException {
      return false;
    }
  }

  static Future<List<int>> _descendantsOf(int root) async {
    final found = <int>[];
    var level = [root];
    while (level.isNotEmpty && found.length < 256) {
      final next = <int>[];
      for (final parent in level) {
        next.addAll(await _childrenOf(parent));
      }
      found.addAll(next);
      level = next;
    }
    return found;
  }

  static Future<List<int>> _childrenOf(int parent) async {
    final result = await _run('pgrep', ['-P', '$parent']);
    return [
      for (final line in '${result?.stdout ?? ''}'.split('\n'))
        ?int.tryParse(line.trim()),
    ];
  }

  static Future<ProcessResult?> _run(
    String executable,
    List<String> arguments,
  ) async {
    try {
      return await Process.run(executable, arguments);
    } on ProcessException {
      return null;
    }
  }
}
