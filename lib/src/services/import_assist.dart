import 'package:lumide_import_assist/lumide_import_assist.dart' as assist;

export 'package:lumide_import_assist/lumide_import_assist.dart'
    show ImportSyncResult, insertImports, removeImports;

const String importJaspr = 'package:jaspr/jaspr.dart';
const String importJasprDom = 'package:jaspr/dom.dart';
const String importJasprClient = 'package:jaspr/client.dart';
const String importJasprServer = 'package:jaspr/server.dart';
const String importJasprRouter = 'package:jaspr_router/jaspr_router.dart';
const String importJasprFlutterEmbed =
    'package:jaspr_flutter_embed/jaspr_flutter_embed.dart';
const String importJasprTest = 'package:jaspr_test/jaspr_test.dart';

const List<String> managedImportUris = [
  importJaspr,
  importJasprDom,
  importJasprClient,
  importJasprServer,
  importJasprRouter,
  importJasprFlutterEmbed,
  importJasprTest,
];

final Set<String> managedImportUriSet = Set<String>.unmodifiable(
  managedImportUris,
);

/// Jaspr-specific import detection pack for [assist].
class JasprImportPack implements assist.ImportPack {
  const JasprImportPack();

  @override
  String get id => 'jaspr';

  @override
  assist.ImportSyntax get syntax => jasprDartImportSyntax;

  @override
  Set<String> get managedUris => managedImportUriSet;

  @override
  Set<String> detectNeeded(String source, {String? path}) =>
      detectImportUris(source, path: path);
}

const jasprImportPack = JasprImportPack();

/// Whether import assist may edit [source] at [path].
///
/// Part files cannot have imports, and generated files (such as Jaspr's
/// `main.server.options.dart`) use symbols the markers do not know, so their
/// imports would look unused.
bool canSyncImports(String source, {String? path}) {
  final fileName = _fileName(path);
  final isGenerated = _generatedSuffixes.any(fileName.endsWith);
  if (isGenerated) {
    return false;
  }

  return !_partOfDirective.hasMatch(codeWithoutCommentsAndStrings(source));
}

/// Detects which Jaspr-related import URIs [source] likely needs.
///
/// Markers match code only, never comments or strings. Server entrypoints
/// (`*.server.dart`) never need `jaspr/client.dart` and client entrypoints
/// (`*.client.dart`) never need `jaspr/server.dart`: importing both makes
/// `runApp` and `Jaspr` ambiguous. An environment import already present
/// elsewhere is kept, since it brings much more than the markers know.
Set<String> detectImportUris(String source, {String? path}) {
  final needed = <String>{};
  final fileName = _fileName(path);
  final isTestFile = fileName.endsWith('_test.dart');
  final isServerEntrypoint = fileName.endsWith('.server.dart');
  final isClientEntrypoint = fileName.endsWith('.client.dart');
  final code = codeWithoutCommentsAndStrings(source);
  final existing = assist.dartImportSyntax.existingModules(source);
  final startsApp = _hasAny(code, _entrypointMarkers);

  final needsClient =
      existing.contains(importJasprClient) ||
      _hasAny(code, _jasprClientMarkers) ||
      (isClientEntrypoint && startsApp);
  final needsServer =
      existing.contains(importJasprServer) ||
      _hasAny(code, _jasprServerMarkers) ||
      (isServerEntrypoint && startsApp);

  if (_hasAny(code, _jasprDomMarkers)) {
    needed.add(importJasprDom);
  }
  if (needsClient && !isServerEntrypoint) {
    needed.add(importJasprClient);
  }
  if (needsServer && !isClientEntrypoint) {
    needed.add(importJasprServer);
  }
  if (_hasAny(code, _jasprRouterMarkers)) {
    needed.add(importJasprRouter);
  }
  if (_hasAny(code, _jasprFlutterEmbedMarkers)) {
    needed.add(importJasprFlutterEmbed);
  }
  if (isTestFile && _hasAny(code, _jasprTestMarkers)) {
    needed.add(importJasprTest);
  }

  if (_hasAny(code, _jasprCoreMarkers)) {
    // `jaspr/client.dart` and `jaspr/server.dart` export `jaspr.dart`, minus
    // the `runApp` and `Document` they replace, so adding `jaspr.dart` next
    // to them is redundant at best and ambiguous at worst.
    final hasEnvironmentImport = needed.any(_environmentImports.contains);
    if (!hasEnvironmentImport || existing.contains(importJaspr)) {
      needed.add(importJaspr);
    }
  }

  return needed;
}

