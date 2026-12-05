import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  group('JasprCreateOptions.createArgs', () {
    test('passes the mode without the deprecated :auto suffix', () {
      const options = JasprCreateOptions(
        mode: 'static',
        routing: 'multi-page',
        flutter: 'plugins-only',
      );

      expect(options.createArgs('my_site'), [
        'create',
        '--mode',
        'static',
        '--routing',
        'multi-page',
        '--flutter',
        'plugins-only',
        'my_site',
      ]);
    });

    test('passes the backend in server mode only', () {
      const server = JasprCreateOptions(mode: 'server', backend: 'shelf');
      const client = JasprCreateOptions(mode: 'client', backend: 'shelf');

      expect(
        server.createArgs('site'),
        containsAllInOrder(['--backend', 'shelf']),
      );
      expect(client.createArgs('site'), isNot(contains('--backend')));
    });

    test('passes a template alone', () {
      const docs = JasprCreateOptions(template: 'docs');

      expect(docs.createArgs('docs_site'), [
        'create',
        '--template',
        'docs',
        'docs_site',
      ]);
    });
  });

  group('New Project', () {
    late FakeHost host;
    late JasprService service;

    setUp(() {
      host = FakeHost();
      final logService = LogService((_) {});
      final sdkManager = SdkManager(host);
      service = JasprService(
        host,
        ProjectService(host),
        sdkManager,
        StatusBarService(host),
        logService,
      );
    });

    tearDown(() => service.dispose());

    test('offers each configuration once, without :auto modes', () async {
      host.window.pick = 'more';

      await service.create(defaultParent: '/fake/parent');

      final payloads = [
        for (final item in host.window.pickedFrom[1]) '${item.payload}',
      ];
      expect(payloads.toSet(), hasLength(payloads.length));
      expect(payloads.where((payload) => payload.contains(':auto')), isEmpty);
    });

    test(
      'runs jaspr create in the parent folder, streaming its output',
      () async {
        host.window
          ..pick = 'static'
          ..inputs.add('my_site');
        host.shell.onSpawn = (pid, command) {
          host.shell
            ..emitStdout(pid, 'Generated 12 file(s)\n')
            ..emitExit(pid, 0);
        };

        await service.create(defaultParent: '/fake/parent');

        expect(host.shell.spawned.single, [
          '/fake/bin/jaspr',
          'create',
          '--mode',
          'static',
          '--routing',
          'multi-page',
          '--flutter',
          'plugins-only',
          'my_site',
        ]);
        expect(host.shell.spawnedIn.single, '/fake/parent');
        final tools = host.window.channels.singleWhere(
          (channel) => channel.name == 'Jaspr Tools',
        );
        expect('${tools.text}', contains('Generated 12 file(s)'));
        expect(host.window.messages.last, contains('ready'));
      },
    );

    test('shows why jaspr create failed', () async {
      host.window
        ..pick = 'server'
        ..inputs.add('my_site');
      host.shell.onSpawn = (pid, command) {
        host.shell
          ..emitStderr(pid, 'Could not find package jaspr_router.\n')
          ..emitExit(pid, 64);
      };

      await service.create(defaultParent: '/fake/parent');

      expect(
        host.window.messages.single,
        'jaspr create failed: Could not find package jaspr_router.',
      );
    });

    test('explains a failure with the error, not the usage after it', () async {
      host.window
        ..pick = 'static'
        ..inputs.add('my_site');
      host.shell.onSpawn = (pid, command) {
        host.shell
          ..emitStderr(pid, 'Directory my_site already exists.\n')
          ..emitStdout(pid, 'Usage: jaspr create [arguments] <directory>\n')
          ..emitStdout(pid, '-h, --help    Print this usage information.\n')
          ..emitExit(pid, 64);
      };

      await service.create(defaultParent: '/fake/parent');

      expect(
        host.window.messages.single,
        'jaspr create failed: Directory my_site already exists.',
      );
    });
  });
}
