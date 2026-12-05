/// The `{x, y}` screen position a command was invoked at, such as the
/// click on the status bar, or null when [args] carry none or a malformed
/// one.
Map<String, int>? positionOf(Map<String, dynamic>? args) {
  final position = args?['position'];
  if (position is! Map) {
    return null;
  }

  final x = position['x'];
  final y = position['y'];
  if (x is! num || y is! num || !x.isFinite || !y.isFinite) {
    return null;
  }

  return {'x': x.toInt(), 'y': y.toInt()};
}
