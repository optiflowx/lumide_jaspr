import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

/// A [RunService] on a [FakeHost], with the daemon's events fed by hand.
class RunHarness {
  RunHarness([FakeHost? host]) : host = host ?? FakeHost();

  final FakeHost host;
  final logs = <String>[];
  late final LogService logService = LogService(logs.add);
  late final ProjectService projectService = ProjectService(host);
  late final SdkManager sdkManager = SdkManager(host);
  late final StatusBarService statusBarService = StatusBarService(host);
  late final ServeDaemonService daemonService = ServeDaemonService(
    sdkManager: sdkManager,
    logService: logService,
  );
  late final RunService runService = RunService(
    context: host,
    projectService: projectService,
    jasprService: JasprService(
      host,
      projectService,
      sdkManager,
      statusBarService,
      logService,
    ),
    daemonService: daemonService,
    debugSessionService: DebugSessionService(host, logService),
    statusBarService: statusBarService,
    logService: logService,
  );

  FakeOutput get output =>
      host.window.channels.firstWhere((channel) => channel.name == 'Jaspr');

  Future<void> init() async {
    await statusBarService.init();
    await runService.init();
  }

  /// Feeds [line] to the run service as if `jaspr daemon` printed it.
  Future<void> daemonPrints(String line) async {
    final event = parseDaemonLine(line);
    if (event == null) {
      return;
    }
    await daemonService.onEvent?.call(event);
  }

  /// Waits for batched output to reach the channel.
  Future<void> flush() =>
      Future<void>.delayed(const Duration(milliseconds: 80));
}

void main() {
  group('daemon output', () {
    late RunHarness harness;

    setUp(() async {
      harness = RunHarness();
      await harness.init();
    });

    test('shows server, client and app logs', () async {
      await harness.daemonPrints(
        '[{"event":"server.log","params":'
        '{"message":"Server started on port 8080","level":"info"}}]',
      );
      await harness.daemonPrints(
        '[{"event":"client.log","params":'
        '{"appId":"a1","log":"Hello client"}}]',
      );
      await harness.daemonPrints(
        '[{"event":"app.log","params":'
        '{"appId":"a1","log":"Restarted application in 120ms"}}]',
      );
      await harness.daemonPrints(
        '[{"event":"daemon.log","params":{"message":"[BUILDER] Done"}}]',
      );
      await harness.flush();

      expect(
        harness.output.text.toString(),
        'Server started on port 8080\n'
        'Hello client\n'
        'Restarted application in 120ms\n'
        '[BUILDER] Done\n',
      );
    });

    test('shows server errors once, from daemon.log', () async {
      await harness.daemonPrints(
        '[{"event":"server.log","params":'
        '{"message":"Boom","level":"error"}}]',
      );
      await harness.daemonPrints(
        '[{"event":"daemon.log","params":'
        '{"message":"[SERVER] [ERROR] Boom"}}]',
      );
      await harness.flush();

      expect(harness.output.text.toString(), '[SERVER] [ERROR] Boom\n');
    });

    test('does not log known events as unhandled', () async {
      for (final line in [
        '[{"event":"daemon.connected","params":{"version":"0.4.2","pid":1}}]',
        '[{"event":"server.log","params":{"message":"x","level":"info"}}]',
        '[{"event":"client.log","params":{"appId":"a1","log":"x"}}]',
        '[{"event":"client.start","params":{"appId":"a1"}}]',
        '[{"event":"client.progress","params":{"appId":"a1","id":"1"}}]',
        '[{"event":"app.started","params":{"appId":"a1"}}]',
        '[{"event":"app.progress","params":{"appId":"a1","id":"2"}}]',
        '[{"event":"app.log","params":{"appId":"a1","log":"x"}}]',
        '[{"id":"0"}]',
      ]) {
        await harness.daemonPrints(line);
      }

      expect(harness.logs.where((log) => log.contains('Unhandled')), isEmpty);
    });

    test('batches a burst of lines into few requests', () async {
      for (var i = 0; i < 500; i++) {
        await harness.daemonPrints(
          '[{"event":"server.log","params":'
          '{"message":"line $i","level":"info"}}]',
        );
      }
      await harness.flush();

      expect(harness.output.appends, lessThan(5));
      expect(harness.output.text.toString(), endsWith('line 499\n'));
    });
  });
}
