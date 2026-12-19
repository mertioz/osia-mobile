import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/services/websocket_service.dart' as ws;
import 'package:osia_mobile/widgets/model_selector_sheet.dart';

void main() {
  test(
    'local reasoning preferences cannot overwrite the same cloud model ID',
    () {
      const id = 'same';
      var settings = const ws.OsiaReasoningConfig();
      for (final (provider, level) in [
        ('openai', 'max'),
        ('ollama', 'off'),
        ('lmstudio', 'high'),
      ]) {
        settings = settings.withModelOverride(
          ws.OsiaReasoningConfig.modelKey(provider, id),
          level,
        );
      }
      expect(settings.models, {
        'same': 'max',
        'ollama:same': 'off',
        'lmstudio:same': 'high',
      });
      for (final lang in ['en', 'fr', 'zh', 'ja', 'de', 'es']) {
        final strings = osiaStringsForCode(lang);
        expect(const ModelReasoningOption('on').label(strings), isNot('on'));
        expect(strings.reasoningOn, isNot(strings.reasoningOff));
      }
    },
  );

  test(
    'grouped catalogues keep the exact local default and provider facts',
    () {
      final service = ws.WebSocketService(
        ip: '127.0.0.1',
        token: 'test',
        autoReconnect: false,
      );
      addTearDown(service.dispose);
      final frame = {
        'type': 'models_list',
        'current': 'same',
        'current_provider': 'lmstudio',
        'current_is_default': true,
        'catalogue': {
          'version': 1,
          'refreshing': true,
          'providers': [
            {
              'providerId': 'openai',
              'models': [
                {
                  'id': 'same',
                  'lifecycle': 'deprecated',
                  'capabilities': {'streaming': false},
                },
                {'id': 'other', 'providerId': 'lmstudio'},
                {'id': 'retired', 'lifecycle': 'retired'},
                {'id': 'cached', 'availability': 'stale'},
              ],
            },
            {
              'providerId': 'lmstudio',
              'models': [
                {
                  'id': 'same',
                  'capabilities': {'context_window': 2048, 'tool_calls': true},
                },
              ],
            },
          ],
        },
      };
      service.handleIncomingFrameForTest(frame);
      final snapshot = service.latestModels!;
      expect(snapshot.currentProvider, 'lmstudio');
      expect(snapshot.currentIsDefault, isTrue);
      expect(snapshot.refreshing, isTrue);
      expect(snapshot.models.map((m) => m.id), ['same', 'cached', 'same']);
      expect(snapshot.models.first.provider, 'openai');
      expect(snapshot.models.first.deprecated, isTrue);
      expect(snapshot.models.first.streaming, isFalse);
      expect(snapshot.models[1].selectable, isFalse);
      final local = snapshot.models.last;
      expect(local.provider, 'lmstudio');
      expect(local.contextWindow, 2048);
      expect(local.toolCalls, isTrue);
      expect(local.streaming, isNull);
      expect(local.selectable, isTrue);
      service.handleIncomingFrameForTest({
        ...frame,
        'current_is_default': false,
      });
      expect(service.latestModels!.currentIsDefault, isFalse);
    },
  );

  test(
    'legacy flat list remains usable and a final empty snapshot is authoritative',
    () {
      final service = ws.WebSocketService(
        ip: '127.0.0.1',
        token: 'test',
        autoReconnect: false,
      );
      addTearDown(service.dispose);
      service.handleIncomingFrameForTest({
        'type': 'models_list',
        'current': 'offline',
        'models': [
          {'provider': 'ollama', 'id': 'offline'},
          {'provider': 'lmstudio', 'id': 'offline'},
          {'provider': 'deepseek', 'id': 'noncanonical'},
          {
            'provider': 'anthropic',
            'id': 'not-listed',
            'availability': 'unverified',
          },
        ],
      });
      final old = service.latestModels!;
      expect(old.models.map((m) => m.provider), ['ollama', 'lmstudio']);
      expect(old.currentIsDefault, isFalse);
      expect(old.refreshing, isFalse);
      service.handleIncomingFrameForTest({
        'type': 'models_list',
        'catalogue': {'version': 1, 'providers': [], 'refreshing': false},
      });
      final picker = ModelSelectorState.fromConnection(
        service,
        old.models,
        'Error',
      );
      expect(picker.models, isEmpty);
      expect(picker.isLoading, isFalse);
    },
  );
}
