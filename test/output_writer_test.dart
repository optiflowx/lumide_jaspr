import 'package:lumide_jaspr/src/services/output_writer.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  test('sends output in batches, one request at a time', () async {
    final output = FakeOutput(
      'Jaspr',
      appendDelay: const Duration(milliseconds: 20),
    );
    final writer = OutputWriter(output);

    for (var i = 0; i < 1000; i++) {
      writer.add('line $i\n');
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
    writer.add('last\n');
    await writer.close();

    expect(output.appends, lessThan(5));
    expect(output.mostWritingAtOnce, 1);
    expect(output.text.toString(), startsWith('line 0\nline 1\n'));
    expect(output.text.toString(), endsWith('line 999\nlast\n'));
  });

  test('drops output past the cap and says how much', () async {
    final output = FakeOutput('Jaspr');
    final writer = OutputWriter(output, maxPending: 10);

    writer
      ..add('12345')
      ..add('67890')
      ..add('dropped');
    await writer.close();

    expect(
      output.text.toString(),
      '1234567890\n[7 characters of output dropped]\n',
    );
  });
}
