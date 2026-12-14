import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/services/transport_coordinator.dart';
import 'package:osia_mobile/services/websocket_service.dart';

Map<String, dynamic> snapshot(int second, {String type = 'memory'}) => {
  'type': type,
  'memory': {
    'schema_version': 1,
    'updated_at': DateTime.utc(2026, 12, 14, 12, 0, second).toIso8601String(),
    'entries': [
      {
        'id': 'mem_office',
        'key': 'office',
        'title': 'Revision $second',
        'value': {'kind': 'text', 'data': 'Local note'},
      },
    ],
  },
};

void main() {
  late List<Map<String, dynamic>> frames;
  late WebSocketService service;
  var deliver = true;

  setUp(() {
    deliver = true;
    frames = [];
    service = WebSocketService(
      ip: '127.0.0.1',
      token: 'test-only',
      autoReconnect: false,
      sendFrameForTest: (frame) {
        frames.add(frame);
        return deliver;
      },
    );
    service.markDirectTransportConnectedForTest(ApplicationTransportKind.lan);
    addTearDown(service.dispose);
  });

  test('late refresh cannot replace a more recent PC edit', () async {
    final visible = <String>[];
    final sub = service.memoryStream.listen(
      (data) => visible.add(data.entries.single.title),
    );
    addTearDown(sub.cancel);
    service.handleIncomingFrameForTest(snapshot(2, type: 'memory_updated'));
    service.handleIncomingFrameForTest(snapshot(1));
    await Future<void>.delayed(Duration.zero);
    expect(visible, ['Revision 2']);
    expect(service.memorySnapshot?.entries.single.title, 'Revision 2');
  });

  test('a lost transport clears the old PC snapshot and order cursor', () {
    service.handleIncomingFrameForTest(snapshot(5));
    service.disconnect();
    expect(service.memorySnapshot, isNull);
    service.handleIncomingFrameForTest(snapshot(6));
    expect(service.memorySnapshot, isNull);
    service.markDirectTransportConnectedForTest(
      ApplicationTransportKind.webrtc,
    );
    service.handleIncomingFrameForTest(snapshot(1));
    expect(service.memorySnapshot?.entries.single.title, 'Revision 1');
  });

  test('only the exact receipt completes a pending write', () async {
    final revision = DateTime.utc(2026, 12, 14, 12, 0, 1, 5);
    final pending = service.deleteMemory(
      'mem_office',
      expectedUpdatedAt: revision,
    );
    MemoryWriteResult? observed;
    unawaited(pending.then((result) => observed = result));
    final request = frames.single;
    final id = request['memory_write_id'] as String;
    expect(request['expected_updated_at'], revision.toIso8601String());
    final result = <String, dynamic>{
      'type': 'memory_write_result',
      'memory_write_id': id,
      'operation': 'delete_memory',
      'ok': true,
    };
    service.handleIncomingFrameForTest(snapshot(3));
    service.handleIncomingFrameForTest(snapshot(4, type: 'memory_updated'));
    service.handleIncomingFrameForTest({
      ...result,
      'operation': 'clear_memory',
    });
    service.handleIncomingFrameForTest({...result, 'memory_write_id': 'other'});
    await Future<void>.delayed(Duration.zero);
    expect(observed, isNull);
    service.handleIncomingFrameForTest(result);
    expect(await pending, MemoryWriteResult.confirmed);
    service.handleIncomingFrameForTest(result);
    expect(frames, hasLength(1));
  });

  test(
    'rejected edit and concurrent clear are independently resolved',
    () async {
      final edit = service.upsertMemory({'title': 'Edit'});
      final clear = service.clearMemory();
      expect(
        frames.first['memory_write_id'],
        isNot(frames.last['memory_write_id']),
      );
      service.handleIncomingFrameForTest({
        'type': 'memory_error',
        'operation': 'clear_memory',
        'memory_write_id': frames.last['memory_write_id'],
        'code': 'conflict',
      });
      expect(await clear, MemoryWriteResult.conflict);
      service.handleIncomingFrameForTest({
        'type': 'memory_error',
        'operation': 'upsert_memory',
        'memory_write_id': frames.first['memory_write_id'],
        'code': 'secret_rejected',
      });
      expect(await edit, MemoryWriteResult.secretRejected);
    },
  );

  test('failed send and link loss do not retry an uncertain change', () async {
    deliver = false;
    expect(await service.clearMemory(), MemoryWriteResult.notSent);
    deliver = true;
    final pending = service.deleteMemory('mem_office');
    service.disconnect();
    expect(await pending, MemoryWriteResult.unconfirmed);
    expect(await service.clearMemory(), MemoryWriteResult.notSent);
    service.markDirectTransportConnectedForTest(ApplicationTransportKind.lan);
    expect(frames, hasLength(2));
  });

  testWidgets('a legacy snapshot updates the list without confirming a write', (
    tester,
  ) async {
    final pending = service.upsertMemory({'title': 'Legacy'});
    service.handleIncomingFrameForTest(snapshot(1, type: 'memory_updated'));
    await tester.pump(const Duration(seconds: 16));
    expect(await pending, MemoryWriteResult.unconfirmed);
    expect(service.memorySnapshot?.entries.single.title, 'Revision 1');
    expect(frames, hasLength(1));
  });

  test('broken snapshots never pretend that all entries were erased', () async {
    service.handleIncomingFrameForTest(snapshot(2));
    final error = service.memoryErrorStream.first;
    service.handleIncomingFrameForTest({
      'type': 'memory_updated',
      'memory': {'entries': 'unavailable'},
    });
    expect((await error).code, 'invalid_snapshot');
    expect(service.memorySnapshot?.entries.single.title, 'Revision 2');
  });
}