/// Returns package URIs needed by [source] but not yet imported/exported.
Set<String> neededImports(String source, {String? path}) {
  if (!canSyncImports(source, path: path)) {
    return const {};
  }

  return assist.neededImports(source, jasprImportPack, path: path);
}

/// Managed import URIs present as `import` directives but not needed by usage.
Set<String> unusedImports(String source, {String? path}) {
  if (!canSyncImports(source, path: path)) {
    return const {};
  }

  return assist.unusedImports(source, jasprImportPack, path: path);
}

/// Removes unused managed imports, then adds any still missing.
assist.ImportSyncResult syncImports(
  String source, {
  String? path,
  bool removeUnused = true,
}) {
  if (!canSyncImports(source, path: path)) {
    return assist.ImportSyncResult(source: source);
  }

  return assist.syncImports(
    source,
    jasprImportPack,
    path: path,
    removeUnused: removeUnused,
  );
}

/// Dart import syntax that also keeps imports below a `library;` directive.
///
/// Jaspr's entrypoint templates start with a doc comment and `library;`, and
/// an import inserted above `library;` does not compile.
class JasprDartImportSyntax implements assist.ImportSyntax {
  const JasprDartImportSyntax();

  static const _dart = assist.dartImportSyntax;
  static final _libraryDirective = RegExp(r'^library\b');

  @override
  String get languageId => _dart.languageId;

  @override
  Set<String> existingModules(String source) => _dart.existingModules(source);

  @override
  Set<String> existingImportModules(String source) =>
      _dart.existingImportModules(source);

  @override
  String? moduleFromLine(String line) => _dart.moduleFromLine(line);

  @override
  String formatImport(String module) => _dart.formatImport(module);

  @override
  bool isDirectiveOrPreambleLine(String line) =>
      _dart.isDirectiveOrPreambleLine(line) ||
      _libraryDirective.hasMatch(line.trimLeft());

  @override
  bool isSkippablePreambleLine(String line) =>
      _dart.isSkippablePreambleLine(line);
}

const jasprDartImportSyntax = JasprDartImportSyntax();

/// [source] with comments and string literals blanked out, line breaks
/// kept, so markers only match code. Interpolated expressions stay, since
/// they are code.
String codeWithoutCommentsAndStrings(String source) =>
    _CodeScanner(source).scan();

class _CodeScanner {
  _CodeScanner(this._source);

  final String _source;
  final StringBuffer _out = StringBuffer();
  int _index = 0;

  String scan() {
    _code(isInterpolation: false);
    return _out.toString();
  }

  bool get _atEnd => _index >= _source.length;

  /// Copies code, up to the `}` that closes an interpolation when
  /// [isInterpolation] is set.
  void _code({required bool isInterpolation}) {
    var braceDepth = 0;
    while (!_atEnd) {
      final char = _source[_index];
      if (_source.startsWith('//', _index)) {
        _lineComment();
        continue;
      }
      if (_source.startsWith('/*', _index)) {
        _blockComment();
        continue;
      }
      if (char == "'" || char == '"') {
        _string(isRaw: false);
        continue;
      }
      if (char == 'r' && _startsRawString()) {
        _blank(1);
        _string(isRaw: true);
        continue;
      }
      if (isInterpolation && char == '{') {
        braceDepth++;
      }
      if (isInterpolation && char == '}') {
        if (braceDepth == 0) {
          return;
        }
        braceDepth--;
      }

      _out.write(char);
      _index++;
    }
  }

  bool _startsRawString() {
    final next = _index + 1;
    if (next >= _source.length) {
      return false;
    }
    final quote = _source[next];
    if (quote != "'" && quote != '"') {
      return false;
    }

    final isPartOfIdentifier =
        _index > 0 && _identifierChar.hasMatch(_source[_index - 1]);
    return !isPartOfIdentifier;
  }

  void _lineComment() {
    while (!_atEnd && _source[_index] != '\n') {
      _blank(1);
    }
  }

  void _blockComment() {
    var depth = 0;
    while (!_atEnd) {
      if (_source.startsWith('/*', _index)) {
        depth++;
        _blank(2);
        continue;
      }
      if (_source.startsWith('*/', _index)) {
        depth--;
        _blank(2);
        if (depth == 0) {
          return;
        }
        continue;
      }
      _blank(1);
    }
  }

