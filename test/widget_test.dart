import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:osia_mobile/main.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/services/storage_service.dart';
import 'package:osia_mobile/screens/connection_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  Future<void> startApp(WidgetTester tester) async {
    await tester.pumpWidget(const OsiaApp());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  for (final deviceLanguage in [...osiaSupportedLanguages, 'it']) {
    testWidgets(
      'fresh app stays English on a $deviceLanguage device and restart',
      (tester) async {
        tester.platformDispatcher.localeTestValue = Locale(deviceLanguage);
        addTearDown(tester.platformDispatcher.clearLocaleTestValue);
        await startApp(tester);
        expect(find.text(osiaStringsEn.enterYourToken), findsOneWidget);
        expect(find.byType(ConnectionScreen), findsOneWidget);
        expect(find.byKey(const Key('onboarding-screen')), findsNothing);
        // A default is not saved as though the user explicitly chose it.
        expect(await StorageService().getLanguageCode(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await startApp(tester);
        expect(find.byType(ConnectionScreen), findsOneWidget);
        expect(find.text(osiaStringsEn.enterYourToken), findsOneWidget);
        expect(await StorageService().getLanguageCode(), isNull);
      },
    );
  }

  for (final language in osiaSupportedLanguages) {
    testWidgets('$language preference survives bootstrap and restart', (
      tester,
    ) async {
      final storage = StorageService();
      await storage.setLanguageCode(language);
      tester.platformDispatcher.localeTestValue = Locale(
        language == 'fr' ? 'ja' : 'fr',
      );
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await startApp(tester);
      expect(
        find.text(osiaStringsForCode(language).enterYourToken),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await startApp(tester);
      expect(find.byType(ConnectionScreen), findsOneWidget);
      expect(
        find.text(osiaStringsForCode(language).enterYourToken),
        findsOneWidget,
      );
      expect(await storage.getLanguageCode(), language);
    });

    testWidgets('$language existing user keeps language when connecting', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({'osia_language': language});
      await startApp(tester);
      expect(find.byType(ConnectionScreen), findsOneWidget);
      expect(
        find.text(osiaStringsForCode(language).enterYourToken),
        findsOneWidget,
      );
      expect(await StorageService().getLanguageCode(), language);
    });
  }
}
