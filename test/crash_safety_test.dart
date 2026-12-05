import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/run_harness.dart';

void main() {
  group('ProjectService', () {
    test('explains a workspace without a pubspec', () async {
      final service = ProjectService(FakeHost(files: {}));

      await expectLater(
        service.getProjectRoot(),
        throwsA(
          isA<JasprProjectException>().having(
            (e) => '$e',
            'message',
            'Workspace root containing a pubspec.yaml is required to use the '
                'Jaspr plugin.',
          ),
        ),
      );
    });

    test('treats a folder with a dot in its name as a folder', () async {
      final service = ProjectService(
        FakeHost(files: {'/work/my.site/pubspec.yaml': jasprPubspec}),
      );

      expect(
        await service.findProjectRootForPath('/work/my.site'),
        '/work/my.site',
      );
      expect(
        await service.findProjectRootForPath('/work/my.site/lib/main.dart'),
        '/work/my.site',
      );
    });
  });

  group('SdkManager', () {
    const found = ProcessResult(
      exitCode: 0,
      stdout: '/home/me/.pub-cache/bin/jaspr\n',
      stderr: '',
    );

    test('looks for a missing CLI again after a while', () async {
      final host = FakeHost();
      host.shell.answers.remove('which jaspr');
      final sdk = SdkManager(host, missingRecheck: Duration.zero);

      expect(await sdk.getJasprCommand(), ['jaspr']);
      host.shell.answers['which jaspr'] = found;

      expect(await sdk.getJasprCommand(), ['/home/me/.pub-cache/bin/jaspr']);
    });

    test('remembers a missing CLI for a while', () async {
      final host = FakeHost();
      host.shell.answers.remove('which jaspr');
      final sdk = SdkManager(host);

      await sdk.getJasprCommand();
      host.shell.answers['which jaspr'] = found;

      expect(await sdk.getJasprCommand(), ['jaspr']);
    });

    test('remembers a found CLI', () async {
      final host = FakeHost();
      final sdk = SdkManager(host, missingRecheck: Duration.zero);

      await sdk.getJasprCommand();
      await sdk.getJasprCommand();

      final lookups = host.shell.ran.where((command) => command[0] == 'which');
      expect(lookups, hasLength(1));
    });
  });

  group('daemon handlers', () {
    test('a failing event handler is logged', () async {
      final host = FakeHost();
      final logs = <String>[];
      final daemon = ServeDaemonService(
        sdkManager: SdkManager(host),
        logService: LogService(logs.add),
        processHub: ProcessHub(host.shell, exitGrace: Duration.zero),
        findSupervisor: () async => null,
      )..onEvent = (event) async => throw StateError('boom');
      await daemon.start(workingDirectory: '/work');

      host.shell.emitStdout(100, '[{"event":"app.started","params":{}}]\n');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(logs, contains(contains('Failed to handle daemon event')));
    });

    test('a failing exit handler is logged', () async {
      final harness = RunHarness();
      await harness.init();
      await harness.runService.serve();
      harness.host.launch.didEndError = StateError('Lumide went away');

      harness.daemonService.exit(1);
      await harness.flush();

      expect(harness.runService.isRunning, isFalse);
      expect(harness.logs, contains(contains('handle the daemon exit')));
    });

    test('a launch without a project shows why', () async {
      final harness = RunHarness(FakeHost(files: {}));
      await harness.init();

      await harness.host.launch.launchHandler?.call(
        const LumideLaunchRequest(
          providerId: 'jaspr',
          kind: LumideLaunchKind.run,
          configuration: LumideLaunchConfiguration(
            id: 'jaspr.release',
            label: 'Jaspr (release)',
          ),
        ),
      );

      expect(harness.runService.isRunning, isFalse);
      expect(
        harness.host.window.messages.last,
        contains('Workspace root containing a pubspec.yaml is required'),
      );
    });
  });
}
