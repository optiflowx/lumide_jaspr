import 'package:lumide_jaspr/lumide_jaspr.dart';

import 'fake_daemon.dart';
import 'fake_host.dart';

/// A [RunService] on a [FakeHost], with the daemon's events fed by hand.
class RunHarness {
  RunHarness([FakeHost? host]) : host = host ?? FakeHost();

  final FakeHost host;
  final logs = <String>[];
  late final LogService logService = LogService(logs.add);
  late final ProjectService projectService = ProjectService(host);
  late final SdkManager sdkManager = SdkManager(host);
  late final StatusBarService statusBarService = StatusBarService(host);
  late final FakeDaemonService daemonService = FakeDaemonService(
    sdkManager: sdkManager,
    logService: logService,
    processHub: ProcessHub(host.shell),
  );
  late final RunService runService = RunService(
    context: host,
    projectService: projectService,
    jasprService: JasprService(
      host,
      projectService,
      sdkManager,
      statusBarService,
      logService,
    ),
    daemonService: daemonService,
    debugSessionService: DebugSessionService(host, logService),
    statusBarService: statusBarService,
    logService: logService,
  );

  FakeOutput get output =>
      host.window.channels.firstWhere((channel) => channel.name == 'Jaspr');

  Future<void> init() async {
    await statusBarService.init();
    await runService.init();
  }

  /// Feeds [line] to the run service as if `jaspr daemon` printed it.
  Future<void> daemonPrints(String line) async {
    final event = parseDaemonLine(line);
    if (event == null) {
      return;
    }
    await daemonService.onEvent?.call(event);
  }

  /// Waits for batched output to reach the channel.
  Future<void> flush() =>
      Future<void>.delayed(const Duration(milliseconds: 80));
}
