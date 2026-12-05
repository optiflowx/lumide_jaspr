import 'package:lumide_jaspr/lumide_jaspr.dart';
import 'package:test/test.dart';

import 'support/fake_host.dart';

void main() {
  group('status bar', () {
    test(
      'puts the Jaspr item on the right, next to the other plugins',
      () async {
        final host = FakeHost();
        final service = StatusBarService(host);

        await service.setVisible(true);

        expect(host.statusBar.alignments['jaspr.status'], 'right');
        expect(host.statusBar.priorities['jaspr.status'], 94);
      },
    );

    test('puts Stop Jaspr right beside the Jaspr item', () async {
      final host = FakeHost();
      final service = StatusBarService(host);
      await service.setVisible(true);

      await service.setRunning();

      expect(host.statusBar.alignments['jaspr.stop'], 'right');
      expect(host.statusBar.priorities['jaspr.stop'], 93);
    });
  });
}
