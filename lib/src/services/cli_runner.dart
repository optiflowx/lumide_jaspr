import 'dart:async';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/services/output_writer.dart';
import 'package:lumide_jaspr/src/services/process_hub.dart';
import 'package:lumide_jaspr/src/services/sdk_manager.dart';

/// How a run of the `jaspr` CLI ended.
class CliRun {
  const CliRun({required this.exitCode, this.output = '', this.errors = ''});

  final int exitCode;

  /// What the CLI printed, its last [CliRunner.keptOutput] characters.
  final String output;

  /// What the CLI printed to stderr, its last [CliRunner.keptOutput]
  /// characters.
  final String errors;

  bool get succeeded => exitCode == 0;

  /// The last lines the CLI printed, to explain a failure of `jaspr
  /// [command]`: its errors when it printed any, rather than the usage it
  /// prints after them, without log prefixes, colors and empty lines.
  String failureOf(String command, {int lines = 4}) {
    final printed = switch (meaningfulLines(errors)) {
      [] => meaningfulLines(output),
      final errors => errors,
    };
    if (printed.isEmpty) {
      return 'jaspr $command exited with code $exitCode.';
    }

    final start = switch (printed.length > lines) {
      true => printed.length - lines,
      false => 0,
    };
    return printed.sublist(start).join('\n');
  }

  /// The command pub suggests to make the packages resolve, such as `dart
  /// pub add jaspr_router:^0.10.0`, or null when it suggests none.
  String? get suggestedCommand {
    final suggestion = RegExp(r'^\* Try .*?: ((?:dart|flutter) pub \S.*)$');
    for (final line in meaningfulLines('$errors\n$output')) {
      if (suggestion.firstMatch(line) case final match?) {
        return match.group(1);
      }
    }

    return null;
  }
}

/// [text] without its ANSI escape codes, such as colors.
String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;?]*[A-Za-z]'), '');

/// The lines of [text] with something to say: without ANSI codes, the
/// `[ERROR] ` and `[WARNING] ` prefixes the CLI logs with, and empty lines.
List<String> meaningfulLines(String text) => [
  for (final line in stripAnsi(text).split('\n'))
    if (line.replaceFirst(_logPrefix, '').trim() case final meaningful
        when meaningful.isNotEmpty)
      meaningful,
];

final _logPrefix = RegExp(r'^\s*\[(?:ERROR|WARNING)\]\s?');

/// Runs the `jaspr` CLI through Lumide's shell, writing its output to an
/// output channel as it comes, so long commands such as `jaspr create`
/// show their progress.
class CliRunner {
  CliRunner({required this.sdkManager, required this.processHub});

  /// How much of the output a [CliRun] keeps.
  static const int keptOutput = 64 * 1024;

  final SdkManager sdkManager;
  final ProcessHub processHub;

  /// Runs `jaspr` with [args], or [command] instead of `jaspr`, such as
  /// `dart`.
  Future<CliRun> run(
    List<String> args, {
    required String? workingDirectory,
    required LumideOutputChannel output,
    List<String>? command,
  }) async {
    command ??= await sdkManager.getJasprCommand();
    final process = await processHub.spawn(
      command.first,
      [...command.sublist(1), ...args],
      workingDirectory: workingDirectory,
    );

    final writer = OutputWriter(output);
    final printed = StringBuffer();
    final errors = StringBuffer();
    void collect(String chunk, {bool isError = false}) {
      writer.add(chunk);
      for (final buffer in [printed, if (isError) errors]) {
        buffer.write(chunk);
        if (buffer.length > 2 * keptOutput) {
          final kept = _tail(buffer.toString());
          buffer
            ..clear()
            ..write(kept);
        }
      }
    }

    await Future.wait([
      process.stdout.forEach(collect),
      process.stderr.forEach((chunk) => collect(chunk, isError: true)),
    ]);
    final exitCode = await process.exitCode;
    await writer.close();

    return CliRun(
      exitCode: exitCode,
      output: _tail(printed.toString()),
      errors: _tail(errors.toString()),
    );
  }

  static String _tail(String text) => switch (text.length > keptOutput) {
    true => text.substring(text.length - keptOutput),
    false => text,
  };
}
