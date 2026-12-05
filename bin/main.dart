import 'dart:async';
import 'dart:io';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:lumide_jaspr/src/constants.dart';

/// Errors nobody awaited would end the plugin process, taking every Jaspr
/// feature with it, so they are logged instead.
void main() => runZonedGuarded(
  () => JasprPlugin().run(),
  (error, stackTrace) =>
      stderr.writeln('[ERROR] Uncaught: $error\n$stackTrace'),
);

typedef _CommandAction = Future<void> Function([Map<String, dynamic>? args]);

class JasprPlugin extends LumidePlugin {
  late LogService logService;
  late StatusBarService statusBarService;
  late ProjectService projectService;
  late SdkManager sdkManager;
  late JasprService jasprService;
  late ServeDaemonService daemonService;
  late DebugSessionService debugSessionService;
  late RunService runService;
  late ImportAssistService importAssistService;

  @override
  Future<void> onActivate(LumideContext context) async {
    logService = LogService(log);
    statusBarService = StatusBarService(context);
    projectService = ProjectService(context);
    sdkManager = SdkManager(context);
    final processHub = ProcessHub(context.shell);
    jasprService = JasprService(
      context,
      projectService,
      sdkManager,
      statusBarService,
      logService,
      processHub: processHub,
    );
    daemonService = ServeDaemonService(
      sdkManager: sdkManager,
      logService: logService,
      processHub: processHub,
    );
    // First, as the New Project dialog may start the plugin without a
    // workspace.
    ProjectCreator(
      jasprService: jasprService,
      sdkManager: sdkManager,
    ).register(context.projects);
    debugSessionService = DebugSessionService(context, logService);
    runService = RunService(
      context: context,
      projectService: projectService,
      jasprService: jasprService,
      daemonService: daemonService,
      debugSessionService: debugSessionService,
      statusBarService: statusBarService,
      logService: logService,
    );
    importAssistService = ImportAssistService(
      context,
      projectService,
      logService,
    );

    jasprService.isRunning = () => runService.isRunning;

    await runService.init();
    await statusBarService.init();
    await importAssistService.init();

    unawaited(
      jasprService.checkSdk().catchError((Object e, StackTrace st) {
        logService.error('Failed to check the Jaspr CLI', e, st);
      }),
    );

    await _registerCommands(context);
    await _registerMenuActions(context);
  }

  Future<void> _registerCommands(LumideContext context) async {
    final actions = <String, _CommandAction>{
      cmdJasprDoctor: ([args]) => jasprService.doctor(),
      cmdJasprClean: ([args]) => jasprService.clean(null, positionOf(args)),
      cmdJasprCreate: ([args]) => jasprService.create(),
      cmdJasprServe: ([args]) => runService.serve(position: positionOf(args)),
      cmdJasprDebug: ([args]) => runService.debug(position: positionOf(args)),
      cmdJasprStop: ([args]) => runService.stop(),
      cmdJasprOpenInBrowser: ([args]) => runService.openInBrowser(),
      cmdJasprBuild: jasprService.build,
      cmdJasprMigrate: jasprService.migrate,
      cmdJasprConvertHtml: jasprService.convertHtml,
      cmdJasprUpdate: jasprService.updateCli,
      cmdJasprTools: jasprService.showToolsMenu,
      cmdJasprCleanForContext: ([args]) => jasprService.cleanForContext(args),
      cmdJasprDoctorForContext: ([args]) =>
          jasprService.doctorForContext(args),
      cmdJasprCreateForContext: ([args]) =>
          jasprService.createForContext(args),
      cmdJasprEnsureImports: ([args]) =>
          importAssistService.ensureImportsForActiveDocument(),
    };

    await Future.wait([
      for (final MapEntry(key: id, value: action) in actions.entries)
        context.commands.registerCommand(
          id: id,
          title: commandTitle(id),
          callback: _guard(context, commandTitle(id), action),
        ),
    ]);
  }

  /// Runs a command's [action], showing its failure, such as a workspace
  /// without a project, instead of throwing it at Lumide.
  _CommandAction _guard(
    LumideContext context,
    String title,
    _CommandAction action,
  ) {
    return ([args]) async {
      try {
        await action(args);
      } catch (e, st) {
        logService.error('$title failed', e, st);
        final message = switch (e) {
          JasprProjectException() => '$e',
          _ => '$title failed: $e',
        };
        try {
          await context.window.showMessage(message, type: MessageType.error);
        } catch (_) {
          // Lumide is going away.
        }
      }
    };
  }

  Future<void> _registerMenuActions(LumideContext context) async {
    await Future.wait([
      context.menus.registerAction(
        const LumideMenuAction(
          id: 'create_file_tree',
          title: 'Create Jaspr Project Here',
          command: cmdJasprCreateForContext,
          location: LumideMenuLocation.fileTreeItem,
          group: 'create',
          priority: 130,
        ),
      ),
      context.menus.registerAction(
        const LumideMenuAction(
          id: 'clean_file_tree',
          title: 'Jaspr Clean',
          command: cmdJasprCleanForContext,
          location: LumideMenuLocation.fileTreeItem,
          group: 'tools',
          priority: 100,
        ),
      ),
      context.menus.registerAction(
        const LumideMenuAction(
          id: 'doctor_file_tree',
          title: 'Jaspr Doctor',
          command: cmdJasprDoctorForContext,
          location: LumideMenuLocation.fileTreeItem,
          group: 'tools',
          priority: 90,
        ),
      ),
    ]);
  }

  @override
  Future<void> onDeactivate() async {
    await importAssistService.dispose();
    await runService.dispose();
    await jasprService.dispose();
    await statusBarService.dispose();
  }
}
