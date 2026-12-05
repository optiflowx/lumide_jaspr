import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';
import 'support/pub_output.dart';

LumideProjectCreateRequest _request(
  String templateId, {
  String name = 'my_site',
  Map<String, Object?> values = const {},
}) => LumideProjectCreateRequest(
  templateId: templateId,
  name: name,
  parent: '/projects',
  path: '/projects/$name',
  values: values,
);

void main() {
  group('JasprProjectTemplate', () {
    test('maps a static site\'s fields to jaspr create options', () {
      final options = JasprProjectTemplate.staticSite.optionsFor(
        _request(
          'jaspr.static',
          values: {'routing': 'single-page', 'flutter': 'embedded'},
        ),
      );

      expect(options.createArgs('my_site'), [
        'create',
        '--mode',
        'static',
        '--routing',
        'single-page',
        '--flutter',
        'embedded',
        '--no-pub-get',
        'my_site',
      ]);
    });

    test('passes the backend of a server-rendered site', () {
      final options = JasprProjectTemplate.serverSite.optionsFor(
        _request('jaspr.server', values: {'backend': 'shelf'}),
      );

      expect(options.createArgs('my_site'), [
        'create',
        '--mode',
        'server',
        '--routing',
        'multi-page',
        '--flutter',
        'none',
        '--backend',
        'shelf',
        '--no-pub-get',
        'my_site',
      ]);
    });

    test('ignores a backend outside server mode', () {
      final options = JasprProjectTemplate.clientApp.optionsFor(
        _request('jaspr.client', values: {'backend': 'shelf'}),
      );

      expect(options.createArgs('my_app'), [
        'create',
        '--mode',
        'client',
        '--routing',
        'single-page',
        '--flutter',
        'none',
        '--no-pub-get',
        'my_app',
      ]);
      expect(options.entryFile, 'lib/main.client.dart');
    });

    test('creates a docs site from its template, without pub get', () {
      final options = JasprProjectTemplate.docsSite.optionsFor(
        _request('jaspr.docs', values: {'pubGet': false}),
      );

      expect(options.createArgs('my_docs'), [
        'create',
        '--template',
        'docs',
        '--no-pub-get',
        'my_docs',
      ]);
      expect(options.entryFile, 'content/index.md');
    });
  });

  group('ProjectCreator', () {
    late FakeHost host;
    late JasprService jasprService;
    late ProjectCreator creator;

    setUp(() {
      host = FakeHost();
      final sdkManager = SdkManager(host);
      jasprService = JasprService(
        host,
        ProjectService(host),
        sdkManager,
        StatusBarService(host),
        LogService((_) {}),
      );
      creator = ProjectCreator(
        jasprService: jasprService,
        sdkManager: sdkManager,
      );
    });

    tearDown(() => jasprService.dispose());

    test('registers every template', () {
      final projects = _FakeProjects();

      creator.register(projects);

      expect(projects.templates, [
        for (final template in JasprProjectTemplate.values) template.id,
      ]);
    });

    test(
      'runs jaspr create in the chosen folder and opens the entry',
      () async {
        host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

        final creation = await creator.create(_request('jaspr.server'));

        expect(host.shell.spawned.first.last, 'my_site');
        expect(host.shell.spawnedIn.first, '/projects');
        expect(creation.openFiles, ['lib/main.server.dart']);
      },
    );

    test(
      'gets the packages as a step of its own, then warns of nothing',
      () async {
        host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

        await creator.create(_request('jaspr.static'));
        await pumpEventQueue();

        expect(host.shell.spawned.first, contains('--no-pub-get'));
        expect(host.shell.spawned.last, ['dart', 'pub', 'get']);
        expect(host.shell.spawnedIn.last, '/projects/my_site');
        expect(host.window.messages, isEmpty);
      },
    );

    test('opens the project when its packages fail, then warns', () async {
      host.shell.onSpawn = (pid, command) {
        if (command.first == 'dart') {
          host.shell
            ..emitStdout(pid, 'Resolving dependencies...\n')
            ..emitStderr(pid, pubGetFailure)
            ..emitExit(pid, 1);
          return;
        }
        host.shell.emitExit(pid, 0);
      };

      final creation = await creator.create(_request('jaspr.static'));
      final shownBeforeOpening = List.of(host.window.messages);
      await pumpEventQueue();

      expect(creation.openFiles, ['lib/main.server.dart']);
      expect(shownBeforeOpening, isEmpty);
      expect(
        host.window.messages.single,
        'Created my_site, but getting its packages failed. See Jaspr Tools '
        'for details. Pub suggests: dart pub add jaspr_router:^0.10.0-beta.2',
      );
      expect(host.window.messageTypes.single, MessageType.warning);
      final tools = host.window.channels.singleWhere(
        (channel) => channel.name == 'Jaspr Tools',
      );
      expect('${tools.text}', contains('version solving failed'));
    });

    test('opens the project without a warning that fails to show', () async {
      host.window.failMessages = true;
      host.shell.onSpawn = (pid, command) =>
          host.shell.emitExit(pid, switch (command.first) {
            'dart' => 1,
            _ => 0,
          });

      final creation = await creator.create(_request('jaspr.static'));
      await pumpEventQueue();

      expect(creation.openFiles, ['lib/main.server.dart']);
    });

    test('skips pub get when Get Packages is off', () async {
      host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

      await creator.create(_request('jaspr.static', values: {'pubGet': false}));

      expect(host.shell.spawned.single.first, '/fake/bin/jaspr');
      expect(host.shell.spawned.single, contains('--no-pub-get'));
    });

    test('says how to install the CLI when it is missing', () async {
      host.shell.answers.remove('which jaspr');

      await expectLater(
        creator.create(_request('jaspr.static')),
        throwsA(
          isA<JasprProjectException>().having(
            (e) => e.message,
            'message',
            ProjectCreator.missingCliMessage,
          ),
        ),
      );
      expect(host.shell.spawned, isEmpty);
    });

    Matcher failsWith(Object? message) => throwsA(
      isA<JasprProjectException>().having((e) => e.message, 'message', message),
    );

    test('says to trust the workspace in Restricted Mode', () async {
      const restricted = _RpcError(
        403,
        'Workspace execution is disabled in Restricted Mode',
      );
      host.shell.errors['which jaspr'] = restricted;
      host.shell.errors['jaspr --version'] = restricted;

      await expectLater(
        creator.create(_request('jaspr.static')),
        failsWith(
          "Lumide is in Restricted Mode, so it can't run jaspr. Trust this "
          'workspace, then try again.',
        ),
      );
      expect(host.shell.spawned, isEmpty);
    });

    test('says why running jaspr failed', () async {
      host.shell.errors['/fake/bin/jaspr --version'] = const _RpcError(
        -32000,
        'Process timed out',
      );

      await expectLater(
        creator.create(_request('jaspr.static')),
        failsWith("Couldn't run `jaspr --version`: Process timed out"),
      );
    });

    test('says what jaspr printed when it exits with an error', () async {
      host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
        exitCode: 1,
        stdout: '',
        stderr: 'Could not find a file named "pubspec.yaml"\nmore\n',
      );

      await expectLater(
        creator.create(_request('jaspr.static')),
        failsWith(
          "Couldn't run `jaspr --version`: Could not find a file named "
          '"pubspec.yaml"',
        ),
      );
    });

    test('accepts a beta CLI newer than the minimum', () async {
      host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
        exitCode: 0,
        stdout: '0.24.0-beta.2\n',
        stderr: '',
      );
      host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

      final creation = await creator.create(
        _request('jaspr.static', values: {'pubGet': false}),
      );

      expect(creation.openFiles, ['lib/main.server.dart']);
      expect(host.shell.spawned.single.first, '/fake/bin/jaspr');
    });

    test('runs jaspr itself when which cannot find it', () async {
      host.shell.answers.remove('which jaspr');
      host.shell.answers['jaspr --version'] = const ProcessResult(
        exitCode: 0,
        stdout: '0.24.0-beta.2\n',
        stderr: '',
      );
      host.shell.onSpawn = (pid, command) => host.shell.emitExit(pid, 0);

      await creator.create(_request('jaspr.static', values: {'pubGet': false}));

      expect(host.shell.spawned.single.first, 'jaspr');
    });

    test('asks to update a CLI older than the templates need', () async {
      host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
        exitCode: 0,
        stdout: '0.21.6\n',
        stderr: '',
      );

      await expectLater(
        creator.create(_request('jaspr.static')),
        throwsA(
          isA<JasprProjectException>().having(
            (e) => e.message,
            'message',
            contains('jaspr update'),
          ),
        ),
      );
    });

    test('refuses a name Jaspr reserves', () async {
      await expectLater(
        creator.create(_request('jaspr.static', name: 'jaspr')),
        throwsA(isA<JasprProjectException>()),
      );
      expect(host.shell.spawned, isEmpty);
    });

    test('fails with what jaspr create printed', () async {
      host.shell.onSpawn = (pid, command) {
        host.shell
          ..emitStderr(pid, 'Directory my_site already exists.\n')
          ..emitExit(pid, 64);
      };

      await expectLater(
        creator.create(_request('jaspr.static')),
        throwsA(
          isA<JasprProjectException>().having(
            (e) => e.message,
            'message',
            'jaspr create failed: Directory my_site already exists.',
          ),
        ),
      );
      expect(host.shell.spawned, hasLength(1));
    });
  });
}

class _FakeProjects implements LumideProjects {
  final templates = <String>[];

  @override
  void onCreate(
    String templateId,
    Future<LumideProjectCreation> Function(LumideProjectCreateRequest request)
    create,
  ) => templates.add(templateId);
}

/// An error from Lumide, as the plugin API throws it.
class _RpcError implements Exception {
  const _RpcError(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'JSON-RPC error $code: $message';
}
