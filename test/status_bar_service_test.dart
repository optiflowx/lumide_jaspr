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

    test('shows only the logo with the version as the tooltip', () async {
      final host = FakeHost();
      final service = StatusBarService(host);
      await service.setVisible(true);

      await service.updateVersion('0.23.6');

      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'Jaspr CLI 0.23.6');
    });

    test('says in the tooltip that the CLI is missing', () async {
      final host = FakeHost();
      final service = StatusBarService(host);
      await service.setVisible(true);

      await service.setCliMissing();

      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'Jaspr CLI not found');
    });

    test('puts the failure message in the tooltip', () async {
      final host = FakeHost();
      final service = StatusBarService(host);
      await service.setVisible(true);

      await service.setCliFailed('broken snapshot');

      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'broken snapshot');
    });

    test('returns to the logo and the version after a run', () async {
      final host = FakeHost();
      final service = StatusBarService(host);
      await service.setVisible(true);
      await service.updateVersion('0.23.6');

      await service.setStarting();
      expect(host.statusBar.items['jaspr.status'], 'Starting Jaspr...');
      await service.setRunning();
      expect(host.statusBar.items['jaspr.status'], 'Jaspr is running');
      await service.setBusy('Building');
      expect(host.statusBar.items['jaspr.status'], 'Jaspr: Building');
      await service.setFailed();
      expect(host.statusBar.items['jaspr.status'], 'Jaspr failed');

      await service.setStopped();

      expect(host.statusBar.items['jaspr.status'], '');
      expect(host.statusBar.tooltips['jaspr.status'], 'Jaspr CLI 0.23.6');
    });

    test('creates the item with the logo even without text', () async {
      final host = FakeHost();
      final service = StatusBarService(host);

      await service.setVisible(true);

      expect(host.statusBar.items['jaspr.status'], '');
    });
  });
}
