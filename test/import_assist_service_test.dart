import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

const componentPath = '/work/lib/components/hello.dart';
const otherPath = '/work/lib/components/other.dart';

const component = '''
class Hello extends StatelessComponent {
  @override
  Component build(BuildContext context) => div([]);
}
''';

void main() {
  late FakeHost host;
  late ImportAssistService service;

  Future<void> pump() => Future<void>.delayed(Duration.zero);

  setUp(() async {
    host = FakeHost(
      files: {
        '/work/pubspec.yaml': jasprPubspec,
        componentPath: component,
        otherPath: component,
      },
    );
    host.editor
      ..buffers[componentPath] = component
      ..buffers[otherPath] = component
      ..activeDocumentUri = Uri.file(componentPath).toString();
    host.commands.onExecute = (id) {
      if (id == ImportAssistService.saveCommand) {
        host.editor.saveActive();
      }
    };
    service = ImportAssistService(
      host,
      ProjectService(host),
      LogService((_) {}),
    );
    await service.init();
  });

  test('does nothing on save by default', () async {
    host.workspace.emitSave(Uri.file(componentPath).toString());
    await pump();

    expect(host.editor.buffers[componentPath], component);
    expect(host.commands.executed, isEmpty);
  });

  group('with auto import on save', () {
    setUp(() => host.workspace.settings[confAutoImportOnSave] = true);

    test('syncs the active document and saves it again', () async {
      host.workspace.emitSave(Uri.file(componentPath).toString());
      for (var i = 0; i < 10; i++) {
        await pump();
      }

      expect(
        host.editor.buffers[componentPath],
        startsWith(
          "import 'package:jaspr/dom.dart';\n"
          "import 'package:jaspr/jaspr.dart';\n",
        ),
      );
      expect(host.editor.dirty, isEmpty);
      expect(host.files[componentPath], host.editor.buffers[componentPath]);
      expect(host.commands.executed, [ImportAssistService.saveCommand]);
    });

    test('leaves documents that are not active alone', () async {
      host.workspace.emitSave(Uri.file(otherPath).toString());
      for (var i = 0; i < 10; i++) {
        await pump();
      }

      expect(host.files[otherPath], component);
      expect(host.fs.writes, isEmpty);
      expect(host.commands.executed, isEmpty);
    });

    test('does not save when nothing changes', () async {
      const synced =
          "import 'package:jaspr/dom.dart';\n"
          "import 'package:jaspr/jaspr.dart';\n\n$component";
      host.editor.buffers[componentPath] = synced;

      host.workspace.emitSave(Uri.file(componentPath).toString());
      for (var i = 0; i < 10; i++) {
        await pump();
      }

      expect(host.editor.buffers[componentPath], synced);
      expect(host.commands.executed, isEmpty);
    });
  });

  test('Ensure Imports edits the active document without saving', () async {
    await service.ensureImportsForActiveDocument();

    expect(
      host.editor.buffers[componentPath],
      contains("import 'package:jaspr/jaspr.dart';"),
    );
    expect(host.editor.dirty, {componentPath});
    expect(host.commands.executed, isEmpty);
  });
}
