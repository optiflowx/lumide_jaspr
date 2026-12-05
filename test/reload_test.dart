import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/run_harness.dart';

const _appStarted = '[{"event":"app.started","params":{"appId":"a1"}}]';

LumideLaunchReloadRequest _reloadRequest({bool fullRestart = true}) =>
    LumideLaunchReloadRequest(
      providerId: launchProviderJaspr,
      kind: LumideLaunchKind.run,
      configurationId: launchConfigCurrent,
      fullRestart: fullRestart,
    );

void main() {
  late RunHarness harness;

  setUp(() async {
    harness = RunHarness();
    await harness.init();
  });

  Future<LumideLaunchReloadResult> reload({bool fullRestart = true}) async {
    final handler = harness.host.launch.reloadHandler;
    if (handler == null) {
      fail('No reload handler registered');
    }
    return handler(_reloadRequest(fullRestart: fullRestart));
  }

  group('reload requests', () {
    test('restart each browser app fully', () async {
      await harness.runService.serve();
      await harness.daemonPrints(_appStarted);

      final result = await reload();

      final (method, params) = harness.daemonService.requests.single;
      expect(method, 'client.restart');
      expect(params, {'appId': 'a1', 'fullRestart': true});
      expect(result.ok, isTrue);
      expect(result.message, 'Restarted the Jaspr app.');
    });

    test('restart for a hot reload too, and say so', () async {
      await harness.runService.serve();
      await harness.daemonPrints(_appStarted);

      final result = await reload(fullRestart: false);

      expect(harness.daemonService.requests.single.$2['fullRestart'], isTrue);
      expect(result.ok, isTrue);
      expect(result.message, contains('no hot reload'));
    });

    test('report a restart the daemon refused', () async {
      harness.daemonService.reply = (method, params) => {
        'error': 'Invalid argument (appId): Not found: "a1"',
      };
      await harness.runService.serve();
      await harness.daemonPrints(_appStarted);

      final result = await reload();

      expect(result.ok, isFalse);
      expect(result.errors.single, contains('Not found'));
    });

    test('fail while no browser has the app open', () async {
      await harness.runService.serve();

      final result = await reload();

      expect(result.ok, isFalse);
      expect(harness.daemonService.requests, isEmpty);
    });

    test('fail when nothing runs', () async {
      final result = await reload();

      expect(result.ok, isFalse);
      expect(result.message, contains('not running'));
    });

    test('forget browser apps that closed', () async {
      await harness.runService.serve();
      await harness.daemonPrints(_appStarted);
      await harness.daemonPrints(
        '[{"event":"client.stop","params":{"appId":"a1"}}]',
      );

      final result = await reload();

      expect(result.ok, isFalse);
      expect(harness.daemonService.requests, isEmpty);
    });
  });

  group('attach', () {
    test('reports the server VM service once', () async {
      await harness.runService.serve();
      await harness.daemonPrints(
        '[{"event":"server.started","params":'
        '{"vmServiceUri":"ws://127.0.0.1:8181/abc=/ws"}}]',
      );
      await harness.daemonPrints(
        '[{"event":"client.debugPort","params":'
        '{"appId":"a1","port":1,"wsUri":"ws://127.0.0.1:9000/x"}}]',
      );

      final attached = harness.host.launch.attached.single;
      expect(attached.vmServiceUri, 'ws://127.0.0.1:8181/abc=/ws');
      expect(attached.providerId, launchProviderJaspr);
      expect(attached.configurationId, launchConfigCurrent);
    });

    test('reports the browser app of a client-only project', () async {
      await harness.runService.serve();
      await harness.daemonPrints(
        '[{"event":"client.debugPort","params":'
        '{"appId":"a1","port":1,"wsUri":"ws://127.0.0.1:9000/x"}}]',
      );

      expect(
        harness.host.launch.attached.single.vmServiceUri,
        'ws://127.0.0.1:9000/x',
      );
    });
  });

  group('progress', () {
    test('shows a build in the status bar until it finishes', () async {
      await harness.runService.serve();
      await harness.daemonPrints(_appStarted);

      await harness.daemonPrints(
        '[{"event":"client.progress","params":'
        '{"appId":"a1","id":"0","message":"Building..."}}]',
      );
      expect(
        harness.host.statusBar.items['jaspr.status'],
        'Jaspr: Building...',
      );

      await harness.daemonPrints(
        '[{"event":"client.progress","params":'
        '{"appId":"a1","id":"0","finished":true}}]',
      );
      expect(harness.host.statusBar.items['jaspr.status'], 'Jaspr is running');
    });
  });

  group('daemon requests', () {
    test('pair replies with their requests', () async {
      final host = FakeHost();
      final daemon = ServeDaemonService(
        sdkManager: SdkManager(host),
        logService: LogService((_) {}),
        processHub: ProcessHub(host.shell, exitGrace: Duration.zero),
        findSupervisor: () async => null,
      );
      await daemon.start(workingDirectory: '/work');
      const pid = 100;

      final reply = daemon.request(
        'client.restart',
        params: {'appId': 'a1', 'fullRestart': true},
      );
      await Future<void>.delayed(Duration.zero);
      host.shell.emitStdout(
        pid,
        '[{"id":"other","result":{}}]\n'
        '[{"id":"lumide.0","result":{"code":0,"message":"ok"}}]\n',
      );

      expect(await reply, {
        'id': 'lumide.0',
        'result': {'code': 0, 'message': 'ok'},
      });
      expect(
        host.shell.written.single.$2,
        '[{"method":"client.restart","id":"lumide.0",'
        '"params":{"appId":"a1","fullRestart":true}}]\n',
      );

      host.shell.emitExit(pid, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test('fail when the daemon exits before answering', () async {
      final host = FakeHost();
      final daemon = ServeDaemonService(
        sdkManager: SdkManager(host),
        logService: LogService((_) {}),
        processHub: ProcessHub(host.shell, exitGrace: Duration.zero),
        findSupervisor: () async => null,
      );
      await daemon.start(workingDirectory: '/work');

      final reply = daemon.request('client.restart');
      await Future<void>.delayed(Duration.zero);
      host.shell.emitExit(100, 1);

      await expectLater(reply, throwsStateError);
    });
  });
}
