import 'package:lumide_jaspr/lumide_jaspr.dart';

/// A [ServeDaemonService] that starts no process.
class FakeDaemonService extends ServeDaemonService {
  FakeDaemonService({
    required super.sdkManager,
    required super.logService,
    required super.processHub,
  });

  final starts = <String>[];
  final startArgs = <List<String>>[];
  int shutdowns = 0;

  /// When set, starting fails with it.
  Object? startError;

  /// When set, starting waits for it, as a spawn takes a while.
  Future<void>? startGate;
  int startCalls = 0;

  bool _running = false;

  /// Requests sent to the daemon, with their params.
  final requests = <(String, Map<String, Object?>)>[];

  /// How the daemon answers each request.
  Map<String, dynamic> Function(String method, Map<String, Object?> params)
  reply = (method, params) => {
    'result': {'code': 0, 'message': 'Success'},
  };

  @override
  Future<Map<String, dynamic>> request(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    requests.add((method, params));
    return reply(method, params);
  }

  @override
  bool get isRunning => _running;

  @override
  Future<void> start({
    required String workingDirectory,
    List<String> args = const [],
    Map<String, String>? environment,
  }) async {
    startCalls++;
    await startGate;
    if (startError case final error?) {
      throw error;
    }

    starts.add(workingDirectory);
    startArgs.add(args);
    _running = true;
  }

  @override
  Future<void> shutdown({Duration timeout = const Duration(seconds: 5)}) async {
    shutdowns++;
    exit(0);
  }

  @override
  Future<void> kill() async => exit(-9);

  /// Ends the daemon as if its process exited with [code].
  void exit(int code) {
    if (!_running) {
      return;
    }

    _running = false;
    onExit?.call(code);
  }
}
