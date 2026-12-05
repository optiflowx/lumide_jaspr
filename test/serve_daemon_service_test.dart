import 'dart:async';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  late FakeHost host;
  late ServeDaemonService daemon;
  final events = <JasprDaemonEvent>[];
  final exits = <int?>[];

  Future<void> pump() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  setUp(() {
    events.clear();
    exits.clear();
    host = FakeHost();
    daemon =
        ServeDaemonService(
            sdkManager: SdkManager(host),
            logService: LogService((_) {}),
            processHub: ProcessHub(
              host.shell,
              exitGrace: Duration.zero,
              isWindows: false,
            ),
            escalateAfter: const Duration(milliseconds: 50),
            killTimeout: const Duration(milliseconds: 100),
            findSupervisor: () async => null,
          )
          ..onEvent = (event) async {
            events.add(event);
          }
          ..onExit = exits.add;
  });

  test('starts jaspr daemon through Lumide\'s shell', () async {
    await daemon.start(workingDirectory: '/work', args: ['--release']);

    expect(host.shell.spawned, [
      ['/fake/bin/jaspr', 'daemon', '--release'],
    ]);
    expect(daemon.isRunning, isTrue);
  });

  test('runs the daemon under the supervisor when it is found', () async {
    daemon = ServeDaemonService(
      sdkManager: SdkManager(host),
      logService: LogService((_) {}),
      processHub: ProcessHub(host.shell),
      findSupervisor: () async => '/plugin/bin/supervise.dart',
    );

    await daemon.start(workingDirectory: '/work');

    expect(host.shell.spawned, [
      ['dart', '/plugin/bin/supervise.dart', '/fake/bin/jaspr', 'daemon'],
    ]);
  });

  test('splits output chunks into daemon events', () async {
    await daemon.start(workingDirectory: '/work');

    host.shell
      ..emitStdout(100, '[{"event":"daemon.connected","params":{}}]\n[{"ev')
      ..emitStdout(100, 'ent":"app.started","params":{"appId":"a1"}}]\nHello');
    host.shell.emitExit(100, 0);
    await pump();

    expect(
      [for (final event in events) event.name],
      [
        'daemon.connected',
        'app.started',
        'daemon.log',
      ],
    );
    expect(events.last.params['message'], 'Hello');
    expect(exits, [0]);
  });

  test('shuts down by asking the daemon first', () async {
    await daemon.start(workingDirectory: '/work');

    final stopping = daemon.shutdown();
    await Future<void>.delayed(Duration.zero);
    host.shell.emitExit(100, 0);
    await stopping;
    await pump();

    expect(host.shell.written, [(100, ServeDaemonService.shutdownRequest)]);
    expect(host.shell.signals, isEmpty);
    expect(exits, [0]);
  });

  test('ends the process tree when the daemon ignores shutdown', () async {
    host.shell.answers['pgrep -P 100'] = const ProcessResult(
      exitCode: 0,
      stdout: '101\n',
      stderr: '',
    );
    await daemon.start(workingDirectory: '/work');

    await daemon.shutdown(timeout: const Duration(milliseconds: 50));

    expect(host.shell.signals.first, (100, LumideProcessSignal.interrupt));
    expect(host.shell.signals.last, (100, LumideProcessSignal.kill));
    expect(
      host.shell.ran,
      contains(orderedEquals(['kill', '-KILL', '101'])),
    );
    expect(daemon.isRunning, isFalse);
    expect(exits, [null]);
  });

  test('a late exit of an earlier daemon leaves the new run alone', () async {
    await daemon.start(workingDirectory: '/work');
    await daemon.kill();
    await daemon.start(workingDirectory: '/work');
    exits.clear();

    host.shell.emitExit(100, -9);
    await pump();

    expect(daemon.isRunning, isTrue);
    expect(exits, isEmpty);
  });

  test('disposes within four seconds of a stuck daemon', () async {
    await daemon.start(workingDirectory: '/work');

    final stopwatch = Stopwatch()..start();
    await daemon.dispose();

    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 4)));
    expect(host.shell.signals.last, (100, LumideProcessSignal.kill));
  });
}
