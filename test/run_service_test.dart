import 'dart:async';
import 'dart:io';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/run_harness.dart';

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

  group('launching', () {
    test('turns away a second launch while the first prepares', () async {
      final harness = RunHarness();
      await harness.init();

      await Future.wait([
        harness.runService.serve(),
        harness.runService.serve(),
      ]);

      expect(
        harness.host.window.messages,
        contains('Jaspr is already running. Stop it first.'),
      );
      expect(harness.daemonService.starts, ['/work']);
    });

    test('releases the reservation when the daemon fails to start', () async {
      final harness = RunHarness();
      await harness.init();
      harness.daemonService.startError = StateError('no jaspr');

      await harness.runService.serve();

      expect(harness.runService.isRunning, isFalse);
      expect(harness.host.launch.ended, hasLength(1));
    });

    test('releases the reservation when there is no project', () async {
      final harness = RunHarness(FakeHost(files: {}));
      await harness.init();

      await harness.runService.serve();

      expect(harness.runService.isRunning, isFalse);
      expect(harness.daemonService.starts, isEmpty);
    });

    test('runs an imported configuration in its resolved folder', () async {
      final harness = RunHarness(
        FakeHost(files: {'/work/apps/web/pubspec.yaml': jasprPubspec}),
      );
      await harness.init();
      final resolution = resolveJasprLaunchSource(
        const LumideLaunchSourceConfiguration(
          id: 'web',
          name: 'Web',
          providerId: 'jaspr',
          config: {'cwd': r'${workspaceFolder}/apps/web'},
        ),
        projectRoot: '/work',
      );

      final configuration = resolution.configuration;
      expect(configuration, isNotNull);
      await harness.host.launch.launchHandler?.call(
        LumideLaunchRequest(
          providerId: 'jaspr',
          kind: LumideLaunchKind.run,
          configuration:
              configuration ??
              const LumideLaunchConfiguration(
                id: '',
                label: '',
              ),
        ),
      );

      expect(harness.daemonService.starts, ['/work/apps/web']);
    });

    test('stop while the daemon spawns shuts it down', () async {
      final harness = RunHarness();
      await harness.init();
      final spawning = Completer<void>();
      harness.daemonService.startGate = spawning.future;

      final launch = harness.runService.serve();
      while (harness.daemonService.startCalls == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      await harness.runService.stop();
      spawning.complete();
      await launch;
      await harness.flush();

      expect(harness.daemonService.shutdowns, 1);
      expect(harness.runService.isRunning, isFalse);
    });

    test('stop while preparing cancels the launch', () async {
      final harness = RunHarness();
      await harness.init();

      final launch = harness.runService.serve();
      await harness.runService.stop();
      await launch;

      expect(harness.daemonService.starts, isEmpty);
      expect(harness.runService.isRunning, isFalse);
      expect(harness.host.window.confirmations, isEmpty);
    });

    test('gives projects with the same folder name their own ids', () async {
      final harness = RunHarness(
        FakeHost(
          files: {
            '/work/a/site/pubspec.yaml': jasprPubspec,
            '/work/b/site/pubspec.yaml': jasprPubspec,
          },
        ),
      );
      await harness.init();

      final ids = [
        for (final configuration in harness.host.launch.configurations.last)
          configuration.id,
      ];
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, containsAll(['jaspr:/work/a/site', 'jaspr:/work/b/site']));
    });

    test('stops from the launch toolbar without asking', () async {
      final harness = RunHarness();
      await harness.init();

      await harness.runService.serve();
      await harness.host.launch.configureHandler?.call(
        const LumideLaunchConfigureRequest(
          providerId: 'jaspr',
          actionId: 'stop',
          configuration: LumideLaunchConfiguration(id: 'x', label: 'x'),
        ),
      );

      await harness.flush();

      expect(harness.host.window.confirmations, isEmpty);
      expect(harness.daemonService.shutdowns, 1);
      expect(harness.runService.isRunning, isFalse);
    });
  });

  group('running state', () {
    for (final line in [
      '[{"event":"app.started","params":{"appId":"a1"}}]',
      '[{"event":"client.start","params":{"appId":"a1"}}]',
      '[{"event":"daemon.log","params":'
          '{"message":"[CLI] Serving at http://localhost:8080"}}]',
    ]) {
      test('is reached from $line', () async {
        final harness = RunHarness();
        await harness.init();
        await harness.runService.serve();

        await harness.daemonPrints(line);

        expect(
          harness.host.statusBar.items['jaspr.status'],
          'Jaspr is running',
        );
        expect(harness.host.toolbar.items, contains('jaspr.stop'));
      });
    }
  });

  group('projects', () {
    const flutterPubspec = '''
name: app
dependencies:
  flutter:
    sdk: flutter
''';

    test('offers nothing in a workspace without a Jaspr project', () async {
      final harness = RunHarness(
        FakeHost(files: {'/work/pubspec.yaml': flutterPubspec}),
      );
      await harness.init();

      expect(harness.host.launch.configurations.last, isEmpty);
      expect(harness.host.statusBar.items, isNot(contains('jaspr.status')));
    });

    test('shows the status item in a Jaspr project', () async {
      final harness = RunHarness();
      await harness.init();

      expect(harness.host.launch.configurations.last, isNotEmpty);
      expect(harness.host.statusBar.items['jaspr.status'], 'Jaspr');
    });

    test('finds a project added after start', () async {
      final host = FakeHost(files: {'/work/pubspec.yaml': flutterPubspec});
      final harness = RunHarness(host);
      await harness.init();

      host.files['/work/site/pubspec.yaml'] = jasprPubspec;
      host.workspace.emitFileChange(
        LumideFileChangeEvent(
          changes: [
            LumideFileChange(
              uri: Uri.file('/work/site/pubspec.yaml').toString(),
              type: LumideFileChangeType.created,
            ),
          ],
        ),
      );
      await harness.flush();

      final ids = [
        for (final configuration in host.launch.configurations.last)
          configuration.id,
      ];
      expect(ids, contains('jaspr:/work/site'));
      expect(host.statusBar.items, contains('jaspr.status'));
    });

    test('drops a project whose pubspec no longer uses Jaspr', () async {
      final host = FakeHost();
      final harness = RunHarness(host);
      await harness.init();

      host.files['/work/pubspec.yaml'] = flutterPubspec;
      host.workspace.emitSave(Uri.file('/work/pubspec.yaml').toString());
      await harness.flush();

      expect(host.launch.configurations.last, isEmpty);
      expect(host.statusBar.items, isNot(contains('jaspr.status')));
    });
  });

  group('debug target', () {
    // Nothing listens on port 9, so attaching fails fast; what counts is
    // which sessions are started.
    const serverStarted =
        '[{"event":"server.started","params":'
        '{"vmServiceUri":"http://127.0.0.1:9/abc=/"}}]';
    const clientDebugPort =
        '[{"event":"client.debugPort","params":'
        '{"appId":"a1","wsUri":"ws://127.0.0.1:9/def="}}]';

    Future<List<String>> sessionsFor(
      List<String> lines, {
      String? target,
    }) async {
      final harness = RunHarness();
      harness.host.workspace.settings[confDebugTarget] = target;
      await harness.init();
      await harness.runService.debug();

      for (final line in lines) {
        await harness.daemonPrints(line);
      }
      return [for (final session in harness.host.debug.sessions) session.name];
    }

    test('attaches only to the server by default', () async {
      expect(await sessionsFor([serverStarted, clientDebugPort]), [
        'Server | Jaspr',
      ]);
    });

    test('attaches to the client when there is no server', () async {
      expect(await sessionsFor([clientDebugPort]), ['Client | Jaspr']);
    });

    test('attaches only to the client when chosen', () async {
      expect(
        await sessionsFor([
          serverStarted,
          clientDebugPort,
        ], target: debugTargetClient),
        ['Client | Jaspr'],
      );
    });

    test('never attaches to the client when the server is chosen', () async {
      expect(
        await sessionsFor([clientDebugPort], target: debugTargetServer),
        isEmpty,
      );
    });
  });

  group('logo', () {
    test('shows in the status bar and run configurations', () async {
      final host = FakeHost();
      final harness = RunHarness(host);
      await harness.init();

      final statusIcon = host.statusBar.iconPaths['jaspr.status'];
      expect(statusIcon, isNotNull);
      expect(path.isAbsolute(statusIcon ?? ''), isTrue);
      expect(File(statusIcon ?? '').existsSync(), isTrue);
      expect(path.basename(statusIcon ?? ''), 'jaspr_solid.svg');

      expect(host.launch.providerIconPaths['jaspr'], assetIconJasprSolid);
      for (final configuration in host.launch.configurations.last) {
        expect(configuration.iconPath, assetIconJaspr);
        expect(configuration.noTint, isTrue);
      }
      expect(File(assetIconJaspr).existsSync(), isTrue);
      expect(File(assetIconJasprSolid).existsSync(), isTrue);
    });
  });
}
