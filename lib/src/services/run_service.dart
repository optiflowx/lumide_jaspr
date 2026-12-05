import 'dart:async';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/debug_session_service.dart';
import 'package:lumide_jaspr/src/services/jaspr_service.dart';
import 'package:lumide_jaspr/src/services/launch_source_resolver.dart';
import 'package:lumide_jaspr/src/services/log_service.dart';
import 'package:lumide_jaspr/src/services/output_writer.dart';
import 'package:lumide_jaspr/src/services/project_service.dart';
import 'package:lumide_jaspr/src/services/serve_daemon_service.dart';
import 'package:lumide_jaspr/src/services/status_bar_service.dart';
import 'package:path/path.dart' as path;

enum _JasprLaunchMode { run, debug }

class RunService {
  RunService({
    required this.context,
    required this.projectService,
    required this.jasprService,
    required this.daemonService,
    required this.debugSessionService,
    required this.statusBarService,
    required this.logService,
  });

  final LumideContext context;
  final ProjectService projectService;
  final JasprService jasprService;
  final ServeDaemonService daemonService;
  final DebugSessionService debugSessionService;
  final StatusBarService statusBarService;
  final LogService logService;

  LumideOutputChannel? _channel;
  LumideOutputChannel? get channel => _channel;
  OutputWriter? _output;

  bool _isRunning = false;
  bool get isRunning => _isRunning;

  /// Set when Stop arrives while a launch is still preparing, before the
  /// daemon starts.
  bool _launchCancelled = false;

  _JasprLaunchMode? _launchMode;
  LumideLaunchKind? _activeLaunchKind;
  String? _activeLaunchConfigurationId;
  String? _runName;
  int _runId = 0;

  /// What a debug run attaches to ([confDebugTarget]). Lumide shows one
  /// debug session at a time, so a run attaches to one target only.
  String _debugTarget = defaultDebugTarget;

  /// Whether the daemon reported a server VM service in this run.
  bool _serverReported = false;

  /// The browser apps connected to this run, by the daemon's app ids.
  final Set<String> _appIds = {};

  /// Whether Lumide was told the run's VM service.
  bool _attachReported = false;

  /// The address the site is served at, once the daemon says.
  String? _servedUrl;

  Future<void> init() async {
    final logLimit =
        await context.workspace.getConfiguration(confLogEntryLimit) as int? ??
        defaultLogEntryLimit;

    final channel = await context.window.createOutputChannel(
      channelJaspr,
      maxEntries: logLimit,
    );
    _channel = channel;
    _output = OutputWriter(channel);

    debugSessionService.setOutputChannelId(_channel?.id);
    await debugSessionService.init(outputChannelId: _channel?.id);
    debugSessionService.onStopRequested = () => stop(confirm: false);

    daemonService.onEvent = _handleDaemonEvent;
    daemonService.onExit = (code) {
      _guard('handle the daemon exit', () => _handleDaemonExit(code));
    };

    context.launch.onResolveConfigurations(_resolveLaunchConfigurations);
    context.launch.onResolveConfiguration(_resolveSourceConfiguration);
    context.launch.onImportConfiguration(importVscodeJasprLaunch);
    context.launch.onConfigure(_handleConfigureRequest);
    context.launch.onLaunch(_handleLaunchRequest);
    context.launch.onReload(_handleReloadRequest);

    final initialConfigs = await _currentLaunchConfigurations();
    await context.launch.registerProvider(
      id: launchProviderJaspr,
      title: 'Jaspr',
      workspacePatterns: const ['pubspec.yaml'],
      kinds: const [
        LumideLaunchKind.run,
        LumideLaunchKind.debug,
      ],
      defaultKinds: const [
        LumideLaunchKind.run,
        LumideLaunchKind.debug,
      ],
      icon: iconGlobe,
      iconPath: assetIconJasprSolid,
      configurationSchema: 'schemas/launch.schema.json',
      configurationSnippets: const [
        {
          'name': 'Jaspr',
          'kinds': ['run', 'debug'],
          'config': {},
        },
        {
          'name': 'Jaspr (release)',
          'kinds': ['run', 'debug'],
          'config': {
            'args': ['--release'],
          },
        },
      ],
      configurationImports: const [
        LumideLaunchImportDescriptor(
          format: 'vscode',
          selectors: {
            'type': ['jaspr'],
          },
        ),
      ],
      priority: 90,
    );

    await context.launch.updateConfigurations(
      launchProviderJaspr,
      initialConfigs,
    );
    await statusBarService.setVisible(initialConfigs.isNotEmpty);

    context.workspace.onDidChangeFiles((event) {
      if (event.isOverflow || event.changes.any(_mayChangeProjects)) {
        unawaited(_refreshProjects());
      }
    });
    context.workspace.onDidSaveTextDocument((uri) {
      if (path.basename(uri) == 'pubspec.yaml') {
        unawaited(_refreshProjects());
      }
    });

    context.toolbar.onTap((id, position) {
      switch (id) {
        case cmdJasprServe:
          _guard('serve', serve);
        case cmdJasprDebug:
          _guard('debug', debug);
        case cmdJasprStop:
          _guard('stop', stop);
      }
    });
  }

