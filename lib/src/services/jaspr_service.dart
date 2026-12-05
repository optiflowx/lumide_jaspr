import 'dart:convert';
import 'dart:io';

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/cli_runner.dart';
import 'package:lumide_jaspr/src/services/log_service.dart';
import 'package:lumide_jaspr/src/services/menu_position.dart';
import 'package:lumide_jaspr/src/services/process_hub.dart';
import 'package:lumide_jaspr/src/services/project_service.dart';
import 'package:lumide_jaspr/src/services/sdk_manager.dart';
import 'package:lumide_jaspr/src/services/status_bar_service.dart';
import 'package:path/path.dart' as path;

/// Options passed to `jaspr create`.
class JasprCreateOptions {
  const JasprCreateOptions({
    this.mode,
    this.routing,
    this.flutter,
    this.backend,
    this.template,
    this.pubGet = true,
  });

  final String? mode;
  final String? routing;
  final String? flutter;
  final String? backend;
  final String? template;

  /// Whether `dart pub get` runs in the new project once it is created.
  final bool pubGet;

  bool get isClientMode => mode == 'client';

  /// The file to open once the project is created, relative to it.
  String get entryFile => switch ((template, isClientMode)) {
    ('docs', _) => 'content/index.md',
    (_, true) => 'lib/main.client.dart',
    _ => 'lib/main.server.dart',
  };

  /// The arguments of `jaspr create` for a project in folder [name], run in
  /// the folder that will hold it, so the CLI makes the folder itself and
  /// leaves nothing behind when it refuses the options. Packages are got
  /// separately, so a project whose packages don't resolve is still made.
  List<String> createArgs(String name) {
    final presets = switch (template) {
      final template? => ['--template', template],
      null => [
        '--mode',
        mode ?? 'static',
        '--routing',
        routing ?? 'none',
        '--flutter',
        flutter ?? 'none',
        if (mode == 'server') ...['--backend', backend ?? 'none'],
      ],
    };
    return ['create', ...presets, '--no-pub-get', name];
  }
}

/// How creating a project went: `jaspr create`, then `dart pub get` when
/// the packages were asked for.
class JasprCreation {
  const JasprCreation({required this.create, this.packages});

  final CliRun create;

  /// The run of `dart pub get`, or null when it did not run.
  final CliRun? packages;

  bool get created => create.succeeded;

  bool get packagesFailed => packages?.succeeded == false;

  /// Says that project [name] was created but its packages were not, with
  /// the command pub suggests to fix them, if any.
  String packagesWarning(String name) {
    final warning =
        'Created $name, but getting its packages failed. See Jaspr Tools '
        'for details.';
    return switch (packages?.suggestedCommand) {
      final command? => '$warning Pub suggests: $command',
      null => warning,
    };
  }
}

/// Names `jaspr create` accepts but a Jaspr project cannot have.
const List<String> reservedProjectNames = ['jaspr', 'jaspr_text', 'this'];

class JasprService {
  final LumideContext context;
  final ProjectService projectService;
  final SdkManager sdkManager;
  final StatusBarService statusBarService;
  final LogService logService;
  final CliRunner _cli;

  /// Whether the process hub is this service's own, to dispose with it.
  final bool _ownsProcessHub;

  /// Whether `jaspr clean --kill` exists here: on macOS and Linux only.
  final bool canStopRunawayProcesses;

  LumideOutputChannel? _toolsChannel;

  /// Whether Jaspr is serving, for the tools menu.
  bool Function()? isRunning;

  JasprService(
    this.context,
    this.projectService,
    this.sdkManager,
    this.statusBarService,
    this.logService, {
    ProcessHub? processHub,
    bool? canStopRunawayProcesses,
  }) : canStopRunawayProcesses =
           canStopRunawayProcesses ?? (Platform.isMacOS || Platform.isLinux),
       _ownsProcessHub = processHub == null,
       _cli = CliRunner(
         sdkManager: sdkManager,
         processHub: processHub ?? ProcessHub(context.shell),
       );

