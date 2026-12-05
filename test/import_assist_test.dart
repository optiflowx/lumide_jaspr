import 'dart:io';

import 'package:lumide_jaspr/src/services/import_assist.dart';
import 'package:test/test.dart';

/// A file of a project `jaspr create` made, by its path in the project.
String templateFile(String mode, String path) =>
    File('test/fixtures/$mode/$path.txt').readAsStringSync();

void main() {
  group('detectImportUris', () {
    test('detects jaspr core from StatelessComponent', () {
      const source = '''
class Home extends StatelessComponent {
  Component build(BuildContext context) => Component.empty();
}
''';
      expect(detectImportUris(source), contains(importJaspr));
    });

    test('detects jaspr/dom from div and text', () {
      const source = '''
final c = div([text('hi')]);
''';
      expect(detectImportUris(source), contains(importJasprDom));
    });

    test('detects only jaspr core from @client', () {
      const source = '''
@client
class Counter extends StatelessComponent {}
''';
      final uris = detectImportUris(source);
      expect(uris, {importJaspr});
    });

    test('detects server from Document', () {
      const source = '''
Component build() => Document(title: 'Hi', body: div([]));
''';
      final uris = detectImportUris(source);
      expect(uris, contains(importJasprServer));
      expect(uris, contains(importJasprDom));
    });

    test('detects router from Route', () {
      const source = '''
final routes = [Route(path: '/', builder: (c, s) => Home())];
''';
      expect(detectImportUris(source), contains(importJasprRouter));
    });

    test('detects jaspr_test only for test files', () {
      const source = '''
void main() {
  testComponents('x', (tester) async {});
}
''';
      expect(detectImportUris(source), isNot(contains(importJasprTest)));
      expect(
        detectImportUris(source, path: 'test/home_test.dart'),
        contains(importJasprTest),
      );
    });
  });

  group('neededImports', () {
    test('skips already imported uris', () {
      const source = '''
import 'package:jaspr/jaspr.dart';

class Home extends StatelessComponent {}
''';
      expect(neededImports(source), isEmpty);
    });

    test('returns only missing uris', () {
      const source = '''
import 'package:jaspr/jaspr.dart';

class Home extends StatelessComponent {
  Component build(BuildContext context) => div([]);
}
''';
      expect(neededImports(source), {importJasprDom});
    });
  });

  group('insertImports', () {
    test('inserts after existing imports', () {
      const source = '''
import 'dart:async';

class A {}
''';
      final result = insertImports(source, {importJaspr});
      expect(
        result,
        '''
import 'dart:async';
import 'package:jaspr/jaspr.dart';

class A {}
''',
      );
    });

    test('inserts at top when no directives', () {
      const source = 'class A {}\n';
      final result = insertImports(source, {importJasprDom});
      expect(result.startsWith("import 'package:jaspr/dom.dart';\n\n"), isTrue);
      expect(result.contains('class A {}'), isTrue);
    });

    test('is idempotent when uris empty', () {
      const source = 'class A {}';
      expect(insertImports(source, {}), source);
    });

    test('sorts multiple imports alphabetically by URI', () {
      const source = 'class A {}\n';
      final result = insertImports(source, {
        importJasprRouter,
        importJaspr,
        importJasprDom,
      });
      // package:jaspr/dom.dart < package:jaspr/jaspr.dart < package:jaspr_router/...
      final dom = result.indexOf("import '$importJasprDom';");
      final jaspr = result.indexOf("import '$importJaspr';");
      final router = result.indexOf("import '$importJasprRouter';");
      expect(dom, lessThan(jaspr));
      expect(jaspr, lessThan(router));
    });
  });

  group('unusedImports / removeImports', () {
    test('detects unused managed dom import', () {
      const source = '''
import 'package:jaspr/jaspr.dart';
import 'package:jaspr/dom.dart';

class Home extends StatelessComponent {}
''';
      expect(unusedImports(source), {importJasprDom});
    });

    test('keeps dom when div is used', () {
      const source = '''
import 'package:jaspr/jaspr.dart';
import 'package:jaspr/dom.dart';

class Home extends StatelessComponent {
  Component build(BuildContext context) => div([]);
}
''';
      expect(unusedImports(source), isEmpty);
    });

    test('does not treat unrelated packages as unused managed', () {
      const source = '''
import 'package:http/http.dart';
import 'package:jaspr/dom.dart';

class A {}
''';
      expect(unusedImports(source), {importJasprDom});
      final removed = removeImports(source, unusedImports(source));
      expect(removed, contains("import 'package:http/http.dart';"));
      expect(removed, isNot(contains("import 'package:jaspr/dom.dart';")));
    });

    test('does not remove export directives', () {
      const source = '''
export 'package:jaspr/jaspr.dart';
import 'package:jaspr/dom.dart';

class A {}
''';
      final removed = removeImports(source, {importJaspr, importJasprDom});
      expect(removed, contains("export 'package:jaspr/jaspr.dart';"));
      expect(removed, isNot(contains("import 'package:jaspr/dom.dart';")));
    });

    test('removes import with show/as clauses', () {
      const source = '''
import 'package:jaspr/dom.dart' as dom show div;

class A {}
''';
      final removed = removeImports(source, {importJasprDom});
      expect(removed.trim(), 'class A {}');
    });
  });

  group('syncImports', () {
    test('adds missing and removes unused in one pass', () {
      const source = '''
import 'package:jaspr/dom.dart';

class Home extends StatelessComponent {
  Component build(BuildContext context) => Component.empty();
}
''';
      final result = syncImports(source);
      expect(result.removed, {importJasprDom});
      expect(result.added, {importJaspr});
      expect(result.source, contains("import 'package:jaspr/jaspr.dart';"));
      expect(result.source, isNot(contains("import 'package:jaspr/dom.dart';")));
    });

    test('removeUnused false only adds', () {
      const source = '''
import 'package:jaspr/dom.dart';

class Home extends StatelessComponent {}
''';
      final result = syncImports(source, removeUnused: false);
      expect(result.removed, isEmpty);
      expect(result.added, {importJaspr});
      expect(result.source, contains("import 'package:jaspr/dom.dart';"));
    });
  });

  group('Jaspr templates', () {
    final files = {
      'server_mode': [
        'lib/main.server.dart',
        'lib/main.client.dart',
        'lib/main.server.options.dart',
        'lib/components/counter.dart',
        'lib/pages/home.dart',
      ],
      'client_mode': ['lib/main.client.dart'],
    };
    for (final MapEntry(key: mode, value: paths) in files.entries) {
      for (final path in paths) {
        test('leaves $mode $path unchanged', () {
          final source = templateFile(mode, path);
          final result = syncImports(source, path: '/work/$path');
          expect(result.added, isEmpty);
          expect(result.removed, isEmpty);
          expect(result.source, source);
        });
      }
    }

    test('never adds jaspr/client.dart to main.server.dart', () {
      final source = templateFile('server_mode', 'lib/main.server.dart');
      expect(
        detectImportUris(source, path: '/work/lib/main.server.dart'),
        isNot(contains(importJasprClient)),
      );
    });

    test(
      'removes a client import an earlier sync added to main.server.dart',
      () {
        final source = templateFile('server_mode', 'lib/main.server.dart')
            .replaceFirst(
              "import 'package:jaspr/server.dart';",
              "import 'package:jaspr/client.dart';\n"
                  "import 'package:jaspr/server.dart';",
            );
        final result = syncImports(source, path: '/work/lib/main.server.dart');
        expect(result.removed, {importJasprClient});
        expect(result.added, isEmpty);
      },
    );

    test('never adds jaspr/server.dart to a client entrypoint', () {
      const source = '''
import 'package:jaspr/client.dart';

void main() {
  runApp(Document(title: 'x', body: div([])));
}
''';
      expect(
        detectImportUris(source, path: '/work/lib/main.client.dart'),
        isNot(contains(importJasprServer)),
      );
    });

    test('adds the environment import a bare entrypoint needs', () {
      const source = '''
void main() {
  runApp(App());
}
''';
      expect(
        detectImportUris(source, path: '/work/lib/main.client.dart'),
        {importJasprClient},
      );
      expect(
        detectImportUris(source, path: '/work/lib/main.server.dart'),
        {importJasprServer},
      );
      expect(detectImportUris(source, path: '/work/lib/app.dart'), isEmpty);
    });

    test('adds no jaspr.dart beside an environment import', () {
      const source = '''
import 'package:jaspr/server.dart';

class App extends StatelessComponent {}
''';
      expect(
        neededImports(source, path: '/work/lib/main.server.dart'),
        isEmpty,
      );
    });

    test('inserts imports below a library directive', () {
      const source = '''
/// The entrypoint.
library;

void main() {
  runApp(App());
}
''';
      final result = syncImports(source, path: '/work/lib/main.server.dart');
      expect(result.added, {importJasprServer});
      expect(
        result.source,
        startsWith(
          "/// The entrypoint.\nlibrary;\nimport 'package:jaspr/server.dart';",
        ),
      );
    });
  });

  group('plain Dart files', () {
    test('ignore markers in comments and strings', () {
      const source = r"""
/// Stores a [Key] for the cache, see `p(` in the docs.
// TODO: div() and Document() come later.
/* A block comment with runApp() and @client.
   /* nested: span() */ still a comment: text() */
const label = 'Key p( div( @client';
const query = "Document(";
const raw = r'button( $div(';
const multiline = '''
  StatelessComponent and Route( here
''';
final interpolated = 'count: ${count.toString()}';

int count = 0;
""";
      expect(detectImportUris(source, path: '/work/lib/cache.dart'), isEmpty);
      expect(
        syncImports(source, path: '/work/lib/cache.dart').source,
        source,
      );
    });

    test('still see code inside interpolations', () {
      const source = r'''
final html = 'body: ${div([])}';
''';
      expect(detectImportUris(source), {importJasprDom});
    });

    test('leave part files alone', () {
      const source = '''
part of 'app.dart';

class Helper extends StatelessComponent {}
''';
      expect(syncImports(source, path: '/work/lib/helper.dart').isNoOp, isTrue);
    });
  });
}
