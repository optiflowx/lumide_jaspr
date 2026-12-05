@TestOn('posix')
library;

import 'dart:io' as io;
import 'dart:math';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/real_shell.dart';

/// Real processes standing in for `jaspr daemon`: each starts a `sleep`
/// grandchild, as the daemon starts its server, build_runner and Chrome.
void main() {
  late io.Directory folder;
  late RealShell shell;
  late String marker;

  setUp(() async {
    folder = await io.Directory.systemTemp.createTemp('lumide_jaspr_tree');
    shell = RealShell();
    marker = '${7000 + Random().nextInt(2000)}.${Random().nextInt(1000)}';
  });

  tearDown(() async {
    await io.Process.run('pkill', ['-KILL', '-f', 'sleep $marker']);
    await folder.delete(recursive: true);
  });

  Future<ServeDaemonService> daemonRunning(String script) async {
    final jaspr = io.File('${folder.path}/jaspr');
    await jaspr.writeAsString(script);
    await io.Process.run('chmod', ['+x', jaspr.path]);
    shell.answers['which jaspr'] = ProcessResult(
      exitCode: 0,
      stdout: '${jaspr.path}\n',
      stderr: '',
    );

    final daemon = ServeDaemonService(
      sdkManager: SdkManager(RealShellHost(shell)),
      logService: LogService((_) {}),
      processHub: ProcessHub(shell),
      escalateAfter: const Duration(milliseconds: 300),
      killTimeout: const Duration(seconds: 1),
    );
    final connected = <String>[];
    daemon.onEvent = (event) async => connected.add(event.name);
    await daemon.start(workingDirectory: folder.path);
    while (connected.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return daemon;
  }

  Future<bool> sleepRuns() async {
    final result = await io.Process.run('pgrep', ['-f', 'sleep $marker']);
    return result.exitCode == 0;
  }

  test('a daemon that shuts down ends its children itself', () async {
    final daemon = await daemonRunning('''
#!/bin/sh
sleep $marker &
child=\$!
echo '[{"event":"daemon.connected","params":{}}]'
while read line; do
  case "\$line" in *daemon.shutdown*) kill \$child; exit 0;; esac
done
''');
    final exits = <int?>[];
    daemon.onExit = exits.add;
    expect(await sleepRuns(), isTrue);

    await daemon.shutdown();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(exits, [0]);
    expect(shell.signals, isEmpty);
    expect(await sleepRuns(), isFalse);
  });

  test(
    'a daemon that ignores shutdown and signals loses its whole tree',
    () async {
      final daemon = await daemonRunning('''
#!/bin/sh
trap '' INT TERM
sleep $marker &
echo '[{"event":"daemon.connected","params":{}}]'
wait
''');
      expect(await sleepRuns(), isTrue);

      await daemon.shutdown(timeout: const Duration(milliseconds: 300));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(daemon.isRunning, isFalse);
      expect(await sleepRuns(), isFalse);
    },
  );
}