  Future<void> dispose() async {
    await _toolsChannel?.dispose();
    _toolsChannel = null;
    if (_ownsProcessHub) {
      _cli.processHub.dispose();
    }
  }

  Future<LumideOutputChannel> _channel() async {
    return _toolsChannel ??=
        await context.window.createOutputChannel('Jaspr Tools');
  }

  Future<bool> ensureCliReady() async {
    final status = await sdkManager.checkJasprCli();
    if (status is JasprCliFailed) {
      await context.window.showMessage(status.message, type: MessageType.error);
      return false;
    }
    final version = switch (status) {
      JasprCliFound(:final version) => version,
      _ => null,
    };
    if (version == null) {
      final choice = await context.window.showQuickPick(
        [
          const QuickPickItem(label: 'Install Now', payload: 'install'),
          const QuickPickItem(label: 'Cancel', payload: 'cancel'),
        ],
        placeholder:
            'jaspr_cli is not installed. Install via dart pub global activate?',
      );
      if (choice?.payload != 'install') return false;
      return _installCli();
    }

    if (compareSemver(version, minimumJasprVersion) < 0) {
      final choice = await context.window.showQuickPick(
        [
          const QuickPickItem(label: 'Update Now', payload: 'update'),
          const QuickPickItem(label: 'Cancel', payload: 'cancel'),
        ],
        placeholder:
            'jaspr_cli $version is too old. Update to $minimumJasprVersion+?',
      );
      if (choice?.payload != 'update') return false;
      return _installCli();
    }

    _cliVersion = version;
    await statusBarService.updateVersion(version);
    return true;
  }

  Future<bool> _installCli() async {
    try {
      final dart = await sdkManager.getDartCommand();
      // Prefer modern `dart install`; fall back to pub global activate.
      var result = await context.shell.run(
        dart.first,
        [...dart.sublist(1), 'install', 'jaspr_cli'],
      );
      if (result.exitCode != 0) {
        result = await context.shell.run(
          dart.first,
          [
            ...dart.sublist(1),
            'pub',
            'global',
            'activate',
            'jaspr_cli',
          ],
        );
      }

      sdkManager.clearCache();
      final status = await sdkManager.checkJasprCli();
      if (status is JasprCliFailed) {
        await context.window.showMessage(
          status.message,
          type: MessageType.error,
        );
        return false;
      }
      final version = switch (status) {
        JasprCliFound(:final version) => version,
        _ => null,
      };
      if (version == null ||
          compareSemver(version, minimumJasprVersion) < 0) {
        await context.window.showMessage(
          'Failed to install jaspr_cli. Run `dart pub global activate jaspr_cli` manually.',
          type: MessageType.error,
        );
        return false;
      }
      await statusBarService.updateVersion(version);
      _cliVersion = version;
      await context.window.showMessage('jaspr_cli $version installed.');
      return true;
    } catch (e) {
      await context.window.showMessage(
        'Failed to install jaspr_cli: $e',
        type: MessageType.error,
      );
      return false;
    }
  }

  Future<void> checkSdk() async {
    await _showCliStatus(await sdkManager.checkJasprCli());
  }

  Future<void> _showCliStatus(JasprCliStatus status) async {
    switch (status) {
      case JasprCliFound(:final version):
        _cliVersion = version;
        await statusBarService.updateVersion(version);
      case JasprCliMissing():
        _cliVersion = null;
        await statusBarService.updateVersion('Not Found');
      case JasprCliFailed(:final message):
        _cliVersion = null;
        await statusBarService.setCliFailed(message);
    }
  }

  Future<void> doctor([String? projectRoot]) async {
    if (!await ensureCliReady()) return;
    final root = projectRoot ?? await _doctorDirectory();
    await _runAndShow(['doctor'], root);
  }

