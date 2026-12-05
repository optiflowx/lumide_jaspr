import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final snippets =
      jsonDecode(File('snippets/dart.json').readAsStringSync())
          as Map<String, dynamic>;

  test('no snippet uses text(), which jaspr 0.23 deprecates for .text()', () {
    final bareText = RegExp(r'(^|[^.\w])text\(');

    for (final MapEntry(key: name, value: snippet) in snippets.entries) {
      final body = (snippet['body'] as List).join('\n');
      expect(bareText.hasMatch(body), isFalse, reason: name);
    }
  });

  test('jtext inserts a .text() component', () {
    expect(snippets['Jaspr Text Component']['body'], [".text('\$1'),"]);
  });
}