  /// Runs [action] without awaiting it, logging its failure instead of
  /// letting it end the plugin.
  void _guard(String what, Future<void> Function() action) {
    unawaited(
      Future.sync(action).catchError((Object e, StackTrace st) {
        logService.error('Failed to $what', e, st);
      }),
    );
  }

  Future<List<LumideLaunchConfiguration>> _currentLaunchConfigurations() async {
    final projects = await projectService.findAllJasprProjects();
    if (projects.isEmpty) {
      return const [];
    }

    return [
      for (final project in projects)
        LumideLaunchConfiguration(
          id: 'jaspr:$project',
          label: path.basename(project),
          kinds: const [LumideLaunchKind.run, LumideLaunchKind.debug],
          description: project,
          icon: iconGlobe,
          iconPath: assetIconJaspr,
          noTint: true,
          arguments: {
            'canLaunch': true,
            'cwd': project,
            'targetLabel': path.basename(project),
            'targetTooltip': project,
          },
        ),
      const LumideLaunchConfiguration(
        id: 'jaspr.release',
        label: 'Jaspr (release)',
        kinds: [LumideLaunchKind.run, LumideLaunchKind.debug],
        icon: iconGlobe,
        iconPath: assetIconJaspr,
        noTint: true,
        arguments: {
          'canLaunch': true,
          'args': ['--release'],
        },
      ),
    ];
  }

  Future<void> refreshLaunchConfigurations() async {
    final configs = await _currentLaunchConfigurations();
    await context.launch.updateConfigurations(launchProviderJaspr, configs);
    await statusBarService.setVisible(configs.isNotEmpty);
  }

  Future<void>? _refreshing;
  bool _refreshAgain = false;

  /// Finds the workspace's Jaspr projects again after pubspec files
  /// changed. Changes arriving during a refresh lead to one more.
  Future<void> _refreshProjects() async {
    if (_refreshing != null) {
      _refreshAgain = true;
      return;
    }

    final refresh = _refreshProjectsNow();
    _refreshing = refresh;
    await refresh;
  }

  Future<void> _refreshProjectsNow() async {
    try {
      do {
        _refreshAgain = false;
        projectService.clearCaches();
        await refreshLaunchConfigurations();
      } while (_refreshAgain);
    } catch (e, st) {
      logService.error('Failed to refresh Jaspr projects', e, st);
    } finally {
      _refreshing = null;
    }
  }

  /// Whether [change] may add or remove a project: a pubspec, or a folder
  /// that may hold one being deleted or moved.
  static bool _mayChangeProjects(LumideFileChange change) {
    final paths = [change.uri, ?change.oldUri];
    if (paths.any((uri) => path.basename(uri) == 'pubspec.yaml')) {
      return true;
    }

    final movesFolder = path.extension(change.uri).isEmpty;
    return movesFolder &&
        (change.type == LumideFileChangeType.deleted ||
            change.type == LumideFileChangeType.renamed);
  }

  Future<List<LumideLaunchConfiguration>> _resolveLaunchConfigurations(
    LumideLaunchResolveRequest request,
  ) async {
    if (request.providerId != launchProviderJaspr) return const [];
    return _currentLaunchConfigurations();
  }

  Future<LumideLaunchResolution> _resolveSourceConfiguration(
    LumideLaunchSourceConfiguration source,
  ) async {
    final root = await projectService.getProjectRoot();
    return resolveJasprLaunchSource(source, projectRoot: root);
  }

