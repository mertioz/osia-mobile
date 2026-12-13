import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/screens/providers_screen.dart';
import 'package:osia_mobile/services/transport_coordinator.dart';
import 'package:osia_mobile/services/websocket_service.dart' as ws;
import 'package:osia_mobile/theme.dart';

class _CronSocket extends ws.WebSocketService {
  _CronSocket(this.sent, {bool direct = true})
    : super(
        ip: '127.0.0.1',
        token: 'test-only',
        autoReconnect: false,
        sendFrameForTest: (frame) {
          sent.add(frame);
          return true;
        },
      ) {
    if (direct) {
      markDirectTransportConnectedForTest(ApplicationTransportKind.lan);
    }
  }

  final List<Map<String, dynamic>> sent;
  bool rejectWrites = false;

  @override
  bool sendSetCronJobs(
    List<Map<String, dynamic>> jobs, {
    String? expectedRevision,
    String? writeId,
  }) {
    if (rejectWrites) return false;
    return super.sendSetCronJobs(
      jobs,
      expectedRevision: expectedRevision,
      writeId: writeId,
    );
  }

  @override
  Future<void> ensureConnected({
    String reason = 'unspecified',
    bool forceReconnect = false,
  }) async {}

  List<Map<String, dynamic>> get writes => sent
      .where(
        (frame) =>
            frame['type'] == 'set_setting' && frame['key'] == 'cron_jobs',
      )
      .toList();

  void emitConfig(
    String revision,
    List<Map<String, dynamic>> jobs, {
    bool conflict = false,
    bool runWindowSupported = false,
    bool receipts = false,
    Map<String, dynamic>? receipt,
  }) {
    handleIncomingFrameForTest({
      'type': 'config',
      'config': {
        'cron_jobs': jobs,
        'cron_jobs_revision': revision,
        if (conflict) 'cron_jobs_conflict': true,
        if (runWindowSupported) 'cron_run_window_supported': true,
        if (receipts) 'cron_write_receipts': true,
        'cron_write_result': ?receipt,
      },
    });
  }
}

const _original = {
  'id': 'original',
  'task': 'Original task',
  'schedule': 'every 5 minutes',
  'enabled': true,
};
const _newOnPc = {
  'id': 'new-on-pc',
  'task': 'Added on PC',
  'schedule': 'every 10 minutes',
  'enabled': true,
};

Future<_CronSocket> _openCron(WidgetTester tester) async {
  final service = _CronSocket([]);
  addTearDown(service.dispose);
  await tester.pumpWidget(
    OsiaTheme(
      palette: osiaPalette,
      child: OsiaL10n(
        strings: osiaStringsEn,
        child: MaterialApp(
          home: Scaffold(body: SystemSettingsSection(wsService: service)),
        ),
      ),
    ),
  );
  service.emitConfig('revision-1', [_original]);
  await tester.pump();
  await tester.tap(find.text(osiaStringsEn.catScheduledTasks));
  await tester.pumpAndSettle();
  return service;
}

