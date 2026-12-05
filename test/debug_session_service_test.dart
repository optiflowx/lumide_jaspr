import 'package:lumide_jaspr/src/services/debug_session_service.dart';
import 'package:test/test.dart';

void main() {
  group('vmServiceWebSocketUri', () {
    test('turns the http URI jaspr daemon reports into a WebSocket URI', () {
      expect(
        vmServiceWebSocketUri('http://127.0.0.1:8181/Zx2Cq3vjSmk=/'),
        'ws://127.0.0.1:8181/Zx2Cq3vjSmk=/ws',
      );
    });

    test('adds the ws segment to a path without a trailing slash', () {
      expect(
        vmServiceWebSocketUri('http://127.0.0.1:8181/abc='),
        'ws://127.0.0.1:8181/abc=/ws',
      );
    });

    test('keeps https secure', () {
      expect(
        vmServiceWebSocketUri('https://example.com/abc=/'),
        'wss://example.com/abc=/ws',
      );
    });

    test('keeps WebSocket URIs as they are', () {
      expect(
        vmServiceWebSocketUri('ws://127.0.0.1:9000/token='),
        'ws://127.0.0.1:9000/token=',
      );
      expect(
        vmServiceWebSocketUri('ws://127.0.0.1:8181/abc=/ws'),
        'ws://127.0.0.1:8181/abc=/ws',
      );
    });
  });
}
