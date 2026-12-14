import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/screens/memory_screen.dart';
import 'package:osia_mobile/screens/settings_screen.dart';
import 'package:osia_mobile/services/storage_service.dart';
import 'package:osia_mobile/services/transport_coordinator.dart';
import 'package:osia_mobile/services/websocket_service.dart' as ws;
import 'package:osia_mobile/theme.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _Paired extends ws.WebSocketService {
  _Paired(List<Map<String, dynamic>> frames)
    : super(
        ip: '127.0.0.1',
        token: 'test-only',
        autoReconnect: false,
        sendFrameForTest: (frame) {
          frames.add(frame);
          return true;
        },
      );

  @override
  Future<void> ensureConnected({
    String reason = 'unspecified',
    bool forceReconnect = false,
  }) async {}

  void update(int count, {int revision = 1}) {
    final stamp = DateTime.utc(2026, 12, 14, 9, 38, revision).toIso8601String();
    handleIncomingFrameForTest({
      'type': 'memory_updated',
      'memory': {
        'updated_at': stamp,
        'schema_version': 1,
        'entries': [
          for (var i = 0; i < count; i++)
            {
              'id': 'mem_test_$i',
              'key': 'notes$i',
              'type': i == 0 ? 'workflow' : 'preference',
              'category': 'user',
              'device': {'origin': 'pc', 'platform': 'win32'},
              'tags': ['tag-$i'],
              'source': 'explicit_user',
              'title': i == 0 ? 'Compte rendu de réunion' : 'Préférence $i',
              'value': i == 0
                  ? {
                      'kind': 'steps',
                      'data': [
                        'Noter les décisions',
                        'Lister les actions à suivre',
                      ],
                    }
                  : {
                      'kind': 'text',
                      'data': 'Utiliser un ton clair et direct.',
                    },
              'updated_at': DateTime.utc(
                2026,
                12,
                14 - i,
                9,
                38,
              ).toIso8601String(),
            },
        ],
      },
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Paired service;
  late List<Map<String, dynamic>> frames;
  const capture = Key('memory-capture');

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await (FontLoader('MemoryInter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-Bold.ttf')))
        .load();
    var cache = File(Platform.resolvedExecutable).parent;
    while (cache.path.split(Platform.pathSeparator).last != 'cache' &&
        cache.parent.path != cache.path) {
      cache = cache.parent;
    }
    final icons = File(
      '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(ByteData.sublistView(await icons.readAsBytes())),
        ))
        .load();
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'OSIA',
      packageName: 'space.osia.app',
      version: '0.9.60',
      buildNumber: '38',
      buildSignature: 'test',
    );
    frames = [];
    service = _Paired(frames)
      ..markDirectTransportConnectedForTest(ApplicationTransportKind.lan);
    addTearDown(service.dispose);
  });

  Future<void> show(
    WidgetTester tester, {
    String language = 'fr',
    bool fromSettings = false,
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final strings = osiaStringsForCode(language);
    final lang = LanguageController(initial: strings);
    final controller = ThemeController();
    addTearDown(controller.dispose);
    addTearDown(lang.dispose);
    final theme = buildOsiaTheme();
    await tester.pumpWidget(
      OsiaTheme(
        palette: osiaPalette,
        child: OsiaL10n(
          strings: strings,
          child: RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'MemoryInter'),
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: fromSettings
                  ? SettingsScreen(
                      storage: StorageService(),
                      themeController: controller,
                      languageController: lang,
                      wsService: service,
                    )
                  : MemoryScreen(wsService: service),
            ),
          ),
        ),
      ),
    );
    if (fromSettings) {
      await tester.pump(const Duration(milliseconds: 350));
      final tile = find.byIcon(Icons.psychology_alt_rounded);
      await tester.ensureVisible(tile);
      await tester.pump();
      await tester.tap(tile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }
    expect(find.byType(MemoryScreen), findsOneWidget);
  }

  Future<void> picture(WidgetTester tester, String name) async {
    final folder = Platform.environment['OSIA_MEMORY_CAPTURE_DIR'];
    if (folder == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(capture),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$folder/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'Settings opens the PC projection and searches beyond visible cards',
    (tester) async {
      await show(tester, fromSettings: true);
      expect(find.text(osiaStringsForCode('fr').noMemoriesYet), findsNothing);
      expect(frames.where((f) => f['type'] == 'get_memory'), hasLength(1));
      service.update(1000);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.edit_rounded).evaluate().length, lessThan(18));
      expect(find.textContaining('Noter les décisions'), findsOneWidget);
      await picture(tester, 'mobile-list');
      await tester.enterText(find.byType(TextField), 'tag-999');
      await tester.pump();
      expect(find.text('Préférence 999'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.delete_sweep_rounded),
            )
            .onPressed,
        isNull,
      );
      await picture(tester, 'mobile-search');
      service.disconnect();
      await tester.pumpAndSettle();
      expect(find.text('Préférence 999'), findsNothing);
      expect(
        find.text(osiaStringsForCode('fr').connectedRequired),
        findsOneWidget,
      );
      service.markDirectTransportConnectedForTest(
        ApplicationTransportKind.webrtc,
      );
      await tester.pump();
      expect(frames.where((f) => f['type'] == 'get_memory'), hasLength(2));
      service.update(1);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a workflow title edit preserves structured steps and waits for its own receipt',
    (tester) async {
      await show(tester);
      service.update(1);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_rounded));
      await tester.pumpAndSettle();
      final strings = osiaStringsForCode('fr');
      await picture(tester, 'mobile-edit');
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, 'Nouvelle procédure');
      await tester.tap(find.text(strings.save));
      await tester.pump();
      final write = frames.last;
      expect(write['type'], 'upsert_memory');
      expect(write['expected_updated_at'], '2026-12-14T09:38:00.000Z');
      expect(write['entry']['value']['data'], [
        'Noter les décisions',
        'Lister les actions à suivre',
      ]);
      expect(write['entry']['device']['origin'], 'pc');
      expect(write['entry']['tags'], ['tag-0']);
      service.update(2, revision: 2);
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(strings.memorySaved), findsNothing);
      service.handleIncomingFrameForTest({
        'type': 'memory_error',
        'code': 'secret_rejected',
        'operation': 'upsert_memory',
        'memory_write_id': write['memory_write_id'],
      });
      await tester.pumpAndSettle();
      expect(find.text('Nouvelle procédure'), findsOneWidget);
      expect(find.text(strings.memoryLabel('secret')), findsOneWidget);
      await tester.tap(find.text(strings.save));
      await tester.pump();
      service.handleIncomingFrameForTest({
        'type': 'memory_write_result',
        'operation': 'upsert_memory',
        'memory_write_id': frames.last['memory_write_id'],
        'ok': true,
      });
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(strings.memorySaved), findsOneWidget);
    },
  );

  testWidgets(
    'delete requires the displayed version and never reports success after disconnect',
    (tester) async {
      await show(tester);
      service.update(1);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_outline_rounded));
      await tester.pumpAndSettle();
      expect(frames.last['type'], 'get_memory');
      final strings = osiaStringsForCode('fr');
      await tester.tap(find.text(strings.delete));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(frames.where((f) => f['type'] == 'delete_memory'), hasLength(1));
      service.disconnect();
      await tester.pumpAndSettle();
      expect(find.text(strings.memoryDeleted), findsNothing);
      expect(find.text(strings.memoryLabel('unconfirmed')), findsOneWidget);
    },
  );

  for (final language in osiaSupportedLanguages) {
    testWidgets('small screen and larger type in $language', (tester) async {
      await show(
        tester,
        language: language,
        size: const Size(320, 568),
        scale: 1.35,
      );
      service.update(8);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.edit_rounded).first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (language == 'de') await picture(tester, 'mobile-compact');
    });
  }
}
