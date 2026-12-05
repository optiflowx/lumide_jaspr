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

    jasprService
      ..onServe = runService.serve
      ..onDebug = runService.debug
      ..onStop = runService.stop;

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
    await Future.wait([
      context.commands.registerCommand(
        id: cmdJasprDoctor,
        title: 'Jaspr: Doctor',
        callback: _guard(
          context,
          'Jaspr: Doctor',
          ([args]) => jasprService.doctor(),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprClean,
        title: 'Jaspr: Clean',
        callback: _guard(
          context,
          'Jaspr: Clean',
          ([args]) => jasprService.clean(),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprCreate,
        title: 'Jaspr: New Project',
        callback: _guard(
          context,
          'Jaspr: New Project',
          ([args]) => jasprService.create(),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprServe,
        title: 'Jaspr: Serve',
        callback: _guard(
          context,
          'Jaspr: Serve',
          ([args]) => runService.serve(),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprDebug,
        title: 'Jaspr: Debug',
        callback: _guard(
          context,
          'Jaspr: Debug',
          ([args]) => runService.debug(),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprStop,
        title: 'Jaspr: Stop',
        callback: _guard(context, 'Jaspr: Stop', ([args]) => runService.stop()),
      ),
      context.commands.registerCommand(
        id: cmdJasprTools,
        title: 'Jaspr: Tools Menu',
        callback: _guard(
          context,
          'Jaspr: Tools Menu',
          ([args]) => jasprService.showToolsMenu(args),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprCleanForContext,
        title: 'Jaspr: Clean Here',
        callback: _guard(
          context,
          'Jaspr: Clean Here',
          ([args]) => jasprService.cleanForContext(args),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprDoctorForContext,
        title: 'Jaspr: Doctor Here',
        callback: _guard(
          context,
          'Jaspr: Doctor Here',
          ([args]) => jasprService.doctorForContext(args),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprCreateForContext,
        title: 'Jaspr: New Project Here',
        callback: _guard(
          context,
          'Jaspr: New Project Here',
          ([args]) => jasprService.createForContext(args),
        ),
      ),
      context.commands.registerCommand(
        id: cmdJasprEnsureImports,
        title: 'Jaspr: Ensure Imports',
        callback: _guard(
          context,
          'Jaspr: Ensure Imports',
          ([args]) => importAssistService.ensureImportsForActiveDocument(),
        ),
      ),
    ]);
  }

  /// Runs a command's [action], showing its failure, such as a workspace
  /// without a project, instead of throwing it at Lumide.
  Future<void> Function([Map<String, dynamic>? args]) _guard(
    LumideContext context,
    String title,
    Future<void> Function([Map<String, dynamic>? args]) action,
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