void main() {
  testWidgets(
    'only canonical run states and PC wall times appear in a narrow list',
    (tester) async {
      final service = await _openCron(tester);
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final running = {
        ..._original,
        'active_occurrence_id': 'active-1',
        'last_run_at': '2026-12-13T23:15',
        'last_status': 'success_verified',
        'next_start_at': '2026-12-14T08:30',
      };
      service.emitConfig('revision-1', [running]);
      await tester.pumpAndSettle();
      expect(find.text('Running · 12/13/2026 23:15'), findsOneWidget);
      expect(find.text('Scheduled for · 12/14/2026 08:30'), findsOneWidget);
      expect(find.textContaining(osiaStringsEn.cronCompleted), findsNothing);
      expect(find.byTooltip(osiaStringsEn.scheduledCancelRun), findsOneWidget);
      expect(tester.takeException(), isNull);
      service.emitConfig('revision-1', [
        {
          ..._original,
          'last_status': 'outcome_unknown',
          'last_run_at': '2026-02-31T23:15',
        },
        {
          ..._newOnPc,
          'last_status': 'PRIVATE_DIAGNOSTIC',
          'last_run_at': 'PRIVATE_TIME',
        },
      ]);
      await tester.pumpAndSettle();
      expect(find.byTooltip(osiaStringsEn.scheduledCancelRun), findsNothing);
      expect(find.text(osiaStringsEn.cronUnknown), findsOneWidget);
      expect(find.textContaining('PRIVATE_'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(service.writes, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a failed send never removes or switches a PC task locally', (
    tester,
  ) async {
    final service = await _openCron(tester);
    service.rejectWrites = true;
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.text(osiaStringsEn.cronNotSent), findsOneWidget);
    await tester.tap(find.byTooltip(osiaStringsEn.delete));
    await tester.pumpAndSettle();
    expect(find.text('Original task'), findsOneWidget);
    expect(service.writes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the editor keeps its draft until the exact PC write succeeds', (
    tester,
  ) async {
    final service = await _openCron(tester);
    service.emitConfig('revision-1', [_original], receipts: true);
    await tester.pump();
    await tester.tap(find.text('Original task'));
    await tester.pump();
    service.handleIncomingFrameForTest({
      'type': 'conversations_list',
      'conversations': [],
    });
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Original task'),
      'Preserve this draft',
    );
    final save = find.text(osiaStringsEn.save);
    await tester.ensureVisible(save);
    service.rejectWrites = true;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Preserve this draft'), findsOneWidget);
    expect(find.text(osiaStringsEn.cronNotSent), findsOneWidget);
    expect(service.writes, isEmpty);
    service.rejectWrites = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    final write = service.writes.single;
    expect(write['cron_write_id'], isA<String>());
    expect(write['expected_cron_jobs_revision'], 'revision-1');
    final updated = {..._original, 'task': 'Preserve this draft'};
    service.emitConfig(
      'revision-2',
      [updated],
      receipts: true,
      receipt: {'id': 'unrelated', 'ok': true},
    );
    await tester.pump();
    expect(find.text(osiaStringsEn.cronSaving), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Preserve this draft'),
      findsOneWidget,
    );
    service.emitConfig(
      'revision-2',
      [updated],
      receipts: true,
      receipt: {'id': write['cron_write_id'], 'ok': true},
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Preserve this draft'), findsOneWidget);
    expect(service.writes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a partial config cannot replace the last complete cron list', (
    tester,
  ) async {
    final service = await _openCron(tester);
    service.handleIncomingFrameForTest({
      'type': 'config',
      'config': {'desktop_autostart_enabled': true},
    });
    await tester.pumpAndSettle();
    expect(find.text('Original task'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(service.writes.single['expected_cron_jobs_revision'], 'revision-1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a rejected write keeps the PC row and allows a later change', (
    tester,
  ) async {
    final service = await _openCron(tester);
    service.emitConfig('revision-1', [_original], receipts: true);
    await tester.pump();
    await tester.tap(find.byTooltip(osiaStringsEn.delete));
    await tester.pump();
    final id = service.writes.single['cron_write_id'];
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    service.emitConfig(
      'revision-1',
      [_original],
      receipts: true,
      receipt: {'id': id, 'ok': false, 'code': 'storage_error'},
    );
    await tester.pumpAndSettle();
    expect(find.text(osiaStringsEn.cronNotSaved), findsOneWidget);
    expect(find.text('Original task'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    final next = service.writes.last['cron_write_id'];
    expect(next, isNot(id));
    service.emitConfig(
      'revision-2',
      [
        {..._original, 'enabled': false},
      ],
      receipts: true,
      receipt: {'id': next, 'ok': true},
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a disconnect never repeats a pending task edit', (tester) async {
    final service = await _openCron(tester);
    service.emitConfig('revision-1', [_original], receipts: true);
    await tester.pump();
    await tester.tap(find.byType(Switch));
    await tester.pump();
    final id = service.writes.single['cron_write_id'];
    service.disconnect();
    await tester.pumpAndSettle();
    expect(find.text(osiaStringsEn.cronUnconfirmed), findsOneWidget);
    service.markDirectTransportConnectedForTest(
      ApplicationTransportKind.webrtc,
    );
    await tester.pump();
    service.emitConfig('revision-3', [_newOnPc], receipts: true);
    await tester.pump();
    service.emitConfig(
      'revision-2',
      [_original],
      receipts: true,
      receipt: {'id': id, 'ok': true},
    );
    await tester.pumpAndSettle();
    expect(find.text('Added on PC'), findsOneWidget);
    expect(service.writes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a missing acknowledgement refreshes without repeating the write',
    (tester) async {
      final service = await _openCron(tester);
      service.emitConfig('revision-1', [_original], receipts: true);
      await tester.pump();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(find.text(osiaStringsEn.cronSaving), findsOneWidget);
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.text(osiaStringsEn.cronUnconfirmed), findsOneWidget);
      expect(service.writes, hasLength(1));
      expect(service.sent.last['type'], 'get_config');
      service.emitConfig('revision-2', [
        {..._original, 'enabled': false},
      ], receipts: true);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(service.writes, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'paired task keeps the selected account model through save and reopen',
    (tester) async {
      final service = await _openCron(tester);
      final record = {
        ..._original,
        'title': 'Météo',
        'task': 'Vérifie la météo',
        'conversation_id': 'conv-meteo',
        'timezone': 'Europe/Paris',
      };
      service.emitConfig('revision-2', [record]);
      service.handleIncomingFrameForTest({
        'type': 'models_list',
        'models': [
          {'id': 'gpt-6.2', 'provider': 'openai', 'label': 'GPT API'},
          {
            'id': 'gpt-6.2',
            'provider': 'chatgpt_account',
            'label': 'GPT 6.2 Codex',
          },
        ],
      });
      await tester.pumpAndSettle();
      Future<void> openEditor() async {
        await tester.tap(find.text('Météo'));
        await tester.pump();
        service.handleIncomingFrameForTest({
          'type': 'conversations_list',
          'conversations': [
            {'id': 'conv-meteo', 'title': 'Météo du jour'},
          ],
        });
        await tester.pumpAndSettle();
      }

      await openEditor();
      expect(
        find.widgetWithText(TextField, 'Vérifie la météo'),
        findsOneWidget,
      );
      expect(find.text('Europe/Paris'), findsOneWidget);
      final defaultChoice = find.text(osiaStringsEn.cronModelDefault);
      await tester.ensureVisible(defaultChoice);
      await tester.tap(defaultChoice);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('provider:chatgpt_account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GPT 6.2 Codex'));
      await tester.pumpAndSettle();
      final save = find.text(osiaStringsEn.save);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final saved =
          (service.writes.single['value'] as List).single
              as Map<String, dynamic>;
      expect(saved['model'], {
        'id': 'gpt-6.2',
        'provider': 'chatgpt_account',
        'label': 'GPT 6.2 Codex',
      });
      expect(saved['conversation_id'], 'conv-meteo');
      expect(saved['task'], 'Vérifie la météo');
      service.emitConfig('revision-3', [saved]);
      await tester.pumpAndSettle();
      await openEditor();
      expect(find.textContaining('GPT 6.2 Codex'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a paired window is projected, saved and cleared with the PC revision',
    (tester) async {
      final service = await _openCron(tester);
      const window = {'start': '22:00', 'end': '03:00'};
      final record = {..._original, 'run_window': window};
      service.emitConfig('revision-2', [record], runWindowSupported: true);
      await tester.pumpAndSettle();
      expect(find.textContaining('22:00 – 03:00'), findsOneWidget);

      Future<void> openEditor() async {
        await tester.tap(find.text('Original task'));
        await tester.pump();
        service.handleIncomingFrameForTest({
          'type': 'conversations_list',
          'conversations': [],
        });
        await tester.pumpAndSettle();
      }

      Future<void> save() async {
        final button = find.text(osiaStringsEn.save);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await openEditor();
      final toggle = find.widgetWithText(
        SwitchListTile,
        osiaStringsEn.cronRunWindow,
      );
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await save();
      expect(
        service.writes.single['expected_cron_jobs_revision'],
        'revision-2',
      );
      expect(
        (service.writes.single['value'] as List).single['run_window'],
        window,
      );

      service.emitConfig('revision-3', [record], runWindowSupported: true);
      await tester.pumpAndSettle();
      await openEditor();
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await save();
      final removed = (service.writes.last['value'] as List).single as Map;
      expect(removed, containsPair('run_window', null));
      expect(service.writes.last['expected_cron_jobs_revision'], 'revision-3');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Stop targets the running occurrence once and leaves the recurrence enabled',
    (tester) async {
      final service = await _openCron(tester);
      final running = {..._original, 'active_occurrence_id': 'occ-1'};
      service.emitConfig('revision-1', [running]);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(osiaStringsEn.scheduledCancelRun));
      await tester.pump();
      expect(find.byTooltip(osiaStringsEn.scheduledStopping), findsOneWidget);
      expect(
        service.sent
            .where((f) => f['type'] == 'cancel_scheduled_occurrence')
            .single,
        {
          'type': 'cancel_scheduled_occurrence',
          'task_id': 'original',
          'occurrence_id': 'occ-1',
        },
      );
      expect(service.writes, isEmpty);
      service.emitConfig('revision-1', [_original]);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.stop_circle_outlined), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a paired phone displays canonical PC general settings', (
    tester,
  ) async {
    final service = _CronSocket([]);
    addTearDown(service.dispose);
    await tester.pumpWidget(
      OsiaTheme(
        palette: osiaPalette,
        child: OsiaL10n(
          strings: osiaStringsFr,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SystemSettingsSection(wsService: service),
              ),
            ),
          ),
        ),
      ),
    );
    final general = {
      'language': 'de',
      'ui_theme': 'amber',
      'show_capsule': true,
      'time_format': '12h',
      'desktop_general_available': true,
    };
    service.handleIncomingFrameForTest({'type': 'config', 'config': general});
    await tester.pump();
    expect(
      service.sent.where((f) => f['include_desktop_general'] == true),
      hasLength(1),
    );
    service.handleIncomingFrameForTest({
      'type': 'config',
      'config': {...general, 'desktop_autostart_enabled': false},
    });
    await tester.pump();
    expect(find.text('Deutsch'), findsOneWidget);
    expect(find.text('Amber'), findsOneWidget);
    expect(find.text(osiaStringsFr.settingEnabled), findsOneWidget);
    expect(find.text(osiaStringsFr.settingDisabled), findsOneWidget);
    expect(
      osiaStringsFr.scheduledInstructionUnavailable,
      contains('consigne de la tâche'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a stale toggle reloads the PC list and its revision', (
    tester,
  ) async {
    final service = await _openCron(tester);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(service.writes.single['expected_cron_jobs_revision'], 'revision-1');
    expect(service.writes.single['value'], [
      {..._original, 'enabled': false},
    ]);

    service.emitConfig('revision-2', [_original, _newOnPc], conflict: true);
    await tester.pumpAndSettle();
    expect(find.text(osiaStringsEn.cronJobsConflict), findsOneWidget);
    expect(find.text('Added on PC'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);

    await tester.tap(find.byType(Switch).first);
    expect(service.writes.last['expected_cron_jobs_revision'], 'revision-2');
    expect(service.writes.last['value'], [
      {..._original, 'enabled': false},
      _newOnPc,
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an open editor cannot save over a newer PC snapshot', (
    tester,
  ) async {
    final service = await _openCron(tester);
    await tester.tap(find.text('Original task'));
    await tester.pump();
    service.handleIncomingFrameForTest({
      'type': 'conversations_list',
      'conversations': [],
    });
    await tester.pumpAndSettle();

    service.emitConfig('revision-2', [_newOnPc]);
    await tester.pump();
    final save = find.text(osiaStringsEn.save);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(service.writes, isEmpty);
    expect(find.text('Added on PC'), findsOneWidget);
    expect(find.text(osiaStringsEn.cronJobsConflict), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('legacy PCs still receive the original scheduled-task frame', () {
    final service = _CronSocket([]);
    addTearDown(service.dispose);
    service.sendSetCronJobs([_original]);
    expect(service.writes.single, {
      'type': 'set_setting',
      'key': 'cron_jobs',
      'value': [_original],
    });
  });

  test('reconnect retries Stop only for the same still-running occurrence', () {
    final service = _CronSocket([], direct: false);
    addTearDown(service.dispose);
    final running = {..._original, 'active_occurrence_id': 'first'};
    int stops() => service.sent
        .where((f) => f['type'] == 'cancel_scheduled_occurrence')
        .length;
    expect(service.cancelScheduledOccurrence('original', 'first'), isTrue);
    service.emitConfig('revision-1', [running]);
    expect(stops(), 1);
    service.handleChannelDoneForTest();
    service.emitConfig('revision-1', [running]);
    service.emitConfig('revision-1', [running]);
    expect(stops(), 2);
    service.handleChannelDoneForTest();
    service.emitConfig('revision-1', [
      {..._original, 'active_occurrence_id': 'next'},
    ]);
    expect(stops(), 2);
    expect(service.sent.where((f) => f['occurrence_id'] == 'next'), isEmpty);
  });

  test('an unavailable revision does not bypass the PC revision guard', () {
    final service = _CronSocket([]);
    addTearDown(service.dispose);
    final config = ws.ConfigData.fromJson({'cron_jobs_revision': ''});
    service.sendSetCronJobs([
      _original,
    ], expectedRevision: config.cronJobsRevision);
    expect(service.writes.single['expected_cron_jobs_revision'], '');
  });
}
