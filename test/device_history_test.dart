import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/services/storage_service.dart';
import 'package:osia_mobile/services/websocket_service.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'paired PC sees a stable alias across app sessions and re-pairing',
    () async {
      Future<Map<String, dynamic>> session() async {
        final frames = <Map<String, dynamic>>[];
        final client = WebSocketService(
          ip: 'localhost',
          token: 'test-only-token',
          storage: StorageService(),
          connectAttemptForTest: () async => true,
          sendFrameForTest: (frame) {
            frames.add(frame);
            return true;
          },
        );
        addTearDown(client.dispose);
        await client.ensureConnected();
        expect(frames, isEmpty);
        client.sendGetDocumentStatus();
        expect(frames.single['type'], 'get_document_status');
        final profile = frames.single['device_profile'] as Map;
        expect(profile['id'], matches(RegExp(r'^[a-f0-9]{64}$')));
        expect(profile.keys, everyElement(isIn(['id', 'platform', 'model'])));
        expect(profile.toString(), isNot(contains('test-only-token')));
        return frames.single;
      }

      final first = await session();
      await StorageService().clearCredentials();
      final second = await session();
      expect(second['device_profile'], first['device_profile']);
      expect(second['device_id'], isNot(first['device_id']));
      await StorageService().clear();
      expect(
        (await session())['device_profile'],
        isNot(first['device_profile']),
      );
    },
  );

  test('missing profile data never prevents pairing', () async {
    final frames = <Map<String, dynamic>>[];
    final client = WebSocketService(
      ip: 'localhost',
      token: 'test-only-token',
      storage: _UnavailableStorage(),
      connectAttemptForTest: () async => true,
      sendFrameForTest: (frame) {
        frames.add(frame);
        return true;
      },
    );
    addTearDown(client.dispose);
    await client.ensureConnected();
    expect(client.state, ConnectionState.connected);
    client.sendGetDocumentStatus();
    expect(frames.single['device_id'], isNotEmpty);
    expect(frames.single['device_profile'], isNot(contains('id')));
  });
}

class _UnavailableStorage extends StorageService {
  @override
  Future<String> historyId() async => throw StateError('unavailable');
}
