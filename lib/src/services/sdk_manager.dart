import 'dart:io';

import 'package:lumide_api/lumide_api.dart';

class SdkManager {
  final LumideContext context;

  SdkManager(
    this.context, {
    this.missingRecheck = const Duration(seconds: 30),
  });

  /// How long a command that was not found is remembered before looking
  /// again, so installing it takes effect without restarting Lumide.
  final Duration missingRecheck;

  List<String>? _resolvedJasprCommand;
  List<String>? _resolvedDartCommand;
  DateTime? _jasprMissingSince;
  DateTime? _dartMissingSince;

  /// Resolves the `jaspr` CLI to an absolute command list.
  Future<List<String>> getJasprCommand() async {
    if (_resolvedJasprCommand case final command?
        when !_isStale(_jasprMissingSince)) {
      return command;
    }

    final resolved = await _resolveViaShell('jaspr');
    _jasprMissingSince = switch (resolved) {
      null => DateTime.now(),
      _ => null,
    };
    final command = [resolved ?? 'jaspr'];
    _resolvedJasprCommand = command;
    return command;
  }

  Future<List<String>> getDartCommand() async {
    if (_resolvedDartCommand case final command?
        when !_isStale(_dartMissingSince)) {
      return command;
    }

    final resolved = await _resolveViaShell('dart');
    _dartMissingSince = switch (resolved) {
      null => DateTime.now(),
      _ => null,
    };
    final command = [resolved ?? 'dart'];
    _resolvedDartCommand = command;
    return command;
  }

  bool _isStale(DateTime? missingSince) =>
      missingSince != null &&
      DateTime.now().difference(missingSince) >= missingRecheck;

  Future<String?> _resolveViaShell(String command) async {
    try {
      final whichCmd = Platform.isWindows ? 'where' : 'which';
      final result = await context.shell.run(whichCmd, [command]);
      if (result.exitCode == 0) {
        final lines = result.stdout
            .toString()
            .trim()
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();

        if (lines.isEmpty) return null;

        if (Platform.isWindows) {
          const winExts = ['.exe', '.bat', '.cmd'];
          for (final line in lines) {
            final lower = line.toLowerCase();
            if (winExts.any((ext) => lower.endsWith(ext))) {
              return line;
            }
          }
          return null;
        }

        return lines.first;
      }
    } catch (_) {}
    return null;
  }

  void clearCache() {
    _resolvedJasprCommand = null;
    _resolvedDartCommand = null;
    _jasprMissingSince = null;
    _dartMissingSince = null;
  }

  /// Runs `jaspr --version` and says what it found: the version, no CLI,
  /// or why it couldn't tell.
  ///
  /// When `which` can't find jaspr, this still runs plain `jaspr`, which
  /// Lumide resolves on its own.
  Future<JasprCliStatus> checkJasprCli() async {
    final command = await getJasprCommand();
    final (exitCode, stdout, stderr) = await context.shell
        .run(command.first, [...command.sublist(1), '--version'])
        .then<(int?, String, String)>(
          (result) => (
            result.exitCode,
            result.stdout.toString().trim(),
            result.stderr.toString().trim(),
          ),
        )
        .catchError((Object error) => (null, '', error.toString()));
    if (exitCode == null) {
      if (_isRestrictedMode(stderr)) {
        return const JasprCliFailed(JasprCliStatus.restrictedModeMessage);
      }
      return JasprCliFailed(_couldNotRun(_shortReason(stderr)));
    }

    final notFound =
        exitCode == 127 ||
        (exitCode == 255 && stderr.contains('Executable not found'));
    if (notFound) {
      return const JasprCliMissing();
    }
    if (exitCode != 0) {
      final details = switch (stderr) {
        '' => stdout,
        _ => stderr,
      };
      final reason = switch (details) {
        '' => 'it exited with code $exitCode',
        _ => _shortReason(details),
      };
      return JasprCliFailed(_couldNotRun(reason));
    }
    if (stdout.isEmpty) {
      return JasprCliFailed(_couldNotRun('it printed no version'));
    }

    // Typical: "jaspr_cli version: 0.21.0" or bare "0.21.0"
    final match = RegExp(r'(\d+\.\d+\.\d+(?:[-+][\w.]+)?)').firstMatch(stdout);
    return JasprCliFound(match?.group(1) ?? stdout.split(RegExp(r'\s+')).last);
  }

  /// The installed jaspr CLI's version, or null when [checkJasprCli] found
  /// none or failed.
  Future<String?> getJasprVersion() async => switch (await checkJasprCli()) {
    JasprCliFound(:final version) => version,
    _ => null,
  };

  static bool _isRestrictedMode(String text) {
    return text.contains('Restricted Mode') ||
        text.contains('JSON-RPC error 403');
  }

  static String _couldNotRun(String reason) =>
      "Couldn't run `jaspr --version`: $reason";

  /// The first line of [text], without the prefixes errors carry.
  static String _shortReason(String text) {
    final firstLine = text.trim().split('\n').first.trim();
    final reason = firstLine
        .replaceFirst(RegExp(r'^JSON-RPC error -?\d+( \([^)]*\))?: '), '')
        .replaceFirst(RegExp(r'^\w*(Exception|Error): '), '');
    if (reason.length <= 160) {
      return reason;
    }
    return '${reason.substring(0, 157)}...';
  }
}

/// What looking for the Jaspr CLI found.
sealed class JasprCliStatus {
  const JasprCliStatus();

  static const String missingMessage =
      'The Jaspr CLI is not installed. Run `dart pub global activate '
      'jaspr_cli`, then try again.';

  static const String restrictedModeMessage =
      "Lumide is in Restricted Mode, so it can't run jaspr. Trust this "
      'workspace, then try again.';

  /// What to tell the user when the CLI can't be used, or null when it
  /// can.
  String? get problem;
}

/// The CLI is installed, at [version].
final class JasprCliFound extends JasprCliStatus {
  const JasprCliFound(this.version);

  final String version;

  @override
  String? get problem => null;
}

/// The CLI is not installed.
final class JasprCliMissing extends JasprCliStatus {
  const JasprCliMissing();

  @override
  String get problem => JasprCliStatus.missingMessage;
}

/// Running the CLI failed for another reason, which [message] tells.
final class JasprCliFailed extends JasprCliStatus {
  const JasprCliFailed(this.message);

  final String message;

  @override
  String get problem => message;
}

/// Compares dotted semantic versions; returns negative if [a] < [b].
int compareSemver(String a, String b) {
  List<int> parts(String v) {
    final core = v.split(RegExp(r'[-+]')).first;
    return core.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  }

  final ap = parts(a);
  final bp = parts(b);
  final len = ap.length > bp.length ? ap.length : bp.length;
  for (var i = 0; i < len; i++) {
    final av = i < ap.length ? ap[i] : 0;
    final bv = i < bp.length ? bp[i] : 0;
    if (av != bv) return av.compareTo(bv);
  }
  return 0;
}
