import 'dart:async';

import 'package:lumide_api/lumide_api.dart';

/// The pubspec of a Jaspr site, as `jaspr create` writes it.
const jasprPubspec = '''
name: my_site
environment:
  sdk: ^3.10.0
dependencies:
  jaspr: ^0.23.0
jaspr:
  mode: static
''';

/// A Lumide host with the files in [files], answering the calls the
/// plugin's services make.
class FakeHost implements LumideContext {
  FakeHost({Map<String, String>? files})
    : files = files ?? {'/work/pubspec.yaml': jasprPubspec};

  final Map<String, String> files;

  @override
  late final FakeShell shell = FakeShell();
  @override
  late final FakeWindow window = FakeWindow();
  @override
  late final FakeLaunch launch = FakeLaunch();
  @override
  late final FakeWorkspace workspace = FakeWorkspace(this);
  @override
  late final FakeFileSystem fs = FakeFileSystem(this);
  @override
  late final FakeDebug debug = FakeDebug();
  @override
  late final FakeEditor editor = FakeEditor(this);
  @override
  late final FakeStatusBar statusBar = FakeStatusBar();
  @override
  late final FakeCommands commands = FakeCommands();
  @override
  late final FakeToolbar toolbar = FakeToolbar();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeShell implements LumideShell {
  int _nextPid = 100;
  final spawned = <List<String>>[];
  final spawnedIn = <String?>[];

  /// Runs once a process is spawned, with its pid and command, such as to
  /// print its output and exit.
  void Function(int pid, List<String> command)? onSpawn;
  final signals = <(int, LumideProcessSignal?)>[];
  final ran = <List<String>>[];
  final written = <(int, String)>[];

  /// Answers to [run] by the command and its arguments, joined by spaces,
  /// such as `which jaspr`.
  final answers = <String, ProcessResult>{
    'which jaspr': const ProcessResult(
      exitCode: 0,
      stdout: '/fake/bin/jaspr\n',
      stderr: '',
    ),
    '/fake/bin/jaspr --version': const ProcessResult(
      exitCode: 0,
      stdout: '0.23.5\n',
      stderr: '',
    ),
    // Lumide resolves a bare command itself, and answers so when it can't.
    'jaspr --version': const ProcessResult(
      exitCode: 255,
      stdout: '',
      stderr: 'Executable not found or not executable',
    ),
  };

  /// Errors [run] throws by the command and its arguments, as Lumide does
  /// in Restricted Mode.
  final errors = <String, Object>{};
  final _stdout = <void Function(int, String)>[];
  final _stderr = <void Function(int, String)>[];
  final _exit = <void Function(int, int)>[];

  void emitStdout(int pid, String data) {
    for (final listener in List.of(_stdout)) {
      listener(pid, data);
    }
  }

  void emitStderr(int pid, String data) {
    for (final listener in List.of(_stderr)) {
      listener(pid, data);
    }
  }

  void emitExit(int pid, int code) {
    for (final listener in List.of(_exit)) {
      listener(pid, code);
    }
  }

  @override
  Future<ProcessResult> run(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdin,
  }) async {
    ran.add([command, ...arguments]);
    if (errors[[command, ...arguments].join(' ')] case final error?) {
      throw error;
    }
    return answers[[command, ...arguments].join(' ')] ??
        const ProcessResult(exitCode: 1, stdout: '', stderr: '');
  }

  @override
  Future<int> spawn(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    spawned.add([command, ...arguments]);
    spawnedIn.add(workingDirectory);
    final pid = _nextPid++;
    onSpawn?.call(pid, [command, ...arguments]);
    return pid;
  }

  @override
  Future<bool> writeStdin(int pid, String data) async {
    written.add((pid, data));
    return true;
  }

  @override
  Future<bool> kill(int pid, {LumideProcessSignal? signal}) async {
    signals.add((pid, signal));
    return true;
  }

  @override
  LumideDisposable onStdout(void Function(int pid, String data) callback) =>
      _listen(_stdout, callback);

