import 'dart:io';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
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

  test('commands that need no project start the plugin', () {
    expect(
      manifest.activationEvents,
      containsAll([
        'onCommand:$cmdJasprCreate',
        'onCommand:$cmdJasprDoctor',
        'onCommand:$cmdJasprUpdate',
      ]),
    );
  });

  test('a Jaspr project in a subfolder starts the plugin', () {
    expect(
      manifest.activationEvents,
      contains('workspaceContains:**/pubspec.yaml'),
    );
  });

  test('plugin.yaml declares the project templates the code creates', () {
    expect(
      [for (final template in manifest.projectTemplates) template.id],
      [for (final template in JasprProjectTemplate.values) template.id],
    );
  });

  test('every template starts the plugin', () {
    final templateActivations = [
      for (final event in manifest.activationEvents)
        if (event.startsWith('onProjectTemplate:'))
          event.substring('onProjectTemplate:'.length),
    ];

    expect(templateActivations, [
      for (final template in JasprProjectTemplate.values) template.id,
    ]);
  });

  test('template choices default to one of their options', () {
    for (final template in manifest.projectTemplates) {
      for (final field in template.fields) {
        if (field.type != LumideProjectFieldType.select) {
          continue;
        }

        final values = [for (final option in field.options) option.value];
        expect(values, contains(field.defaultValue), reason: field.id);
      }
    }
  });

  test('client apps offer no multi-page routing, which client mode lacks', () {
    final client = manifest.projectTemplates.singleWhere(
      (template) => template.id == JasprProjectTemplate.clientApp.id,
    );
    final routing = client.fields.singleWhere((field) => field.id == 'routing');

    expect(
      [for (final option in routing.options) option.value],
      isNot(contains('multi-page')),
    );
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
