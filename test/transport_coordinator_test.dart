import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/services/transport_coordinator.dart';
import 'package:osia_mobile/services/websocket_service.dart';

int _canonicalSequence = 0;

Map<String, dynamic> _canonicalFrame(Map<String, Object?> frame) {
  final sequence = ++_canonicalSequence;
  final type = frame['type']?.toString() ?? '';
  final requestId =
      frame['request_id']?.toString() ??
      frame['client_request_id']?.toString() ??
      '';
  final status = (frame['status'] ?? frame['content'])?.toString() ?? '';
  return <String, dynamic>{
    ...frame,
    'request_id': requestId,
    'client_request_id': requestId,
    'turn_id': frame['turn_id']?.toString() ?? 'turn-$requestId',
    'message_id': 'message-$sequence',
    'event_id': 'event-$sequence',
    'event_type': type,
    'sequence': sequence,
    'terminal':
        type == 'status' ||
        (type == 'turn_status' &&
            <String>{'cancelled', 'canceled', 'rejected'}.contains(status)),
  };
}

void main() {
  test(
    'a pre-accept refusal cannot finalize an accepted or different turn',
    () {
      final service = WebSocketService(
        ip: '127.0.0.1',
        token: 'token',
        autoReconnect: false,
      );
      addTearDown(service.dispose);
      service.rememberRequestForTest('chat', 'pending');
      void reject(String conversation, String request) =>
          service.handleIncomingFrameForTest({
            'type': 'status',
            'content': 'error',
            'pre_accept_rejection': true,
            'conversation_id': conversation,
            'request_id': request,
            'client_request_id': request,
          });
      reject('other', 'pending');
      reject('chat', 'other');
      expect(service.activeTurnIdentity('chat')?.requestId, 'pending');
      reject('chat', 'pending');
      expect(service.activeTurnIdentity('chat'), isNull);
      service.rememberRequestForTest('chat', 'accepted');
      service.handleIncomingFrameForTest(
        _canonicalFrame({
          'type': 'turn_accepted',
          'conversation_id': 'chat',
          'request_id': 'accepted',
        }),
      );
      reject('chat', 'accepted');
      expect(service.isRequestAccepted('accepted'), isTrue);
      expect(service.activeTurnIdentity('chat')?.requestId, 'accepted');
    },
  );

  test('waiting command does not replace direct active-turn correlation', () {
    expect(
      isApplicationTurnStartingFrame(<String, dynamic>{
        'type': 'text',
        'request_id': 'request-control',
        'waiting_turn_command': true,
      }),
      isFalse,
    );
    expect(
      isApplicationTurnStartingFrame(<String, dynamic>{
        'type': 'text',
        'request_id': 'request-new-turn',
      }),
      isTrue,
    );
  });

  test('only one application transport lease can be active', () {
    final coordinator = ApplicationTransportCoordinator();
    final lan = coordinator.tryAcquire(ApplicationTransportKind.lan, Object());

    expect(lan, isNotNull);
    expect(lan!.active, isTrue);
    expect(coordinator.activeKind, ApplicationTransportKind.lan);
    expect(
      coordinator.tryAcquire(ApplicationTransportKind.relay, Object()),
      isNull,
    );

    lan.release();
    expect(lan.active, isFalse);
    final relay = coordinator.tryAcquire(
      ApplicationTransportKind.relay,
      Object(),
    );
    expect(relay, isNotNull);
    expect(coordinator.activeKind, ApplicationTransportKind.relay);

    relay!.release();
    relay.release();
    expect(coordinator.activeKind, isNull);
  });

  test('two WebSocketService instances share one application authority', () {
    final first = WebSocketService(
      ip: '127.0.0.1',
      token: 'token',
      autoReconnect: false,
    );
    final second = WebSocketService(
      ip: '127.0.0.1',
      token: 'token',
      autoReconnect: false,
    );
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    expect(
      first.acquireApplicationTransportForTest(ApplicationTransportKind.lan),
      isTrue,
    );
    expect(
      second.acquireApplicationTransportForTest(ApplicationTransportKind.relay),
      isFalse,
    );
    expect(
      applicationTransportCoordinator.activeKind,
      ApplicationTransportKind.lan,
    );

    // A non-owner disconnect must not release the first service's lease.
    second.disconnect();
    expect(
      applicationTransportCoordinator.activeKind,
      ApplicationTransportKind.lan,
    );
    first.disconnect();
    expect(applicationTransportCoordinator.activeKind, isNull);
  });

  test(
    'normal, error, cancellation and rejection terminals clear activity',
    () {
      final service = WebSocketService(
        ip: '127.0.0.1',
        token: 'token',
        autoReconnect: false,
      );
      addTearDown(service.dispose);

      void accept(String conversationId, String requestId) {
        service.rememberRequestForTest(conversationId, requestId);
        service.handleIncomingFrameForTest(
          _canonicalFrame(<String, Object?>{
            'type': 'turn_accepted',
            'conversation_id': conversationId,
            'client_request_id': requestId,
            'turn_id': 'turn-$requestId',
          }),
        );
        expect(service.isRequestAccepted(requestId), isTrue);
        expect(service.hasActiveApplicationTurnForTest, isTrue);
      }

      accept('conv-done', 'req-done');
      service.handleIncomingFrameForTest(
        _canonicalFrame(<String, Object?>{
          'type': 'status',
          'conversation_id': 'conv-done',
          'client_request_id': 'req-done',
          'content': 'done',
        }),
      );
      expect(service.isRequestAccepted('req-done'), isFalse);
      expect(service.hasActiveApplicationTurnForTest, isFalse);

      accept('conv-error', 'req-error');
      service.handleIncomingFrameForTest(<String, dynamic>{
        'type': 'error',
        'conversation_id': 'conv-error',
        'client_request_id': 'req-error',
      });
      expect(service.isRequestAccepted('req-error'), isFalse);
      expect(service.hasActiveApplicationTurnForTest, isFalse);

      for (final status in <String>['cancelled', 'canceled', 'rejected']) {
        final requestId = 'req-$status';
        final conversationId = 'conv-$status';
        accept(conversationId, requestId);
        service.handleIncomingFrameForTest(
          _canonicalFrame(<String, Object?>{
            'type': 'turn_status',
            'conversation_id': conversationId,
            'client_request_id': requestId,
            'status': status,
          }),
        );
        expect(service.isRequestAccepted(requestId), isFalse, reason: status);
        expect(
          service.hasActiveApplicationTurnForTest,
          isFalse,
          reason: status,
        );
      }
    },
  );

  test('duplicate and stale terminals never clear a newer active request', () {
    final service = WebSocketService(
      ip: '127.0.0.1',
      token: 'token',
      autoReconnect: false,
    );
    addTearDown(service.dispose);

    Map<String, dynamic> frame(String type, String requestId, String status) =>
        _canonicalFrame(<String, Object?>{
          'type': type,
          'conversation_id': 'conv-stale',
          'client_request_id': requestId,
          if (type == 'turn_status') 'status': status else 'content': status,
        });

    service.rememberRequestForTest('conv-stale', 'req-old');
    service.handleIncomingFrameForTest(
      frame('turn_accepted', 'req-old', 'accepted'),
    );
    service.handleIncomingFrameForTest(frame('status', 'req-old', 'done'));
    // A duplicate terminal is idempotent.
    service.handleIncomingFrameForTest(frame('status', 'req-old', 'done'));

    service.rememberRequestForTest('conv-stale', 'req-new');
    service.handleIncomingFrameForTest(
      frame('turn_accepted', 'req-new', 'accepted'),
    );
    service.handleIncomingFrameForTest(frame('status', 'req-old', 'done'));

    expect(service.isRequestAccepted('req-old'), isFalse);
    expect(service.isRequestAccepted('req-new'), isTrue);
    expect(service.isSamePendingRequest('conv-stale', 'req-new'), isTrue);
    expect(service.hasActiveApplicationTurnForTest, isTrue);
  });

  test('legacy untagged terminal and disconnect clear request tracking', () {
    final service = WebSocketService(
      ip: '127.0.0.1',
      token: 'token',
      autoReconnect: false,
      lanDirectV1: false,
      webRtcDirectV1: false,
    );
    addTearDown(service.dispose);

    service.handleIncomingFrameForTest(<String, dynamic>{
      'type': 'turn_accepted',
      'client_request_id': 'req-untagged',
      'turn_id': 'turn-untagged',
    });
    expect(service.hasActiveApplicationTurnForTest, isTrue);
    service.handleIncomingFrameForTest(<String, dynamic>{
      'type': 'status',
      'client_request_id': 'req-untagged',
      'content': 'done',
    });
    expect(service.hasActiveApplicationTurnForTest, isFalse);

    service.handleIncomingFrameForTest(<String, dynamic>{
      'type': 'turn_accepted',
      'client_request_id': 'req-disconnect',
      'turn_id': 'turn-disconnect',
    });
    expect(service.hasActiveApplicationTurnForTest, isTrue);
    service.disconnect();
    expect(service.isRequestAccepted('req-disconnect'), isFalse);
    expect(service.hasActiveApplicationTurnForTest, isFalse);
  });
}