  /// Where Doctor runs: in a Jaspr project, to report on it too, or, as
  /// Doctor checks the tools without one, wherever Lumide starts it when
  /// no workspace is open.
  Future<String?> _doctorDirectory() async {
    try {
      return await projectService.getProjectRoot();
    } on JasprProjectException {
      // No project at the workspace root.
    }

    try {
      final projects = await projectService.findAllJasprProjects();
      return projects.firstOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<void> clean([String? projectRoot, Map<String, int>? position]) async {
    if (!await ensureCliReady()) return;
    final root = projectRoot ?? await projectService.getProjectRoot();
    final stopRunaways = await _askToStopRunawayProcesses(position);
    if (stopRunaways == null) {
      return;
    }

    await _runAndShow(['clean', if (stopRunaways) '--kill'], root);
  }

  /// Whether Clean also stops processes left on Jaspr's dev ports, such as
  /// a server that outlived its `jaspr serve`; null when the user cancels.
  Future<bool?> _askToStopRunawayProcesses(
    Map<String, int>? position,
  ) async {
    if (!canStopRunawayProcesses) {
      return false;
    }

    final choice = await context.window.showQuickPick(
      const [
        QuickPickItem(
          label: 'Clean',
          detail: 'Delete build/jaspr and the generated files.',
          payload: false,
        ),
        QuickPickItem(
          label: 'Clean and Stop Runaway Processes',
          detail:
              'Also stop anything still listening on Jaspr\'s dev ports, '
              'such as a server left running.',
          payload: true,
        ),
      ],
      placeholder: 'Jaspr: Clean',
      position: position,
    );
    return switch (choice?.payload) {
      final bool stop => stop,
      _ => null,
    };
  }

  /// Builds a Jaspr project for release into its `build/jaspr` folder,
  /// asking whether to compile to JavaScript or WebAssembly, and, in
  /// server mode, what to compile the server to.
  Future<void> build([Map<String, dynamic>? args]) async {
    if (!await ensureCliReady()) return;
    final position = positionOf(args);
    final root = await pickJasprProject(
      'Select the Jaspr project to build',
      position: position,
    );
    if (root == null) {
      return;
    }

    final compiler = await context.window.showQuickPick(
      const [
        QuickPickItem(
          label: 'JavaScript',
          description: 'dart2js',
          payload: 'js',
        ),
        QuickPickItem(
          label: 'WebAssembly',
          description: 'dart2wasm, experimental',
          payload: 'wasm',
        ),
      ],
      placeholder: 'Compile the browser code to',
      position: position,
    );
    if (compiler == null) {
      return;
    }

    final serverTarget = switch (await projectService.jasprMode(root)) {
      'server' => await _pickServerTarget(position),
      _ => '',
    };
    if (serverTarget == null) {
      return;
    }

    final run = await _runAndShow([
      'build',
      if (compiler.payload == 'wasm') '--experimental-wasm',
      if (serverTarget.isNotEmpty) ...['--target', serverTarget],
    ], root);
    if (run.succeeded) {
      await context.window.showMessage(
        'Built ${path.basename(root)} into build/jaspr.',
      );
    }
  }

  /// Migrates a Jaspr project's code to the latest Jaspr: previews the
  /// changes with `jaspr migrate --dry-run`, then applies them once the
  /// user agrees.
  Future<void> migrate([Map<String, dynamic>? args]) async {
    if (!await ensureCliReady()) return;
    final root = await pickJasprProject(
      'Select the Jaspr project to migrate',
      position: positionOf(args),
    );
    if (root == null) {
      return;
    }

    final preview = await _runAndShow(['migrate', '--dry-run'], root);
    if (!preview.succeeded) {
      return;
    }
    if (!migrationsFound(preview.output)) {
      await context.window.showMessage(
        'No migrations to apply to ${path.basename(root)}.',
      );
      return;
    }

    final accepted = await context.window.showConfirmDialog(
      'Apply the changes previewed in Jaspr Tools? This edits your code and '
      'updates Jaspr in pubspec.yaml.',
      title: 'Jaspr: Migrate',
    );
    if (!accepted) {
      return;
    }

    final run = await _runAndShow(['migrate', '--apply'], root);
    if (run.succeeded) {
      await context.window.showMessage(
        'Migrated ${path.basename(root)}. Run dart pub get to fetch the '
        'new Jaspr version.',
      );
    }
  }

  /// Converts the HTML selected in the editor to Jaspr components with
  /// `jaspr convert-html`. In a Dart file the components replace the
  /// selection; elsewhere, such as in an HTML file, they show in Jaspr
  /// Tools to copy.
  Future<void> convertHtml([Map<String, dynamic>? args]) async {
    final html = (await context.editor.getSelectedText())?.trim() ?? '';
    if (html.isEmpty) {
      await context.window.showMessage(
        'Select the HTML to convert first.',
        type: MessageType.warning,
      );
      return;
    }
    if (!await ensureCliReady()) return;

    final command = await sdkManager.getJasprCommand();
    final result = await context.shell.run(command.first, [
      ...command.sublist(1),
      'convert-html',
      '--html',
      jsonEncode(html),
      '--json',
    ]);
    final converted = convertedHtmlOf(result.stdout);
    if (result.exitCode != 0 || converted == null) {
      final reason = CliRun(
        exitCode: result.exitCode,
        output: '${result.stdout}\n${result.stderr}',
      ).failureOf('convert-html', lines: 1);
      await context.window.showMessage(
        'Could not convert the HTML: $reason',
        type: MessageType.error,
      );
      return;
    }

    final uri = await context.editor.getActiveDocumentUri() ?? '';
    if (path.extension(Uri.parse(uri).path) == '.dart') {
      await context.editor.replaceSelection(converted);
      return;
    }

    final channel = await _channel();
    await channel.show();
    await channel.append('$converted\n');
  }

  /// What `jaspr build` compiles the server of a server-mode project to;
  /// null when the user cancels.
  Future<String?> _pickServerTarget(Map<String, int>? position) async {
    final target = await context.window.showQuickPick(
      const [
        QuickPickItem(
          label: 'Executable',
          description: 'exe',
          detail: 'A self-contained executable for this platform.',
          payload: 'exe',
        ),
        QuickPickItem(
          label: 'AOT Snapshot',
          description: 'aot-snapshot',
          detail: 'Runs with dartaotruntime.',
          payload: 'aot-snapshot',
        ),
        QuickPickItem(
          label: 'JIT Snapshot',
          description: 'jit-snapshot',
          detail: 'Runs with dart run.',
          payload: 'jit-snapshot',
        ),
      ],
      placeholder: 'Compile the server to',
      position: position,
    );
    return target?.payload?.toString();
  }

  /// The Jaspr project to run a tool in: the only one, or the one the user
  /// picks; null when the user cancels.
  Future<String?> pickJasprProject(
    String placeholder, {
    Map<String, int>? position,
  }) async {
    final projects = await projectService.findAllJasprProjects();
    switch (projects) {
      case []:
        throw const JasprProjectException(
          'No Jaspr project found in the workspace.',
        );
      case [final only]:
        return only;
    }

    final picked = await context.window.showQuickPick(
      [
        for (final project in projects)
          QuickPickItem(
            label: path.basename(project),
            detail: project,
            payload: project,
          ),
      ],
      placeholder: placeholder,
      position: position,
    );
    return picked?.payload?.toString();
  }

  /// Updates the Jaspr CLI to its latest version with `jaspr update`, or
  /// offers to install it when it is missing.
  Future<void> updateCli([Map<String, dynamic>? args]) async {
    if (await sdkManager.checkJasprCli() is! JasprCliFound) {
      await ensureCliReady();
      return;
    }

    final run = await _runAndShow(['update'], null);
    sdkManager.clearCache();
    final status = await sdkManager.checkJasprCli();
    await _showCliStatus(status);
    if (status case JasprCliFound(:final version) when run.succeeded) {
      await context.window.showMessage('jaspr_cli $version is up to date.');
    }
  }

  Future<void> doctorForContext(Map<String, dynamic>? args) async {
    final root = await projectService.projectRootFromMenuContext(args);
    await doctor(root);
  }

  Future<void> cleanForContext(Map<String, dynamic>? args) async {
    final root = await projectService.projectRootFromMenuContext(args);
    await clean(root, positionOf(args));
  }

  Future<void> createForContext(Map<String, dynamic>? args) async {
    final folder = projectService.folderFromMenuContext(args);
    await create(defaultParent: folder);
  }

  /// The CLI version from the latest check, shown beside Update CLI.
  String? _cliVersion;

  static const _divider = QuickPickItem(label: '', isSeparator: true);

  /// The Jaspr tools as one quick pick, opened from the status bar where
  /// it was clicked. The chosen command opens its own pickers there too.
  Future<void> showToolsMenu([Map<String, dynamic>? args]) async {
    final position = positionOf(args);
    final selected = await context.window.showQuickPick(
      toolsMenuItems(
        isRunning: isRunning?.call() ?? false,
        cliVersion: _cliVersion,
      ),
      placeholder: 'Jaspr Tools',
      position: position,
    );
    final command = selected?.payload;
    if (command is! String) {
      return;
    }

    await context.commands.executeCommand(
      command,
      switch (position) {
        final position? => {'position': position},
        null => null,
      },
    );
  }

  /// The items of [showToolsMenu], in groups between dividers.
  static List<QuickPickItem> toolsMenuItems({
    required bool isRunning,
    String? cliVersion,
  }) {
    final groups = [
      if (isRunning)
        [
          _menuItem(cmdJasprStop, iconStop),
          _menuItem(cmdJasprOpenInBrowser, iconExternalLink),
        ]
      else
        [_menuItem(cmdJasprServe, iconPlay), _menuItem(cmdJasprDebug, iconBug)],
      [
        _menuItem(cmdJasprBuild, iconHammer),
        _menuItem(cmdJasprClean, iconTrash),
        _menuItem(cmdJasprMigrate, iconWand),
      ],
      [
        _menuItem(cmdJasprDoctor, iconStethoscope),
        _menuItem(cmdJasprUpdate, iconUpgrade, detail: cliVersion),
      ],
    ];

    return [
      for (final (index, group) in groups.indexed) ...[
        if (index > 0) _divider,
        ...group,
      ],
    ];
  }

  static QuickPickItem _menuItem(
    String command,
    String icon, {
    String? detail,
  }) => QuickPickItem(
    label: shortCommandTitle(command),
    payload: command,
    icon: icon,
    detail: detail,
  );

  Future<void> create({String? defaultParent}) async {
    if (!await ensureCliReady()) return;

    final version = await sdkManager.getJasprVersion() ?? minimumJasprVersion;
    final options = await _pickCreateOptions(version);
    if (options == null) return;

    final parent = defaultParent ??
        await context.window.showOpenFolderDialog(
          title: 'Select a folder to create the project in',
        );
    if (parent == null || parent.isEmpty) return;

    final name = await _promptProjectName(parent);
    if (name == null) return;

    final projectDir = path.join(parent, name);
    if (await context.fs.exists(projectDir)) {
      await context.window.showMessage(
        'A folder named "$name" already exists in $parent',
        type: MessageType.error,
      );
      return;
    }

    final creation = await runCreate(options, parent: parent, name: name);
    if (!creation.created) {
      await context.window.showMessage(
        'jaspr create failed: ${creation.create.failureOf('create')}',
        type: MessageType.error,
      );
      return;
    }

    final entry = path.join(projectDir, options.entryFile);
    if (await context.fs.exists(entry)) {
      await context.editor.openDocument(Uri.file(entry).toString());
    }

    if (creation.packagesFailed) {
      await context.window.showMessage(
        creation.packagesWarning(name),
        type: MessageType.warning,
      );
      return;
    }

    await context.window.showMessage(
      'Your Jaspr project is ready! Use Jaspr: Serve or Debug to start.',
    );
  }

  /// Runs `jaspr create` for project [name] in folder [parent], then `dart
  /// pub get` in it when [JasprCreateOptions.pubGet], showing their output
  /// in the Jaspr Tools output when [showOutput].
  Future<JasprCreation> runCreate(
    JasprCreateOptions options, {
    required String parent,
    required String name,
    bool showOutput = true,
  }) async {
    final channel = await _channel();
    if (showOutput) {
      await channel.show();
    }
    await channel.append(
      'Creating Jaspr project in ${path.join(parent, name)}...\n',
    );

    final create = await _cli.run(
      options.createArgs(name),
      workingDirectory: parent,
      output: channel,
    );
    if (!create.succeeded || !options.pubGet) {
      return JasprCreation(create: create);
    }

    final packages = await _getPackages(path.join(parent, name), channel);
    return JasprCreation(create: create, packages: packages);
  }

  Future<CliRun> _getPackages(
    String projectDir,
    LumideOutputChannel channel,
  ) async {
    await channel.append('> dart pub get\n');
    try {
      final run = await _cli.run(
        ['pub', 'get'],
        workingDirectory: projectDir,
        output: channel,
        command: await sdkManager.getDartCommand(),
      );
      if (!run.succeeded) {
        await channel.append(
          'dart pub get exited with code ${run.exitCode}.\n',
        );
      }
      return run;
    } catch (error) {
      await channel.append('dart pub get failed: $error\n');
      return CliRun(exitCode: -1, errors: '$error');
    }
  }

  Future<JasprCreateOptions?> _pickCreateOptions(String version) async {
    final curated = <QuickPickItem>[
      if (compareSemver(version, '0.19.0') >= 0)
        const QuickPickItem(
          label: 'Documentation Site',
          description: 'using jaspr_content',
          detail:
              'A documentation site rendered from Markdown with prebuilt layout.',
          payload: 'docs',
        ),
      const QuickPickItem(
        label: 'Static Site',
        description: 'General Purpose (Recommended)',
        detail: 'Pre-rendered static site with routing and interactivity.',
        payload: 'static',
      ),
      const QuickPickItem(
        label: 'Server Rendered Site',
        description: 'General Purpose',
        detail: 'SSR site with routing and client-side interactivity.',
        payload: 'server',
      ),
      const QuickPickItem(
        label: 'Single Page Application',
        description: 'Dashboards, Admin Panels & More',
        detail: 'Client-mode SPA with client-side routing.',
        payload: 'client',
      ),
      const QuickPickItem(
        label: 'Embedded Flutter Site',
        description: 'Flutter App Showcase, Widget Demos & More',
        detail: 'Static site with an embedded Flutter app.',
        payload: 'embedded',
      ),
      const QuickPickItem(
        label: 'Custom Backend Site',
        description: 'Shelf Backend, API & More',
        detail: 'Server-rendered site with a shelf backend.',
        payload: 'backend',
      ),
      const QuickPickItem(
        label: 'More ...',
        payload: 'more',
      ),
    ];

    final selected = await context.window.showQuickPick(
      curated,
      placeholder: 'Select a starter template',
    );
    if (selected == null) return null;

    return switch (selected.payload?.toString()) {
      'docs' => const JasprCreateOptions(template: 'docs'),
      'static' => const JasprCreateOptions(
          mode: 'static',
          routing: 'multi-page',
          flutter: 'plugins-only',
        ),
      'server' => const JasprCreateOptions(
          mode: 'server',
          routing: 'multi-page',
          flutter: 'plugins-only',
        ),
      'client' => const JasprCreateOptions(
          mode: 'client',
          routing: 'single-page',
          flutter: 'plugins-only',
        ),
      'embedded' => const JasprCreateOptions(
          mode: 'static',
          routing: 'multi-page',
          flutter: 'embedded',
        ),
      'backend' => const JasprCreateOptions(
          mode: 'server',
          routing: 'multi-page',
          backend: 'shelf',
        ),
      'more' => await _pickMoreOptions(),
      _ => null,
    };
  }

  Future<JasprCreateOptions?> _pickMoreOptions() async {
    const items = [
      QuickPickItem(
        label: 'Static Mode, Multi Page',
        payload: 'static|multi-page|plugins-only|',
      ),
      QuickPickItem(
        label: 'Static Mode, Single Page',
        payload: 'static|single-page|plugins-only|',
      ),
      QuickPickItem(
        label: 'Static Mode, Embedded Flutter',
        payload: 'static|multi-page|embedded|',
      ),
      QuickPickItem(
        label: 'Static Mode, No Routing',
        payload: 'static|none|plugins-only|',
      ),
      QuickPickItem(
        label: 'Server Mode, Multi Page',
        payload: 'server|multi-page|plugins-only|',
      ),
      QuickPickItem(
        label: 'Server Mode, Single Page',
        payload: 'server|single-page|plugins-only|',
      ),
      QuickPickItem(
        label: 'Server Mode, Embedded Flutter',
        payload: 'server|multi-page|embedded|',
      ),
      QuickPickItem(
        label: 'Server Mode, No Routing',
        payload: 'server|none|plugins-only|',
      ),
      QuickPickItem(
        label: 'Client Mode, Single Page',
        payload: 'client|single-page|plugins-only|',
      ),
      QuickPickItem(
        label: 'Client Mode, Embedded Flutter',
        payload: 'client|single-page|embedded|',
      ),
      QuickPickItem(
        label: 'Client Mode, No Routing',
        payload: 'client|none||',
      ),
    ];

    final selected = await context.window.showQuickPick(
      items,
      placeholder: 'Select a configuration',
    );
    if (selected?.payload == null) return null;

    final parts = selected!.payload.toString().split('|');
    return JasprCreateOptions(
      mode: parts.isNotEmpty && parts[0].isNotEmpty ? parts[0] : null,
      routing: parts.length > 1 && parts[1].isNotEmpty ? parts[1] : null,
      flutter: parts.length > 2 && parts[2].isNotEmpty ? parts[2] : null,
      backend: parts.length > 3 && parts[3].isNotEmpty ? parts[3] : null,
    );
  }

  Future<String?> _promptProjectName(String parent) async {
    while (true) {
      final name = await context.window.showInputBox(
        prompt: 'Enter a name for your new project',
        value: 'my_jaspr_site',
      );
      if (name == null) return null;
      final trimmed = name.trim();
      final error = _validateProjectName(trimmed, parent);
      if (error == null) return trimmed;
      await context.window.showMessage(error, type: MessageType.warning);
    }
  }

  String? _validateProjectName(String input, String folderDir) {
    if (!RegExp(packageNameRegexSource).hasMatch(input)) {
      return 'Jaspr project names should be all lowercase, with underscores to separate words';
    }
    if (reservedProjectNames.contains(input)) {
      return 'You may not use "$input" as the name for a Jaspr project';
    }
    if (Directory(path.join(folderDir, input)).existsSync()) {
      return 'A project with this name already exists within the selected directory';
    }
    return null;
  }

  Future<CliRun> _runAndShow(
    List<String> args,
    String? workingDirectory,
  ) async {
    final channel = await _channel();
    await channel.show();
    await channel.append('> jaspr ${args.join(' ')}\n');

    final run = await _cli.run(
      args,
      workingDirectory: workingDirectory,
      output: channel,
    );
    if (!run.succeeded) {
      await context.window.showMessage(
        'jaspr ${args.first} exited with code ${run.exitCode}',
        type: MessageType.warning,
      );
    }
    return run;
  }
}

/// Whether the output of `jaspr migrate --dry-run` lists changes to make.
bool migrationsFound(String output) =>
    !output.contains('No migrations available') &&
    !output.contains('No migration changes found');

/// The components in the output of `jaspr convert-html --json`, which may
/// follow other lines, such as an update notice; null when it has none.
String? convertedHtmlOf(String output) {
  for (final line in output.trim().split('\n').reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) {
      continue;
    }

    try {
      if (jsonDecode(trimmed) case {'result': final String result}) {
        return result;
      }
    } on FormatException {
      // Not the result.
    }
  }

  return null;
}