  Future<LumideLaunchConfiguration?> _handleConfigureRequest(
    LumideLaunchConfigureRequest request,
  ) async {
    if (request.providerId != launchProviderJaspr) return null;

    // Host launch toolbar Stop button arrives as actionId: 'stop'
    // (same pattern as lumide_flutter).
    switch (request.actionId) {
      case 'stop':
        await stop(confirm: false);
        return request.configuration;
      default:
        return request.configuration;
    }
  }

  Future<void> _handleLaunchRequest(LumideLaunchRequest request) async {
    final kind = request.kind;
    final debugMode = kind == LumideLaunchKind.debug;
    try {
      await _start(
        mode: debugMode ? _JasprLaunchMode.debug : _JasprLaunchMode.run,
        configuration: request.configuration,
        launchKind: kind,
      );
    } catch (e, st) {
      logService.error('Failed to launch Jaspr', e, st);
      await context.window.showMessage(
        'Failed to start Jaspr: $e',
        type: MessageType.error,
      );
    }
  }

  /// Serves a Jaspr project; a project picker opens at [position].
  Future<void> serve({Map<String, int>? position}) async {
    await _start(mode: _JasprLaunchMode.run, position: position);
  }

  /// Serves a Jaspr project with the debugger attached; a project picker
  /// opens at [position].
  Future<void> debug({Map<String, int>? position}) async {
    await _start(mode: _JasprLaunchMode.debug, position: position);
  }

  /// Opens the site being served in the browser.
  Future<void> openInBrowser() async {
    final url = _servedUrl;
    if (!_isRunning || url == null) {
      await context.window.showMessage(
        'Jaspr is not serving a site yet.',
        type: MessageType.warning,
      );
      return;
    }

    await context.window.openUrl(url);
  }

  Future<void> _start({
    required _JasprLaunchMode mode,
    LumideLaunchConfiguration? configuration,
    LumideLaunchKind? launchKind,
    Map<String, int>? position,
  }) async {
    if (_isRunning) {
      await context.window.showMessage(
        'Jaspr is already running. Stop it first.',
        type: MessageType.warning,
      );
      return;
    }

    // Reserved before the first await, so a second launch arriving in the
    // meantime is turned away instead of starting another daemon.
    _isRunning = true;
    _launchCancelled = false;
    var launched = false;
    try {
      launched = await _launch(
        mode: mode,
        configuration: configuration,
        launchKind: launchKind,
        position: position,
      );
    } finally {
      if (!launched) {
        _isRunning = false;
      }
    }
  }

