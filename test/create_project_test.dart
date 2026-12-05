import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/pub_output.dart';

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
        '--no-pub-get',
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
        '--no-pub-get',
        'docs_site',
      ]);
    });
  });

  group('CliRun.failureOf', () {
    test('shows jaspr\'s errors without their log prefixes', () {
      const run = CliRun(
        exitCode: 1,
        errors:
            '\x1B[31m[ERROR]\x1B[0m \n'
            '[ERROR] You can try the following suggestion to make the '
            'pubspec resolve:\n'
            '[ERROR] * Try upgrading your constraint on jaspr_router: dart pub '
            'add jaspr_router:^0.10.0-beta.2\n'
            '[WARNING] \n'
            '[ERROR] Failed to get dependencies\n',
      );

      expect(
        run.failureOf('create'),
        'You can try the following suggestion to make the pubspec resolve:\n'
        '* Try upgrading your constraint on jaspr_router: dart pub add '
        'jaspr_router:^0.10.0-beta.2\n'
        'Failed to get dependencies',
      );
      expect(run.suggestedCommand, 'dart pub add jaspr_router:^0.10.0-beta.2');
    });

    test('keeps the last few lines', () {
      final run = CliRun(
        exitCode: 1,
        errors: [for (var line = 1; line <= 6; line++) '[ERROR] $line'].join(
          '\n',
        ),
      );

      expect(run.failureOf('create'), '3\n4\n5\n6');
    });

    test('says the exit code when nothing meaningful was printed', () {
      const run = CliRun(exitCode: 2, errors: '[ERROR] \n\n');

      expect(run.failureOf('build'), 'jaspr build exited with code 2.');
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

        expect(host.shell.spawned.first, [
          '/fake/bin/jaspr',
          'create',
          '--mode',
          'static',
          '--routing',
          'multi-page',
          '--flutter',
          'plugins-only',
          '--no-pub-get',
          'my_site',
        ]);
        expect(host.shell.spawnedIn.first, '/fake/parent');
        expect(host.shell.spawned.last, ['dart', 'pub', 'get']);
        expect(host.shell.spawnedIn.last, '/fake/parent/my_site');
        final tools = host.window.channels.singleWhere(
          (channel) => channel.name == 'Jaspr Tools',
        );
        expect('${tools.text}', contains('Generated 12 file(s)'));
        expect(host.window.messages.last, contains('ready'));
      },
    );

    test('warns when the packages fail, after opening the project', () async {
      host.window
        ..pick = 'static'
        ..inputs.add('my_site');
      host.shell.onSpawn = (pid, command) {
        if (command.first == 'dart') {
          host.shell
            ..emitStderr(pid, pubGetFailure)
            ..emitExit(pid, 1);
          return;
        }
        host.files['/fake/parent/my_site/lib/main.server.dart'] = '';
        host.shell.emitExit(pid, 0);
      };

      await service.create(defaultParent: '/fake/parent');

      expect(host.editor.opened, [
        Uri.file('/fake/parent/my_site/lib/main.server.dart').toString(),
      ]);
      expect(host.window.messages.single, contains('Created my_site'));
      expect(
        host.window.messages.single,
        contains('dart pub add jaspr_router:^0.10.0-beta.2'),
      );
      expect(host.window.messageTypes.single, MessageType.warning);
    });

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
      expect(host.editor.opened, isEmpty);
      expect(host.shell.spawned, hasLength(1));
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
