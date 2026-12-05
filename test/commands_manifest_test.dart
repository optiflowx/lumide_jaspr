import 'dart:io';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:test/test.dart';

void main() {
  final manifest = LumideManifest.fromYaml(
    File('plugin.yaml').readAsStringSync(),
  );

  test('plugin.yaml lists every command with its runtime title', () {
    final manifestTitles = {
      for (final command in manifest.commands) command.id: command.title,
    };

    expect(manifestTitles, jasprCommandTitles);
  });

  test('command titles are unique', () {
    final titles = jasprCommandTitles.values.toList();

    expect(titles.toSet(), hasLength(titles.length));
  });

  test('every onCommand activation names a command', () {
    for (final event in manifest.activationEvents) {
      if (!event.startsWith('onCommand:')) {
        continue;
      }

      expect(
        jasprCommandTitles,
        contains(event.substring('onCommand:'.length)),
      );
    }
  });

  test('settings match the plugin defaults', () {
    final defaults = {
      for (final property in manifest.configuration)
        property.key: property.defaultValue,
    };

    expect(defaults, {
      confLogEntryLimit: defaultLogEntryLimit,
      confAutoImportOnSave: defaultAutoImportOnSave,
      confDebugTarget: defaultDebugTarget,
      confRemoveUnusedImportsOnSave: defaultRemoveUnusedImportsOnSave,
    });
  });

  test('the debug target setting offers the targets the plugin reads', () {
    final debugTarget = manifest.configuration.singleWhere(
      (property) => property.key == confDebugTarget,
    );

    expect(debugTarget.enumValues, [
      debugTargetAuto,
      debugTargetServer,
      debugTargetClient,
    ]);
  });
}