  void _string({required bool isRaw}) {
    final quote = _source[_index];
    final tripleQuote = quote * 3;
    final isMultiline = _source.startsWith(tripleQuote, _index);
    final delimiter = switch (isMultiline) {
      true => tripleQuote,
      false => quote,
    };
    _blank(delimiter.length);

    while (!_atEnd) {
      if (_source.startsWith(delimiter, _index)) {
        _blank(delimiter.length);
        return;
      }

      final char = _source[_index];
      if (char == '\n' && !isMultiline) {
        return;
      }
      if (!isRaw && char == r'\') {
        _blank(2);
        continue;
      }
      if (!isRaw && _source.startsWith(r'${', _index)) {
        _blank(2);
        _code(isInterpolation: true);
        _blank(1);
        continue;
      }
      _blank(1);
    }
  }

  /// Replaces the next [count] characters with spaces, keeping line breaks.
  void _blank(int count) {
    for (var i = 0; i < count && !_atEnd; i++) {
      final char = _source[_index];
      _out.write(switch (char) {
        '\n' => '\n',
        _ => ' ',
      });
      _index++;
    }
  }
}

String _fileName(String? path) =>
    path == null ? '' : path.replaceAll('\\', '/').split('/').last;

const _environmentImports = {importJasprClient, importJasprServer};

const _generatedSuffixes = [
  '.g.dart',
  '.freezed.dart',
  '.options.dart',
  '.imports.dart',
];

final _partOfDirective = RegExp(r'^\s*part\s+of\b', multiLine: true);

final _identifierChar = RegExp(r'[A-Za-z0-9_$]');

bool _hasAny(String source, List<RegExp> patterns) {
  for (final pattern in patterns) {
    if (pattern.hasMatch(source)) return true;
  }
  return false;
}

final _jasprCoreMarkers = <RegExp>[
  RegExp(r'\bStatelessComponent\b'),
  RegExp(r'\bStatefulComponent\b'),
  RegExp(r'\bAsyncStatelessComponent\b'),
  RegExp(r'\bInheritedComponent\b'),
  RegExp(r'\bBuildContext\b'),
  RegExp(r'\bComponent\.'),
  RegExp(r'\.fragment\s*\('),
  RegExp(r'\.text\s*\('),
  RegExp(r'\.empty\s*\('),
  RegExp(r'\bState\s*<'),
  RegExp(r'\bKey\b'),
  // The annotation comes from `jaspr.dart`. A `@client` component is also
  // built on the server, so it must never import `jaspr/client.dart`.
  RegExp(r'@client\b'),
];

final _jasprDomMarkers = <RegExp>[
  RegExp(r'\bdiv\s*\('),
  RegExp(r'\bp\s*\('),
  RegExp(r'\ba\s*\('),
  RegExp(r'\bspan\s*\('),
  RegExp(r'\bbutton\s*\('),
  RegExp(r'\bh[1-6]\s*\('),
  RegExp(r'\bimg\s*\('),
  RegExp(r'\bul\s*\('),
  RegExp(r'\bli\s*\('),
  RegExp(r'\bform\s*\('),
  RegExp(r'\binput\s*\('),
  RegExp(r'\bevents\s*\('),
  RegExp(r'\bStyles\s*\('),
  RegExp(r'@css\b'),
  RegExp(r'\bcss\s*\('),
  RegExp(r'\btext\s*\('),
];

// `jaspr.dart`, `jaspr/client.dart` and `jaspr/server.dart` all export
// `runApp`, so starting an app only says which import an entrypoint needs.
final _entrypointMarkers = <RegExp>[
  RegExp(r'\brunApp\s*\('),
  RegExp(r'\bJaspr\.initializeApp\s*\('),
];

final _jasprClientMarkers = <RegExp>[
  RegExp(r'\bClientApp\b'),
  RegExp(r'\bClientOptions\b'),
];

final _jasprServerMarkers = <RegExp>[
  RegExp(r'\bDocument\s*\('),
  RegExp(r'\bserveApp\s*\('),
  RegExp(r'\bServerApp\b'),
  RegExp(r'\bServerOptions\b'),
];

final _jasprRouterMarkers = <RegExp>[
  RegExp(r'\bRoute\s*\('),
  RegExp(r'\bRouter\s*\('),
  RegExp(r'\bLink\s*\('),
  RegExp(r'\bRouterState\b'),
];

final _jasprFlutterEmbedMarkers = <RegExp>[
  RegExp(r'\bFlutterEmbedView\b'),
  RegExp(r'\bFlutterApp\b'),
];

final _jasprTestMarkers = <RegExp>[
  RegExp(r'\btestComponents\s*\('),
  RegExp(r'\bpumpComponent\s*\('),
  RegExp(r'\bfindsOneComponent\b'),
];
