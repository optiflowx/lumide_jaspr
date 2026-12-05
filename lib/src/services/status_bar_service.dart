import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';

class StatusBarService {
  final LumideContext context;

  static const String _statusItemId = 'jaspr.status';
  static const String _stopItemId = 'jaspr.stop';

  StatusBarService(this.context);

  /// Whether the status item is shown: only while the workspace has a
  /// Jaspr project. Updates made while it is hidden show once it appears.
  bool _isVisible = false;
  String _text = 'Jaspr';
  String _tooltip = 'Jaspr Tools';

  Future<void> init() async {}

  /// Shows the status item when [visible], and removes it otherwise.
  Future<void> setVisible(bool visible) async {
    if (visible == _isVisible) {
      return;
    }

    _isVisible = visible;
    if (!visible) {
      await context.statusBar.disposeItem(_statusItemId);
      await _hideStopItem();
      return;
    }

    await context.statusBar.createItem(
      id: _statusItemId,
      text: _text,
      alignment: 'left',
      priority: 20,
      tooltip: _tooltip,
      command: cmdJasprTools,
    );
  }

  Future<void> _update(String text, String tooltip) async {
    _text = text;
    _tooltip = tooltip;
    if (!_isVisible) {
      return;
    }

    await context.statusBar.updateItem(
      _statusItemId,
      text: text,
      tooltip: tooltip,
      command: cmdJasprTools,
    );
  }

  Future<void> updateVersion(String version) async {
    await _update('Jaspr $version', 'Jaspr CLI $version');
  }

  /// Shows that the CLI couldn't be checked, with [message] saying why.
  Future<void> setCliFailed(String message) async {
    await _update('Jaspr', message);
  }

  Future<void> setStarting() async {
    await _update('Starting Jaspr...', 'Starting Jaspr daemon');
    await _ensureStopItem();
  }

  Future<void> setRunning() async {
    await _update('Jaspr is running', 'Jaspr daemon is running');
    await _ensureStopItem();
  }

  /// Shows what the running daemon is busy with, such as building.
  Future<void> setBusy(String message) async {
    await _update('Jaspr: $message', message);
  }

  Future<void> setFailed() async {
    await _update('Jaspr failed', 'Jaspr failed to start');
    await _hideStopItem();
  }

  Future<void> setStopped() async {
    await _update('Jaspr', 'Jaspr Tools');
    await _hideStopItem();
  }

  Future<void> _ensureStopItem() async {
    try {
      await context.statusBar.createItem(
        id: _stopItemId,
        text: 'Stop Jaspr',
        alignment: 'left',
        priority: 19,
        tooltip: 'Stop Jaspr',
        command: cmdJasprStop,
      );
    } catch (_) {
      await context.statusBar.updateItem(
        _stopItemId,
        text: 'Stop Jaspr',
        tooltip: 'Stop Jaspr',
        command: cmdJasprStop,
      );
      await context.statusBar.show(_stopItemId);
    }
  }

  Future<void> _hideStopItem() async {
    try {
      await context.statusBar.hide(_stopItemId);
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_isVisible) {
      _isVisible = false;
      await context.statusBar.disposeItem(_statusItemId);
    }
    try {
      await context.statusBar.disposeItem(_stopItemId);
    } catch (_) {}
  }
}
