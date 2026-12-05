import 'dart:convert';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  late FakeHost host;
  late JasprService service;

  void useHost(FakeHost fakeHost, {bool canStopRunawayProcesses = true}) {
    host = fakeHost;
    service = JasprService(
      host,
      ProjectService(host),
      SdkManager(host),
      StatusBarService(host),
      LogService((_) {}),
      canStopRunawayProcesses: canStopRunawayProcesses,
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

  group('Convert HTML', () {
    const html = '<p class="lead">Hi</p>';
    const components = "p(classes: 'lead', [.text('Hi')])";

    void answerConversion(ProcessResult result) {
      final command = [
        '/fake/bin/jaspr',
        'convert-html',
        '--html',
        jsonEncode(html),
        '--json',
      ];
      host.shell.answers[command.join(' ')] = result;
    }

    setUp(() {
      useHost(FakeHost());
      host.editor.selectedText = html;
      answerConversion(
        ProcessResult(
          exitCode: 0,
          stdout: '${jsonEncode({'result': components})}\n',
          stderr: '',
        ),
      );
    });

    test('replaces the selection in a Dart file', () async {
      host.editor.activeDocumentUri = 'file:///work/lib/app.dart';

      await service.convertHtml();

      expect(host.editor.replacedSelections, [components]);
    });

    test('shows the components in Jaspr Tools for other files', () async {
      host.editor.activeDocumentUri = 'file:///work/web/index.html';

      await service.convertHtml();

      expect(host.editor.replacedSelections, isEmpty);
      final tools = host.window.channels.singleWhere(
        (channel) => channel.name == 'Jaspr Tools',
      );
      expect('${tools.text}', '$components\n');
    });

    test('asks for a selection first', () async {
      host.editor.selectedText = '  ';

      await service.convertHtml();

      expect(host.shell.ran, isEmpty);
      expect(host.window.messages.single, contains('Select the HTML'));
    });

    test('says why the conversion failed', () async {
      host.editor.activeDocumentUri = 'file:///work/lib/app.dart';
      answerConversion(
        const ProcessResult(
          exitCode: 1,
          stdout: '',
          stderr: 'Error decoding HTML as JSON: bad\n',
        ),
      );

      await service.convertHtml();

      expect(host.editor.replacedSelections, isEmpty);
      expect(
        host.window.messages.single,
        'Could not convert the HTML: Error decoding HTML as JSON: bad',
      );
    });

    test('finds the result after other output', () {
      expect(
        convertedHtmlOf(
          'Update available! 0.23.4 → 0.23.5\n'
          '{"result":"div([])"}\n',
        ),
        'div([])',
      );
      expect(convertedHtmlOf('div([])'), isNull);
    });
  });

  group('Clean', () {
    test('stops runaway processes when chosen', () async {
      useHost(FakeHost());
      host.window.pick = true;

      await service.clean();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'clean', '--kill']);
      expect(host.shell.spawnedIn.single, '/work');
    });

    test('only cleans when chosen', () async {
      useHost(FakeHost());
      host.window.pick = false;

      await service.clean();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'clean']);
    });

    test('cleans nothing when cancelled', () async {
      useHost(FakeHost());

      await service.clean();

      expect(host.shell.spawned, isEmpty);
    });

    test('does not ask where jaspr clean cannot stop processes', () async {
      useHost(FakeHost(), canStopRunawayProcesses: false);

      await service.clean();

      expect(host.window.pickedFrom, isEmpty);
      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'clean']);
    });
  });

  group('Update CLI', () {
    test('runs jaspr update and shows the new version', () async {
      useHost(FakeHost());
      host.shell.onSpawn = (pid, command) {
        host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
          exitCode: 0,
          stdout: '0.23.6\n',
          stderr: '',
        );
        host.shell.emitExit(pid, 0);
      };
      await service.statusBarService.setVisible(true);

      await service.updateCli();

      expect(host.shell.spawned.single, ['/fake/bin/jaspr', 'update']);
      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'Jaspr CLI 0.23.6');
      expect(host.window.messages.single, 'jaspr_cli 0.23.6 is up to date.');
    });

    test('offers to install a missing CLI instead', () async {
      useHost(FakeHost());
      host.shell.answers.remove('which jaspr');

      await service.updateCli();

      expect(host.shell.spawned, isEmpty);
      expect(
        host.window.pickedFrom.single.map((item) => item.payload),
        contains('install'),
      );
    });
  });

  group('CLI check', () {
    test('shows why the check failed instead of offering to install', () async {
      useHost(FakeHost());
      host.shell.answers['/fake/bin/jaspr --version'] = const ProcessResult(
        exitCode: 70,
        stdout: '',
        stderr: 'Bad state: broken snapshot\n',
      );

      await service.updateCli();

      expect(host.window.pickedFrom, isEmpty);
      expect(
        host.window.messages.single,
        "Couldn't run `jaspr --version`: Bad state: broken snapshot",
      );
    });

    test('shows a missing CLI in the status bar', () async {
      useHost(FakeHost());
      host.shell.answers.remove('which jaspr');
      await service.statusBarService.setVisible(true);

      await service.checkSdk();

      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'Jaspr CLI not found');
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
