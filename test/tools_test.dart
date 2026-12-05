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
}
