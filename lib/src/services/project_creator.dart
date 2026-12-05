import 'dart:async';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/jaspr_service.dart';
import 'package:lumide_jaspr/src/services/project_service.dart';
import 'package:lumide_jaspr/src/services/sdk_manager.dart';

/// The project templates `plugin.yaml` declares, by id.
enum JasprProjectTemplate {
  staticSite('jaspr.static', mode: 'static', routing: 'multi-page'),
  serverSite('jaspr.server', mode: 'server', routing: 'multi-page'),
  clientApp('jaspr.client', mode: 'client', routing: 'single-page'),
  docsSite('jaspr.docs', template: 'docs');

  const JasprProjectTemplate(
    this.id, {
    this.mode,
    this.routing,
    this.template,
  });

  /// The template's id in `plugin.yaml`.
  final String id;

  /// The `--mode` of `jaspr create`, or null for a [template].
  final String? mode;

  /// The `--routing` used when the request has none.
  final String? routing;

  /// The `--template` of `jaspr create`.
  final String? template;

  static JasprProjectTemplate? byId(String id) {
    for (final template in values) {
      if (template.id == id) {
        return template;
      }
    }

    return null;
  }

  /// What `jaspr create` is told for [request]. Only the fields this
  /// template declares are read; the backend only in server mode.
  JasprCreateOptions optionsFor(LumideProjectCreateRequest request) {
    final pubGet = switch (request.values['pubGet']) {
      final bool flag => flag,
      _ => true,
    };
    if (template case final template?) {
      return JasprCreateOptions(template: template, pubGet: pubGet);
    }

    String valueOf(String field, String fallback) =>
        switch (request.text(field).trim()) {
          '' => fallback,
          final value => value,
        };

    return JasprCreateOptions(
      mode: mode,
      routing: valueOf('routing', routing ?? 'none'),
      flutter: valueOf('flutter', 'none'),
      backend: switch (this) {
        serverSite => valueOf('backend', 'none'),
        _ => null,
      },
      pubGet: pubGet,
    );
  }
}

/// Creates projects with `jaspr create`, from the templates `plugin.yaml`
/// declares, as Lumide's New Project dialog asks. Works without a
/// workspace, as from the Welcome screen.
class ProjectCreator {
  const ProjectCreator({required this.jasprService, required this.sdkManager});

  final JasprService jasprService;
  final SdkManager sdkManager;

  static const String missingCliMessage =
      'The Jaspr CLI is not installed. Run `dart pub global activate '
      'jaspr_cli`, then try again.';

  /// Has Lumide send the templates' requests here.
  void register(LumideProjects projects) {
    for (final template in JasprProjectTemplate.values) {
      projects.onCreate(template.id, create);
    }
  }

  Future<LumideProjectCreation> create(
    LumideProjectCreateRequest request,
  ) async {
    final template = JasprProjectTemplate.byId(request.templateId);
    if (template == null) {
      throw JasprProjectException(
        'Unknown Jaspr template ${request.templateId}.',
      );
    }
    if (reservedProjectNames.contains(request.name)) {
      throw JasprProjectException(
        'You may not use "${request.name}" as the name for a Jaspr project.',
      );
    }

    sdkManager.clearCache();
    final version = await sdkManager.getJasprVersion();
    if (version == null) {
      throw const JasprProjectException(missingCliMessage);
    }
    if (compareSemver(version, minimumJasprVersion) < 0) {
      throw JasprProjectException(
        'jaspr_cli $version is too old for these templates. Run `jaspr '
        'update` to get $minimumJasprVersion or newer, then try again.',
      );
    }

    final options = template.optionsFor(request);
    final creation = await jasprService.runCreate(
      options,
      parent: request.parent,
      name: request.name,
      showOutput: false,
    );
    if (!creation.created) {
      throw JasprProjectException(
        'jaspr create failed: ${creation.create.failureOf('create')}',
      );
    }

    if (creation.packagesFailed) {
      _warnAfterOpening(creation.packagesWarning(request.name));
    }
    return LumideProjectCreation(openFiles: [options.entryFile]);
  }

  /// Shows [warning] once the project is returned, since a creation
  /// carries no message, and never fails the creation.
  void _warnAfterOpening(String warning) {
    unawaited(
      Future(() async {
        try {
          await jasprService.context.window.showMessage(
            warning,
            type: MessageType.warning,
          );
        } catch (_) {}
      }),
    );
  }
}
