import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/run_harness.dart';

void main() {
  group('tools menu', () {
    late FakeHost host;
    late JasprService service;
    var running = false;

    setUp(() {
      running = false;
      host = FakeHost();
      service = JasprService(
        host,
        ProjectService(host),
        SdkManager(host),
        StatusBarService(host),
        LogService((_) {}),
      )..isRunning = () => running;
    });

    tearDown(() => service.dispose());

    List<String> labels() => [
      for (final item in host.window.pickedFrom.single)
        switch (item.isSeparator) {
          true => '---',
          false => item.label,
        },
    ];

    test('groups the tools between dividers', () async {
      await service.showToolsMenu();

      expect(labels(), [
        'Serve',
        'Debug',
        '---',
        'Build',
        'Clean',
        'Migrate',
        '---',
        'Doctor',
        'Update CLI',
      ]);
    });

    test('shows the CLI version beside Update CLI once it is known', () async {
      await service.checkSdk();
      await service.showToolsMenu();

      final details = {
        for (final item in host.window.pickedFrom.single)
          if (!item.isSeparator) item.label: item.detail,
      };
      expect(details['Update CLI'], '0.23.5');
      expect(
        details.entries.where((entry) => entry.value != null).length,
        1,
      );
    });

    test('shows no version when the CLI is missing', () async {
      await service.checkSdk();
      host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
        exitCode: 127,
        stdout: '',
        stderr: '',
      );
      service.sdkManager.clearCache();
      await service.checkSdk();
      await service.showToolsMenu();

      final update = host.window.pickedFrom.single.firstWhere(
        (item) => item.label == 'Update CLI',
      );
      expect(update.detail, isNull);
    });

    test('offers Stop and Open in Browser while Jaspr runs', () async {
      running = true;

      await service.showToolsMenu();

      expect(labels().take(3), ['Stop', 'Open in Browser', '---']);
    });

    test('opens where it was clicked and passes the position on', () async {
      host.window.pick = cmdJasprBuild;

      await service.showToolsMenu({
        'position': {'x': 120.4, 'y': 700},
      });

      expect(host.window.pickedAt.single, {'x': 120, 'y': 700});
      expect(host.commands.executed, [cmdJasprBuild]);
      expect(host.commands.executedArgs.single, {
        'position': {'x': 120, 'y': 700},
      });
    });

    test('opens the follow-up pickers at that position', () async {
      host.window.pick = 'js';
      host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

      await service.build({
        'position': {'x': 10, 'y': 20},
      });

      expect(host.window.pickedAt, [
        {'x': 10, 'y': 20},
      ]);
    });

    test('runs nothing when dismissed', () async {
      await service.showToolsMenu();

      expect(host.commands.executed, isEmpty);
    });
  });

  group('positionOf', () {
    test('reads a click position', () {
      expect(
        positionOf({
          'position': {'x': 1.6, 'y': 2},
        }),
        {'x': 1, 'y': 2},
      );
    });

    test('ignores a missing or malformed one', () {
      expect(positionOf(null), isNull);
      expect(positionOf({'position': 'here'}), isNull);
      expect(
        positionOf({
          'position': {'x': double.nan, 'y': 2},
        }),
        isNull,
      );
    });
  });

  group('Open in Browser', () {
    late RunHarness harness;

    setUp(() async {
      harness = RunHarness();
      await harness.init();
    });

    test('opens the address the daemon serves at', () async {
      await harness.runService.serve();
      await harness.daemonPrints(
        r'[{"event":"daemon.log","params":{"message":'
        r'"\u001b[36m[CLI] \u001b[0mServing at http://localhost:8080"}}]',
      );

      await harness.runService.openInBrowser();

      expect(harness.host.window.openedUrls, ['http://localhost:8080']);
    });

    test('says so before the site is served', () async {
      await harness.runService.serve();

      await harness.runService.openInBrowser();

      expect(harness.host.window.openedUrls, isEmpty);
      expect(harness.host.window.messages.last, contains('not serving'));
    });
  });

  test('servedUrlOf finds the address', () {
    expect(
      servedUrlOf(
        '\x1b[36m[CLI] \x1b[0mServing at http://localhost:8080\x1b[0m',
      ),
      'http://localhost:8080',
    );
    expect(servedUrlOf('[BUILDER] Built with build_runner'), isNull);
  });

  group('Jaspr daemon messages', () {
    const serving23 =
        r'\033[46m\033[30m\033[1m CLIENT  \033[22m\033[0m\033[0m Serving at http://localhost:5467';
    const started23 =
        r'\033[43m\033[30m\033[1m SERVER  \033[22m\033[0m\033[0m Server started.';
    const started24 =
        r'\033[43m\033[30m\033[1m SERVER  \033[22m\033[0m\033[0m Server started and listening on http://localhost:8080';
    final all = [serving23, started23, started24];

    test('0.24 server and static modes are running, with their address', () {
      for (final message in [
        started24,
        started24.replaceAll(r'\033', '\x1b'),
      ]) {
        expect(announcesServing(message), isTrue);
        expect(servedUrlOf(message), 'http://localhost:8080');
      }
    });

    test('0.23 messages keep working', () {
      for (final message in all.skip(0).take(2)) {
        for (final form in [message, message.replaceAll(r'\033', '\x1b')]) {
          expect(announcesServing(form), isTrue);
        }
      }
      expect(servedUrlOf(serving23), 'http://localhost:5467');
      expect(servedUrlOf(started23), isNull);
    });

    test('the address stops before color codes', () {
      expect(
        servedUrlOf(r'Serving at http://localhost:8080\033[0m'),
        'http://localhost:8080',
      );
      expect(
        servedUrlOf('Serving at http://localhost:8080\x1b[0m'),
        'http://localhost:8080',
      );
    });

    test('a bare Server started is not a running server', () {
      expect(announcesServing('Server started'), isFalse);
      expect(servedUrlOf('Server started'), isNull);
    });
  });
}