  @override
  LumideDisposable onStderr(void Function(int pid, String data) callback) =>
      _listen(_stderr, callback);

  @override
  LumideDisposable onExit(void Function(int pid, int exitCode) callback) =>
      _listen(_exit, callback);

  LumideDisposable _listen<T>(List<T> listeners, T callback) {
    listeners.add(callback);
    return LumideDisposable(() => listeners.remove(callback));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeWindow implements LumideWindow {
  final messages = <String>[];
  final messageTypes = <MessageType>[];

  /// Whether [showMessage] throws, as when Lumide is gone.
  bool failMessages = false;
  final confirmations = <String>[];
  final channels = <FakeOutput>[];
  bool confirm = true;

  /// How long each write to an output channel takes, as for a busy host.
  Duration appendDelay = Duration.zero;

  /// Picks the item with this payload in the next quick picks.
  Object? pick;
  final pickedFrom = <List<QuickPickItem>>[];

  /// Payloads to pick in the next quick picks, in order, before [pick].
  final picks = <Object?>[];
  final pickedAt = <Map<String, int>?>[];

  /// What the next input boxes answer, in order; null once empty.
  final inputs = <String?>[];

  /// The folder the open folder dialog answers.
  String? folder;

  final openedUrls = <String>[];

  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return true;
  }

  @override
  Future<String?> showInputBox({
    String? prompt,
    String? value,
    String? placeHolder,
    bool password = false,
    String? title,
  }) async => switch (inputs.isEmpty) {
    true => null,
    false => inputs.removeAt(0),
  };

  @override
  Future<String?> showOpenFolderDialog({
    String? title,
    String? defaultPath,
  }) async => folder;

  @override
  Future<bool> showConfirmDialog(String message, {String? title}) async {
    confirmations.add(message);
    return confirm;
  }

  @override
  Future<void> showMessage(
    String message, {
    MessageType type = MessageType.info,
    String? title,
  }) async {
    if (failMessages) {
      throw StateError('Lumide is gone');
    }
    messages.add(message);
    messageTypes.add(type);
  }

  @override
  Future<LumideOutputChannel> createOutputChannel(
    String name, {
    int? maxEntries,
  }) async {
    final channel = FakeOutput(name, appendDelay: appendDelay);
    channels.add(channel);
    return channel;
  }

  @override
  Future<QuickPickItem?> showQuickPick(
    List<QuickPickItem> items, {
    String? placeholder,
    bool matchOnDescription = true,
    bool matchOnDetail = true,
    Map<String, int>? position,
  }) async {
    pickedFrom.add(items);
    pickedAt.add(position);
    final payload = switch (picks.isEmpty) {
      true => pick,
      false => picks.removeAt(0),
    };
    return items.where((item) => item.payload == payload).firstOrNull;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeOutput implements LumideOutputChannel {
  FakeOutput(this.name, {this.appendDelay = Duration.zero});

  final String name;
  final Duration appendDelay;
  final text = StringBuffer();

  /// Writes that started and have not finished yet.
  int writing = 0;
  int mostWritingAtOnce = 0;
  int appends = 0;

  @override
  String get id => name;

  @override
  Future<void> append(String value) async {
    appends++;
    writing++;
    if (writing > mostWritingAtOnce) {
      mostWritingAtOnce = writing;
    }
    await Future<void>.delayed(appendDelay);
    text.write(value);
    writing--;
  }

  @override
  Future<void> appendLine(String value) => append('$value\n');

  @override
  Future<void> clear() async => text.clear();

  @override
  Future<void> show({bool preserveFocus = false}) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLaunch implements LumideLaunch {
  final started = <LumideLaunchEvent>[];
  final ended = <LumideLaunchEvent>[];
  final configurations = <List<LumideLaunchConfiguration>>[];
  final providers = <String>[];
  final providerIconPaths = <String, String?>{};

  /// When set, reporting the end of a launch fails with it.
  Object? didEndError;
  Future<void> Function(LumideLaunchRequest request)? launchHandler;
  Future<LumideLaunchConfiguration?> Function(
    LumideLaunchConfigureRequest request,
  )?
  configureHandler;

  @override
  void onLaunch(Future<void> Function(LumideLaunchRequest request) callback) =>
      launchHandler = callback;

  Future<LumideLaunchReloadResult> Function(LumideLaunchReloadRequest request)?
  reloadHandler;
  final attached = <LumideLaunchEvent>[];

  @override
  void onReload(
    Future<LumideLaunchReloadResult> Function(LumideLaunchReloadRequest request)
    callback,
  ) => reloadHandler = callback;

  @override
  Future<void> didAttach(LumideLaunchEvent event) async => attached.add(event);

  @override
  void onConfigure(
    Future<LumideLaunchConfiguration?> Function(
      LumideLaunchConfigureRequest request,
    )
    callback,
  ) => configureHandler = callback;

  @override
  Future<void> didStart(LumideLaunchEvent event) async => started.add(event);

  @override
  Future<void> didEnd(LumideLaunchEvent event) async {
    if (didEndError case final error?) {
      throw error;
    }
    ended.add(event);
  }

  @override
  Future<void> updateConfigurations(
    String providerId,
    List<LumideLaunchConfiguration> configurations,
  ) async => this.configurations.add(configurations);

  @override
  Future<void> registerProvider({
    required String id,
    required String title,
    List<String> workspacePatterns = const [],
    List<LumideLaunchKind> kinds = const [LumideLaunchKind.run],
    List<LumideLaunchKind> defaultKinds = const [],
    String? icon,
    String? iconPath,
    bool noTint = false,
    String? configurationSchema,
    List<Map<String, Object?>> configurationSnippets = const [],
    List<LumideLaunchImportDescriptor> configurationImports = const [],
    int priority = 0,
  }) async {
    providers.add(id);
    providerIconPaths[id] = iconPath;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FakeWorkspace implements LumideWorkspace {
  FakeWorkspace(this._host);

  final FakeHost _host;
  final settings = <String, Object?>{};
  final _saveListeners = <void Function(String)>[];
  final _fileListeners = <void Function(LumideFileChangeEvent)>[];

  void emitSave(String uri) {
    for (final listener in List.of(_saveListeners)) {
      listener(uri);
    }
  }

  void emitFileChange(LumideFileChangeEvent event) {
    for (final listener in List.of(_fileListeners)) {
      listener(event);
    }
  }

  @override
  Future<List<String>> findFiles(
    String glob, {
    int? maxResults,
    String? folder,
  }) async => [
    for (final file in _host.files.keys)
      if (file.endsWith('/pubspec.yaml')) Uri.file(file).toString(),
  ];

  @override
  Future<Object?> getConfiguration(String section, {String? scope}) async =>
      settings[section];

  @override
  Future<String?> getRootUri() async => '/work';

  @override
  LumideDisposable onDidSaveTextDocument(void Function(String uri) callback) {
    _saveListeners.add(callback);
    return LumideDisposable(() => _saveListeners.remove(callback));
  }

  @override
  LumideDisposable onDidChangeFiles(
    void Function(LumideFileChangeEvent event) callback,
  ) {
    _fileListeners.add(callback);
    return LumideDisposable(() => _fileListeners.remove(callback));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeFileSystem implements LumideFileSystem {
  FakeFileSystem(this._host);

  final FakeHost _host;
  final writes = <String>[];

  @override
  Future<bool> exists(String path) async =>
      _host.files.containsKey(path) ||
      _host.files.keys.any((file) => file.startsWith('$path/'));

  @override
  Future<bool> isDirectory(String path) async =>
      _host.files.keys.any((file) => file.startsWith('$path/'));

  @override
  Future<String> readString(String path) async =>
      _host.files[path] ?? (throw StateError('No file $path'));

  @override
  Future<void> writeString(String path, String content) async {
    writes.add(path);
    _host.files[path] = content;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeDebug implements LumideDebug {
  final sessions = <LumideDebugSession>[];
  final endedSessions = <String>[];

  @override
  Future<void> startSession(LumideDebugSession session) async =>
      sessions.add(session);

  @override
  Future<void> endSession(String sessionId) async =>
      endedSessions.add(sessionId);

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// An editor holding [buffers], the unsaved text of open documents by path.
class FakeEditor implements LumideEditor {
  FakeEditor(this._host);

  final FakeHost _host;
  final buffers = <String, String>{};
  final dirty = <String>{};
  String? activeDocumentUri;

  /// The text selected in the active editor.
  String? selectedText;
  final replacedSelections = <String>[];
  final opened = <String>[];

  @override
  Future<void> openDocument(String uri) async => opened.add(uri);

  @override
  Future<String?> getSelectedText() async => selectedText;

  @override
  Future<void> replaceSelection(String text) async =>
      replacedSelections.add(text);

  @override
  Future<String?> getActiveDocumentUri() async => activeDocumentUri;

  @override
  Future<String?> getDocumentText(String uri) async =>
      buffers[Uri.parse(uri).toFilePath()];

  @override
  Future<void> replaceText({
    required int startLine,
    required int startColumn,
    required int endLine,
    required int endColumn,
    required String newText,
  }) async {
    final uri = activeDocumentUri;
    if (uri == null) {
      throw StateError('No active editor');
    }

    final path = Uri.parse(uri).toFilePath();
    buffers[path] = newText;
    dirty.add(path);
  }

  /// Saves the active document, as Lumide's Save command does.
  void saveActive() {
    final uri = activeDocumentUri;
    if (uri == null) {
      return;
    }

    final path = Uri.parse(uri).toFilePath();
    if (buffers[path] case final text?) {
      _host.files[path] = text;
    }
    dirty.remove(path);
    _host.workspace.emitSave(uri);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeCommands implements LumideCommands {
  final executed = <String>[];
  final executedArgs = <Map<String, dynamic>?>[];

  /// Runs when a command is executed, such as saving the active editor.
  void Function(String id)? onExecute;

  @override
  Future<bool> executeCommand(String id, [Map<String, dynamic>? args]) async {
    executed.add(id);
    executedArgs.add(args);
    onExecute?.call(id);
    return true;
  }

  final registered = <String>[];

  @override
  Future<void> registerCommand({
    required String id,
    required String title,
    String? category,
    required Future<void> Function([Map<String, dynamic>? args]) callback,
  }) async => registered.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeStatusBar implements LumideStatusBar {
  final items = <String, String?>{};
  final tooltips = <String, String?>{};
  final iconPaths = <String, String?>{};
  final hidden = <String>{};
  final alignments = <String, String>{};
  final priorities = <String, int>{};

  @override
  Future<void> createItem({
    required String id,
    required String text,
    String? tooltip,
    String? command,
    String? color,
    String? iconName,
    String? iconPath,
    String alignment = 'right',
    int priority = 0,
  }) async {
    items[id] = text;
    tooltips[id] = tooltip;
    iconPaths[id] = iconPath;
    alignments[id] = alignment;
    priorities[id] = priority;
    hidden.remove(id);
  }

  @override
  Future<void> updateItem(
    String id, {
    String? text,
    String? tooltip,
    String? command,
    String? color,
    String? iconName,
    String? iconPath,
  }) async {
    if (!items.containsKey(id)) {
      throw StateError('No status bar item $id');
    }
    items[id] = text;
    tooltips[id] = tooltip;
  }

  @override
  Future<void> show(String id) async => hidden.remove(id);

  @override
  Future<void> hide(String id) async => hidden.add(id);

  @override
  Future<void> disposeItem(String id) async => items.remove(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FakeToolbar implements LumideToolbar {
  final items = <String>{};

  @override
  Future<void> registerItem({
    required String id,
    required String icon,
    String? iconPath,
    String? label,
    String? tooltip,
    ToolbarItemAlignment alignment = ToolbarItemAlignment.right,
    int priority = 0,
  }) async => items.add(id);

  @override
  Future<void> unregisterItem(String id) async => items.remove(id);

  @override
  LumideDisposable onTap(
    void Function(String id, Map<String, int> position) callback,
  ) => LumideDisposable(() {});

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
