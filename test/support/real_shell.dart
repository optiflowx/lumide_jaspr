import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';

/// A [LumideShell] that runs real processes on this machine, as Lumide's
/// shell does.
class RealShell implements LumideShell {
  /// Answers to [run] by the command and its arguments, joined by spaces,
  /// instead of running it, such as `which jaspr`.
  final answers = <String, ProcessResult>{};
  final signals = <(int, LumideProcessSignal?)>[];
  final _processes = <int, io.Process>{};
  final _stdout = <void Function(int, String)>[];
  final _stderr = <void Function(int, String)>[];
  final _exit = <void Function(int, int)>[];

  @override
  Future<ProcessResult> run(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdin,
  }) async {
    if (answers[[command, ...arguments].join(' ')] case final answer?) {
      return answer;
    }

    final result = await io.Process.run(
      command,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    return ProcessResult(
      exitCode: result.exitCode,
      stdout: '${result.stdout}',
      stderr: '${result.stderr}',
    );
  }

  @override
  Future<int> spawn(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final process = await io.Process.start(
      command,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    final pid = process.pid;
    _processes[pid] = process;

    final output = Future.wait([
      process.stdout.transform(utf8.decoder).forEach((data) {
        for (final listener in List.of(_stdout)) {
          listener(pid, data);
        }
      }),
      process.stderr.transform(utf8.decoder).forEach((data) {
        for (final listener in List.of(_stderr)) {
          listener(pid, data);
        }
      }),
    ]);
    unawaited(
      process.exitCode.then((code) async {
        await output;
        _processes.remove(pid);
        for (final listener in List.of(_exit)) {
          listener(pid, code);
        }
      }),
    );
    return pid;
  }

  @override
  Future<void> writeStdin(int pid, String text) async {
    _processes[pid]?.stdin.write(text);
  }

  @override
  Future<bool> kill(int pid, {LumideProcessSignal? signal}) async {
    signals.add((pid, signal));
    return io.Process.killPid(pid, switch (signal) {
      LumideProcessSignal.interrupt => io.ProcessSignal.sigint,
      LumideProcessSignal.hangup => io.ProcessSignal.sighup,
      LumideProcessSignal.kill => io.ProcessSignal.sigkill,
      LumideProcessSignal.terminate || null => io.ProcessSignal.sigterm,
    });
  }

  @override
  LumideDisposable onStdout(void Function(int pid, String data) callback) =>
      _listen(_stdout, callback);

  @override
  LumideDisposable onStderr(void Function(int pid, String data) callback) =>
      _listen(_stderr, callback);

  @override
  LumideDisposable onExit(void Function(int pid, int exitCode) callback) =>
      _listen(_exit, callback);

  LumideDisposable _listen<T>(List<T> listeners, T callback) {
    listeners.add(callback);
    return LumideDisposable(() => listeners.remove(callback));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A Lumide host offering only [shell].
class RealShellHost implements LumideContext {
  RealShellHost(this.shell);

  @override
  final RealShell shell;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
