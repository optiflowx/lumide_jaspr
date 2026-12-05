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
}
