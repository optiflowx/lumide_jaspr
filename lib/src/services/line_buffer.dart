/// Splits process output chunks into lines.
///
/// A line longer than [maxLineLength] is cut there, so a process that never
/// prints a line break cannot grow the buffer without end.
class LineBuffer {
  LineBuffer({this.maxLineLength = 1 << 20});

  final int maxLineLength;
  String _partial = '';

  /// The lines [chunk] completes. A trailing partial line waits for the
  /// next chunk.
  List<String> add(String chunk) {
    final firstBreak = chunk.indexOf('\n');
    if (firstBreak < 0) {
      _keep(chunk);
      return const [];
    }

    _keep(chunk.substring(0, firstBreak));
    final completed = _partial;
    final lastBreak = chunk.lastIndexOf('\n');
    final whole = switch (lastBreak > firstBreak) {
      true => chunk.substring(firstBreak + 1, lastBreak).split('\n'),
      false => const <String>[],
    };
    _partial = '';
    _keep(chunk.substring(lastBreak + 1));

    return [
      for (final line in [completed, ...whole]) _withoutCarriageReturn(line),
    ];
  }

  /// The partial line left, once the output ended.
  List<String> close() {
    final rest = _partial;
    _partial = '';
    return switch (rest.isEmpty) {
      true => const [],
      false => [_withoutCarriageReturn(rest)],
    };
  }

  void _keep(String text) {
    final room = maxLineLength - _partial.length;
    if (room <= 0) {
      return;
    }

    _partial += switch (text.length > room) {
      true => text.substring(0, room),
      false => text,
    };
  }

  static String _withoutCarriageReturn(String line) =>
      switch (line.endsWith('\r')) {
        true => line.substring(0, line.length - 1),
        false => line,
      };
}
