import 'dart:async';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/import_assist.dart';
import 'package:lumide_jaspr/src/services/log_service.dart';
import 'package:lumide_jaspr/src/services/project_service.dart';
import 'package:path/path.dart' as path;

/// Syncs Jaspr-related imports after snippet use / on save (add + remove unused).
class ImportAssistService {
  ImportAssistService(
    this.context,
    this.projectService,
    this.logService,
  );

  final LumideContext context;
  final ProjectService projectService;
  final LogService logService;

  /// Lumide's own Save command, run after an on-save edit so the buffer is
  /// not left dirty.
  static const String saveCommand = 'builtin.save';

  /// Files saved again by this service, whose next save event is its own.
  final Set<String> _resaving = {};

  Future<void> init() async {
    context.workspace.onDidSaveTextDocument((uri) {
      unawaited(_syncOnSave(uri));
    });
  }

  Future<void> _syncOnSave(String uri) async {
    final filePath = _pathFromUri(uri);
    if (filePath == null || _resaving.remove(path.normalize(filePath))) {
      return;
    }

    final result = await syncImportsForUri(uri, quiet: true);
    if (result == null || result.isNoOp) {
      return;
    }

    await _saveAgain(filePath);
  }

  /// Saves the active document again after its imports changed on save.
  Future<void> _saveAgain(String filePath) async {
    final key = path.normalize(filePath);
    _resaving.add(key);
    try {
      final saved = await context.commands.executeCommand(saveCommand);
      if (!saved) {
        _resaving.remove(key);
      }
    } catch (e) {
      _resaving.remove(key);
      logService.warn('Could not save $filePath after syncing imports: $e');
    }
  }

  Future<void> ensureImportsForActiveDocument() async {
    final uri = await context.editor.getActiveDocumentUri();
    if (uri == null || uri.isEmpty) {
      await context.window.showMessage(
        'No active document.',
        type: MessageType.warning,
      );
      return;
    }
    final result = await syncImportsForUri(uri, quiet: false);
    if (result == null) return;
    if (result.isNoOp) {
      await context.window.showMessage('Jaspr imports already up to date.');
      return;
    }

    final parts = <String>[];
    if (result.added.isNotEmpty) {
      parts.add('added ${result.added.length}');
    }
    if (result.removed.isNotEmpty) {
      parts.add('removed ${result.removed.length}');
    }
    await context.window.showMessage(
      'Jaspr imports ${parts.join(', ')}.',
    );
  }

  /// Returns sync result, or null if the file was skipped.
  Future<ImportSyncResult?> syncImportsForUri(
    String uri, {
    required bool quiet,
  }) async {
    final filePath = _pathFromUri(uri);
    if (filePath == null || !filePath.endsWith('.dart')) {
      return null;
    }

    try {
      final projectRoot = await projectService.findProjectRootForPath(filePath);
      if (projectRoot == null ||
          !await projectService.isJasprProject(projectRoot)) {
        return null;
      }

      var removeUnused = true;
      if (quiet) {
        final autoEnabled = await context.workspace
                .getConfiguration(confAutoImportOnSave) as bool? ??
            defaultAutoImportOnSave;
        if (!autoEnabled) return null;

        removeUnused = await context.workspace
                .getConfiguration(confRemoveUnusedImportsOnSave) as bool? ??
            defaultRemoveUnusedImportsOnSave;
      }

      // Only the active editor can be edited in place; on save, other
      // documents (such as with Save All) are left alone rather than
      // rewritten on disk behind their editors.
      if (!await _isActiveDocument(filePath)) {
        return null;
      }

      final source = await context.editor.getDocumentText(uri) ??
          await context.fs.readString(filePath);
      final result = syncImports(
        source,
        path: filePath,
        removeUnused: removeUnused,
      );
      if (result.source == source) {
        return ImportSyncResult(source: source);
      }

      final applied = await _applySource(
        uri: uri,
        filePath: filePath,
        original: source,
        updated: result.source,
      );
      if (!applied) {
        if (!quiet) {
          await context.window.showMessage(
            'Failed to update imports for ${path.basename(filePath)}.',
            type: MessageType.error,
          );
        }
        return null;
      }

      logService.info(
        'Synced imports in $filePath '
        '(+${result.added.length}/-${result.removed.length})',
      );
      return result;
    } catch (e, st) {
      logService.error('Import assist failed for $uri', e, st);
      if (!quiet) {
        await context.window.showMessage(
          'Import assist failed: $e',
          type: MessageType.error,
        );
      }
      return null;
    }
  }

  /// Back-compat entry used by older call sites / tests conceptually.
  Future<Set<String>?> ensureImportsForUri(
    String uri, {
    required bool quiet,
  }) async {
    final result = await syncImportsForUri(uri, quiet: quiet);
    return result?.added;
  }

  Future<bool> _applySource({
    required String uri,
    required String filePath,
    required String original,
    required String updated,
  }) async {
    if (!await _isActiveDocument(filePath)) {
      return false;
    }

    final lines = original.split('\n');
    final endLine = lines.isEmpty ? 0 : lines.length - 1;
    final endColumn = lines.isEmpty ? 0 : lines.last.length;
    await context.editor.replaceText(
      startLine: 0,
      startColumn: 0,
      endLine: endLine,
      endColumn: endColumn,
      newText: updated,
    );
    return true;
  }

  Future<bool> _isActiveDocument(String filePath) async {
    final activeUri = await context.editor.getActiveDocumentUri();
    if (activeUri == null) {
      return false;
    }

    final activePath = _pathFromUri(activeUri);
    return activePath != null && path.equals(activePath, filePath);
  }

  String? _pathFromUri(String uriOrPath) {
    if (uriOrPath.isEmpty) return null;
    final parsed = Uri.tryParse(uriOrPath);
    if (parsed != null && parsed.isScheme('file')) {
      return parsed.toRealPath();
    }
    return uriOrPath;
  }

  Future<void> dispose() async {}
}
