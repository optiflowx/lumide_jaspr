import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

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

        expect(host.shell.spawned.single.last, 'my_site');
        expect(host.shell.spawnedIn.single, '/projects');
        expect(creation.openFiles, ['lib/main.server.dart']);
      },
    );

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
