import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/services/websocket_service.dart';

void main() {
  test(
    'a failed or partly decoded list cannot confirm the targets of a deletion',
    () async {
      final sent = <Map<String, dynamic>>[];
      final service = WebSocketService(
        ip: '127.0.0.1',
        token: 'test-only',
        sendFrameForTest: (frame) {
          sent.add(frame);
          return true;
        },
      );
      addTearDown(service.dispose);
      for (final malformed in [
        {'snapshot_error': 'project_index_unavailable'},
        {'snapshot_error': 'history_incomplete', 'items': []},
        {'items': 'invalid'},
        {
          'items': [
            {'id': 'a'},
            {'id': 'a'},
          ],
        },
        {
          'items': [
            {'id': 'a', 'folder_id': 'missing'},
          ],
        },
        {
          'items': [1],
        },
        {
          'items': [],
          'folders': [null],
        },
      ]) {
        final result = service.requestCanonicalConversationSnapshot();
        final check = expectLater(result, throwsStateError);
        service.handleIncomingFrameForTest({
          'type': 'conversations',
          'operation_id': sent.last['operation_id'],
          ...malformed,
        });
        await check;
      }
      final empty = service.requestCanonicalConversationSnapshot();
      service.handleIncomingFrameForTest({
        'type': 'conversations',
        'operation_id': sent.last['operation_id'],
        'items': [],
      });
      expect((await empty).conversations, isEmpty);
    },
  );

  test('frozen selection survives retries and is copied before transport', () {
    final sent = <Map<String, dynamic>>[];
    final service = WebSocketService(
      ip: '127.0.0.1',
      token: 'test-only',
      sendFrameForTest: (frame) {
        sent.add(frame);
        return true;
      },
    );
    addTearDown(service.dispose);
    final ids = ['one', 'two'];
    service.sendBulkDeleteUngroupedConversations(
      expectedCount: 2,
      expectedIds: ids,
    );
    service.sendDeleteConversationProject(
      'work',
      expectedCount: 2,
      expectedIds: ids,
    );
    ids.clear();
    for (final frame in sent) {
      expect(frame['expected_count'], 2);
      expect(frame['expected_ids'], ['one', 'two']);
    }
  });

  test(
    'transport rejection cannot leave an optimistic project operation pending',
    () {
      final service = WebSocketService(
        ip: '127.0.0.1',
        token: 'test-only',
        sendFrameForTest: (_) => false,
      );
      addTearDown(service.dispose);
      expect(service.sendDeleteConversation('id'), isEmpty);
      expect(
        service.sendBulkDeleteUngroupedConversations(expectedCount: 1),
        isEmpty,
      );
      expect(
        service.sendDeleteConversationProject('work', expectedCount: 1),
        isEmpty,
      );
      expect(service.sendCreateConversationFolder('Work'), isEmpty);
      expect(service.sendNewConversationInProject('work'), isEmpty);
      expect(service.sendMoveConversationToFolder('id', 'work'), isEmpty);
      expect(
        service.sendConversationFolderContextPolicy('work', true),
        isEmpty,
      );
      expect(service.sendRenameConversationFolder('work', 'Office'), isEmpty);
      expect(service.sendReorderConversationFolders(['work']), isEmpty);
    },
  );
}
