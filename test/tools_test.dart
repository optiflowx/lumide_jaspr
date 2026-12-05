import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  late FakeHost host;
  late JasprService service;

  void useHost(FakeHost fakeHost) {
    host = fakeHost;
    service = JasprService(
      host,
      ProjectService(host),
      SdkManager(host),
      StatusBarService(host),
      LogService((_) {}),
    );
    host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);
  }

  tearDown(() => service.dispose());

  group('Doctor', () {
    test('runs in the workspace root project', () async {
      useHost(FakeHost());

      await service.doctor();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'doctor']);
      expect(host.shell.spawnedIn.single, '/work');
    });

    test('runs in a nested Jaspr project', () async {
      useHost(FakeHost(files: {'/work/apps/site/pubspec.yaml': jasprPubspec}));

      await service.doctor();

      expect(host.shell.spawnedIn.single, '/work/apps/site');
    });

    test('runs without a project, as it checks the tools too', () async {
      useHost(FakeHost(files: {}));

      await service.doctor();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'doctor']);
      expect(host.shell.spawnedIn.single, isNull);
    });
  });

  group('Build', () {
    const serverPubspec = '''
name: my_server
dependencies:
  jaspr: ^0.23.0
jaspr:
  mode: server
''';

    test('builds to JavaScript in the project', () async {
      useHost(FakeHost());
      host.window.pick = 'js';

      await service.build();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'build']);
      expect(host.shell.spawnedIn.single, '/work');
      expect(host.window.messages.single, 'Built work into build/jaspr.');
    });

    test('builds to WebAssembly when chosen', () async {
      useHost(FakeHost());
      host.window.pick = 'wasm';

      await service.build();

      expect(host.shell.spawned.single, [
        '/fake/bin/jaspr',
        'build',
        '--experimental-wasm',
      ]);
    });

    test('asks what to compile a server-mode project to', () async {
      useHost(FakeHost(files: {'/work/pubspec.yaml': serverPubspec}));
      host.window.picks.addAll(['js', 'aot-snapshot']);

      await service.build();

      expect(host.shell.spawned.single, [
        '/fake/bin/jaspr',
        'build',
        '--target',
        'aot-snapshot',
      ]);
    });

    test('asks which project to build when there are several', () async {
      useHost(
        FakeHost(
          files: {
            '/work/site/pubspec.yaml': jasprPubspec,
            '/work/api/pubspec.yaml': serverPubspec,
          },
        ),
      );
      host.window.picks.addAll(['/work/site', 'js']);

      await service.build();

      expect(host.shell.spawnedIn.single, '/work/site');
    });

    test('builds nothing when cancelled', () async {
      useHost(FakeHost());

      await service.build();

      expect(host.shell.spawned, isEmpty);
    });
  });

  group('Migrate', () {
    const preview =
        'lib/app.dart\n  ✓ dom-import · Use package:jaspr/dom.dart\n';

    void printOnDryRun(String output) {
      host.shell.onSpawn = (pid, command) {
        if (command.contains('--dry-run')) {
          host.shell.emitStdout(pid, output);
        }
        host.shell.emitExit(pid, 0);
      };
    }

    test('previews, then applies once confirmed', () async {
      useHost(FakeHost());
      printOnDryRun(preview);

      await service.migrate();

      expect(host.shell.spawned, [
        ['/fake/bin/jaspr', 'migrate', '--dry-run'],
        ['/fake/bin/jaspr', 'migrate', '--apply'],
      ]);
      expect(host.window.confirmations, hasLength(1));
      expect(host.window.messages.single, contains('dart pub get'));
    });

    test('applies nothing when not confirmed', () async {
      useHost(FakeHost());
      printOnDryRun(preview);
      host.window.confirm = false;

      await service.migrate();

      expect(host.shell.spawned, [
        ['/fake/bin/jaspr', 'migrate', '--dry-run'],
      ]);
    });

    test('says when there is nothing to migrate', () async {
      useHost(FakeHost());
      printOnDryRun(
        'Checking for migrations from 0.23.0 to 0.23.5...\n'
        'No migrations available. Please update your Jaspr version in '
        'pubspec.yaml manually.\n',
      );

      await service.migrate();

      expect(host.shell.spawned, hasLength(1));
      expect(host.window.confirmations, isEmpty);
      expect(host.window.messages.single, 'No migrations to apply to work.');
    });
  });

  test('jasprModeOf reads the mode of the jaspr section', () {
    expect(jasprModeOf(jasprPubspec), 'static');
    expect(
      jasprModeOf('name: a\njaspr:\n  port: 8080\n  mode: client\nother: 1\n'),
      'client',
    );
    expect(jasprModeOf('name: a\ndependencies:\n  jaspr: ^0.23.0\n'), isNull);
  });
}