  /// Starts the daemon for a launch reserved by [_start]. Returns whether
  /// it started; the reservation is released otherwise.
  Future<bool> _launch({
    required _JasprLaunchMode mode,
    LumideLaunchConfiguration? configuration,
    LumideLaunchKind? launchKind,
    Map<String, int>? position,
  }) async {
    if (!await jasprService.ensureCliReady()) return false;

    String cwd;
    List<String> args = const [];
    Map<String, String> env = const {};

    if (configuration != null) {
      final arguments = configuration.arguments;
      cwd =
          arguments['cwd']?.toString() ?? await projectService.getProjectRoot();
      if (arguments['args'] case final List rawArgs) {
        args = rawArgs.map((e) => e.toString()).toList();
      }
      if (arguments['env'] case final Map rawEnv) {
        env = rawEnv.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
      _activeLaunchConfigurationId = configuration.id;
      _runName = configuration.label;
    } else {
      final projects = await projectService.findAllJasprProjects();
      if (projects.isEmpty) {
        try {
          cwd = await projectService.getProjectRoot();
        } catch (e) {
          await context.window.showMessage(
            'No Jaspr project found in the workspace.',
            type: MessageType.error,
          );
          return false;
        }
        if (!await projectService.isJasprProject(cwd)) {
          await context.window.showMessage(
            'The current project does not appear to be a Jaspr project.',
            type: MessageType.error,
          );
          return false;
        }
      } else if (projects.length == 1) {
        cwd = projects.first;
      } else {
        final picked = await context.window.showQuickPick(
          [
            for (final p in projects)
              QuickPickItem(label: path.basename(p), payload: p, detail: p),
          ],
          placeholder: 'Select Jaspr project to serve',
          position: position,
        );
        if (picked?.payload == null) return false;
        cwd = picked!.payload.toString();
      }
      _runName = 'Jaspr';
    }

    if (!path.isAbsolute(cwd)) {
      final root = await projectService.getWorkspaceRoot();
      cwd = path.normalize(path.join(root, cwd));
    }

    _launchMode = mode;
    _activeLaunchKind =
        launchKind ??
        (mode == _JasprLaunchMode.debug
            ? LumideLaunchKind.debug
            : LumideLaunchKind.run);
    _runId = DateTime.now().millisecondsSinceEpoch;
    _serverReported = false;
    _appIds.clear();
    _attachReported = false;
    _servedUrl = null;
    _debugTarget = await _readDebugTarget(cwd);

    await _output?.close();
    await _channel?.clear();
    await _channel?.show();
    _writeLine(
      'Starting Jaspr ${_launchMode == _JasprLaunchMode.debug ? 'debug' : 'serve'} in $cwd',
    );

    await statusBarService.setStarting();

    final event = LumideLaunchEvent(
      providerId: launchProviderJaspr,
      kind: _activeLaunchKind!,
      configurationId: _activeLaunchConfigurationId ?? launchConfigCurrent,
    );
    await context.launch.didStart(event);

    if (_launchCancelled) {
      _writeLine('Stopped before Jaspr started.');
      await statusBarService.setStopped();
      await context.launch.didEnd(event);
      _activeLaunchKind = null;
      _activeLaunchConfigurationId = null;
      return false;
    }

    try {
      await daemonService.start(
        workingDirectory: cwd,
        args: args,
        environment: env.isEmpty ? null : env,
      );
      if (_launchCancelled) {
        await daemonService.shutdown();
      }
      return true;
    } catch (e, st) {
      logService.error('Failed to start jaspr daemon', e, st);
      _writeLine('Failed to start: $e');
      await statusBarService.setFailed();
      await context.launch.didEnd(event);
      _activeLaunchKind = null;
      _activeLaunchConfigurationId = null;
      await context.window.showMessage(
        'Failed to start Jaspr: $e',
        type: MessageType.error,
      );
      return false;
    }
  }

  Future<void> _handleDaemonEvent(JasprDaemonEvent event) async {
    switch (event.name) {
      case 'daemon.log':
        final message = event.params['message']?.toString() ?? '';
        final cleaned = message.replaceAll(r'\033', '\x1b');
        _writeLine(cleaned);
        _servedUrl ??= servedUrlOf(cleaned);
        if (announcesServing(message)) {
          await _markRunning();
        }
      case 'server.log':
        // Server errors also arrive as a formatted daemon.log.
        final level = event.params['level']?.toString();
        if (level != 'error' && level != 'critical') {
          _writeLine(event.params['message']?.toString() ?? '');
        }
      case 'client.log' || 'app.log':
        _writeLine(event.params['log']?.toString() ?? '');
      case 'server.started':
        await _markRunning();
        _serverReported = true;
        await _reportAttach(event.params['vmServiceUri']?.toString());
        if (_launchMode == _JasprLaunchMode.debug &&
            _debugTarget != debugTargetClient) {
          final uri = event.params['vmServiceUri']?.toString();
          if (uri != null && uri.isNotEmpty) {
            await debugSessionService.attachSession(
              sessionId: 'jaspr.server.$_runId',
              name: 'Server | ${_runName ?? 'Jaspr'}',
              wsUri: uri,
            );
          }
        }
      case 'client.debugPort':
        _rememberApp(event);
        await statusBarService.setRunning();
        if (!_serverReported) {
          await _reportAttach(event.params['wsUri']?.toString());
        }
        if (_launchMode == _JasprLaunchMode.debug && _debugsClient) {
          final uri = event.params['wsUri']?.toString();
          final appId = event.params['appId']?.toString();
          if (uri != null && uri.isNotEmpty) {
            await debugSessionService.attachSession(
              sessionId: 'jaspr.client.$_runId.${appId ?? '0'}',
              name: 'Client | ${_runName ?? 'Jaspr'}',
              wsUri: uri,
              appId: appId,
            );
          }
        }
      case 'client.stop':
        final appId = event.params['appId']?.toString();
        if (appId != null) {
          _appIds.remove(appId);
          await debugSessionService.endSessionByAppId(appId);
        }
      // Release runs have no VM service, and client-only projects no server,
      // so server.started may never come.
      case 'client.start' || 'app.started':
        _rememberApp(event);
        await _markRunning();
      case 'client.progress' || 'app.progress':
        await _showProgress(event);
      case 'daemon.connected' || JasprDaemonEvent.response:
        break;
      default:
        logService.info('Unhandled daemon event: ${event.name}');
    }
  }

  void _rememberApp(JasprDaemonEvent event) {
    if (event.params['appId']?.toString() case final appId?) {
      _appIds.add(appId);
    }
  }

  /// Shows a build or restart in the status bar while it runs.
  Future<void> _showProgress(JasprDaemonEvent event) async {
    if (!_isRunning) {
      return;
    }

    final message = event.params['message']?.toString().trim() ?? '';
    final finished = event.params['finished'] == true;
    if (finished || message.isEmpty) {
      await statusBarService.setRunning();
      return;
    }

    await statusBarService.setBusy(message);
  }

  /// Tells Lumide the VM service at [uri], once a run: the server's or,
  /// with a client-only project, the first browser app's.
  Future<void> _reportAttach(String? uri) async {
    final kind = _activeLaunchKind;
    if (_attachReported || kind == null || uri == null || uri.isEmpty) {
      return;
    }

    _attachReported = true;
    try {
      await context.launch.didAttach(
        LumideLaunchEvent(
          providerId: launchProviderJaspr,
          kind: kind,
          configurationId: _activeLaunchConfigurationId ?? launchConfigCurrent,
          vmServiceUri: uri,
        ),
      );
    } catch (_) {
      // Lumide before 0.25 has no didAttach; nothing depends on it.
    }
  }

  /// Restarts the browser apps of the run Lumide names, such as after an
  /// agent changed the code. The daemon can only restart them fully, so a
  /// hot reload request restarts them too.
  Future<LumideLaunchReloadResult> _handleReloadRequest(
    LumideLaunchReloadRequest request,
  ) async {
    final configurationId = _activeLaunchConfigurationId ?? launchConfigCurrent;
    final runsIt =
        request.providerId == launchProviderJaspr &&
        _activeLaunchKind != null &&
        daemonService.isRunning &&
        request.configurationId == configurationId;
    if (!runsIt) {
      return const LumideLaunchReloadResult(
        ok: false,
        message: 'This Jaspr run is not running.',
      );
    }

    final appIds = _appIds.toList();
    if (appIds.isEmpty) {
      return const LumideLaunchReloadResult(
        ok: false,
        message: 'No browser has the Jaspr app open yet.',
      );
    }

    final errors = [
      for (final appId in appIds) ?await _restartApp(appId),
    ];
    final restarted = switch (errors.length) {
      0 => 'Restarted the Jaspr app.',
      final failed when failed == appIds.length => 'The restart failed.',
      final failed =>
        'Restarted the Jaspr app in ${appIds.length - failed} of '
            '${appIds.length} browsers.',
    };
    final message = switch (request.fullRestart) {
      true => restarted,
      false => '$restarted Jaspr has no hot reload, so the app restarted.',
    };
    return LumideLaunchReloadResult(
      ok: errors.isEmpty,
      message: message,
      errors: errors,
    );
  }

  /// Restarts the browser app [appId]; returns why it failed, or null.
  Future<String?> _restartApp(String appId) async {
    try {
      final reply = await daemonService.request(
        'client.restart',
        params: {'appId': appId, 'fullRestart': true},
      );
      if (reply['error'] case final error?) {
        return '$error';
      }

      final result = reply['result'];
      if (result is Map && result['code'] != 0) {
        return result['message']?.toString() ?? 'The restart failed.';
      }
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// Whether a client that just connected gets the debug session: with the
  /// client chosen, or by default when the run has no server, and only
  /// while no other client holds it.
  bool get _debugsClient {
    final targetsClient = switch (_debugTarget) {
      debugTargetClient => true,
      debugTargetServer => false,
      _ => !_serverReported,
    };
    return targetsClient && !debugSessionService.hasSessions;
  }

  Future<String> _readDebugTarget(String projectRoot) async {
    try {
      final value = await context.workspace.getConfiguration(
        confDebugTarget,
        scope: Uri.directory(projectRoot).toString(),
      );
      return switch (value) {
        debugTargetServer => debugTargetServer,
        debugTargetClient => debugTargetClient,
        _ => defaultDebugTarget,
      };
    } catch (_) {
      return defaultDebugTarget;
    }
  }

  Future<void> _markRunning() async {
    if (!_isRunning) {
      return;
    }

    await statusBarService.setRunning();
    await _maybeRegisterToolbar();
  }

  void _writeLine(String line) {
    _output?.add('$line\n');
  }

  Future<void> _handleDaemonExit(int? code) async {
    await debugSessionService.endAll(statusMessage: 'Jaspr stopped');
    await _unregisterToolbar();

    if (_isRunning) {
      _writeLine(
        code == 0 || code == null
            ? 'Jaspr Serve exited successfully.'
            : 'Jaspr Serve exited with code $code.',
      );
    }

    final wasRunning = _isRunning;
    _isRunning = false;
    _launchMode = null;

    if (code != null && code != 0 && wasRunning) {
      await statusBarService.setFailed();
    } else {
      await statusBarService.setStopped();
    }

    if (_activeLaunchKind != null) {
      await context.launch.didEnd(
        LumideLaunchEvent(
          providerId: launchProviderJaspr,
          kind: _activeLaunchKind!,
          configurationId: _activeLaunchConfigurationId ?? launchConfigCurrent,
        ),
      );
    }
    _activeLaunchKind = null;
    _activeLaunchConfigurationId = null;
  }

  Future<void> stop({bool confirm = true}) async {
    if (!_isRunning && !daemonService.isRunning) {
      await context.window.showMessage(
        'No Jaspr process is running.',
        type: MessageType.warning,
      );
      return;
    }

    final isPreparing = _isRunning && !daemonService.isRunning;
    if (isPreparing) {
      _launchCancelled = true;
      return;
    }

    if (confirm) {
      final accepted = await context.window.showConfirmDialog(
        'Stop the running Jaspr server?',
        title: 'Stop Jaspr',
      );
      if (!accepted) return;
    }

    _writeLine('Stopping Jaspr...');
    await debugSessionService.endAll(statusMessage: 'Stopped');
    await daemonService.shutdown();

    // If the process ignored shutdown, force-kill so the UI can recover.
    if (daemonService.isRunning) {
      await daemonService.kill();
    }
  }

  bool _toolbarRegistered = false;

  Future<void> _maybeRegisterToolbar() async {
    if (_toolbarRegistered) return;
    _toolbarRegistered = true;
    try {
      await context.toolbar.registerItem(
        id: cmdJasprStop,
        icon: iconStop,
        tooltip: 'Stop Jaspr',
        alignment: ToolbarItemAlignment.right,
        priority: 100,
      );
    } catch (_) {}
  }

  Future<void> _unregisterToolbar() async {
    if (!_toolbarRegistered) return;
    _toolbarRegistered = false;
    try {
      await context.toolbar.unregisterItem(cmdJasprStop);
    } catch (_) {}
  }

  Future<void> dispose() async {
    await debugSessionService.dispose();
    await daemonService.dispose();
    await _output?.close();
    _output = null;
    await _channel?.dispose();
    _channel = null;
  }
}

/// Whether a `daemon.log` [message] says the site is being served, the only
/// sign of a release run of a server-mode project, which reports no VM
/// service. Jaspr 0.24 says `Server started and listening on http://…`; a bare
/// `Server started`, which the build command logs, does not count.
bool announcesServing(String message) {
  final plain = _withoutColors(message);

  return plain.contains('Serving at http') ||
      plain.contains('Server started.') ||
      plain.contains('Server started and listening on http');
}

/// The address in a `daemon.log` [message] such as `Serving at
/// http://localhost:8080` or `Server started and listening on
/// http://localhost:8080`; null when it names none.
String? servedUrlOf(String message) {
  final plain = _withoutColors(message);
  final announced =
      plain.contains('Serving at http') ||
      plain.contains('Server started and listening on http');
  if (!announced) {
    return null;
  }

  return RegExp(r'https?://[^\s\x1b\\]+').firstMatch(message)?.group(0);
}

String _withoutColors(String message) =>
    message.replaceAll(RegExp(r'(?:\x1b|\\033)\[[0-9;]*m'), '');
