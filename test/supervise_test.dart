@TestOn('posix')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

/// Runs `bin/supervise.dart` over shell scripts standing in for
/// `jaspr daemon`, each with a `sleep` grandchild like the daemon's server.
void main() {
  late Directory folder;
  late String marker;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('lumide_jaspr_supervise');
    marker = '${7000 + Random().nextInt(2000)}.${Random().nextInt(1000)}';
  });

  tearDown(() async {
    await Process.run('pkill', ['-KILL', '-f', 'sleep $marker']);
    await folder.delete(recursive: true);
  });

  Future<(Process, Stream<String>)> supervise(String script) async {
    final daemon = File('${folder.path}/jaspr');
    await daemon.writeAsString(script);
    await Process.run('chmod', ['+x', daemon.path]);

    final process = await Process.start(Platform.resolvedExecutable, [
      'bin/supervise.dart',
      daemon.path,
    ]);
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    await lines.firstWhere((line) => line == 'ready');
    return (process, lines);
  }

  Future<bool> sleepRuns() async {
    final result = await Process.run('pgrep', ['-f', 'sleep $marker']);
    return result.exitCode == 0;
  }

  test('passes requests on to the daemon', () async {
    final (process, lines) = await supervise('''
#!/bin/sh
echo ready
while read line; do
  echo "got \$line"
  case "\$line" in *daemon.shutdown*) exit 0;; esac
done
''');

    process.stdin.writeln('[{"method":"client.restart","id":"1"}]');
    final reply = await lines.firstWhere((line) => line.startsWith('got '));
    await process.stdin.close();

    expect(reply, 'got [{"method":"client.restart","id":"1"}]');
    expect(await process.exitCode, 0);
  });

  test('asks the daemon to shut down when Lumide goes away', () async {
    final (process, _) = await supervise('''
#!/bin/sh
sleep $marker &
child=\$!
echo ready
while read line; do
  case "\$line" in *daemon.shutdown*) kill \$child; exit 0;; esac
done
''');
    expect(await sleepRuns(), isTrue);

    await process.stdin.close();

    expect(await process.exitCode.timeout(const Duration(seconds: 4)), 0);
    expect(await sleepRuns(), isFalse);
  });

  test('ends the whole tree of a daemon that does not stop', () async {
    final (process, _) = await supervise('''
#!/bin/sh
trap '' INT TERM
exec 0</dev/null
sleep $marker &
echo ready
wait
''');
    expect(await sleepRuns(), isTrue);

    await process.stdin.close();
    await process.exitCode.timeout(const Duration(seconds: 15));
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(await sleepRuns(), isFalse);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
