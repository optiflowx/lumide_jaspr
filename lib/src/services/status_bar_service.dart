import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_jaspr/src/constants.dart';
import 'package:lumide_jaspr/src/services/plugin_files.dart';

class StatusBarService {
  final LumideContext context;

  static const String _statusItemId = 'jaspr.status';
  static const String _stopItemId = 'jaspr.stop';

  StatusBarService(this.context);

  /// Whether the status item is shown: only while the workspace has a
  /// Jaspr project. Updates made while it is hidden show once it appears.
  bool _isVisible = false;
  String _text = '';
  String _tooltip = 'Jaspr Tools';

  /// What the item's tooltip says while idle: the CLI's version, or why
  /// there is none.
  String _idleTooltip = 'Jaspr Tools';

  /// Lumide doesn't resolve a status item's icon against the plugin's
  /// folder, so it gets the logo's absolute path.
  late final Future<String?> _iconPath = pluginFile(assetIconJasprSolid);

  Future<void> init() async {}

  /// Shows the status item when [visible], and removes it otherwise.
  Future<void> setVisible(bool visible) async {
    final iconPath = await _iconPath;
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
      iconPath: iconPath,
      alignment: 'right',
      priority: 94,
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
    _idleTooltip = 'Jaspr CLI $version';
    await _update('', _idleTooltip);
  }

  Future<void> setCliMissing() async {
    _idleTooltip = 'Jaspr CLI not found';
    await _update('', _idleTooltip);
  }

  /// Shows that the CLI couldn't be checked, with [message] saying why.
  Future<void> setCliFailed(String message) async {
    _idleTooltip = message;
    await _update('', message);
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
    await _update('', _idleTooltip);
    await _hideStopItem();
  }

  Future<void> _ensureStopItem() async {
    try {
      await context.statusBar.createItem(
        id: _stopItemId,
        text: 'Stop Jaspr',
        alignment: 'right',
        priority: 93,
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
