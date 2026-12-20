import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/services/storage_service.dart';

import '../test/widget_test.dart' as startup;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Android debug uses space.osia.app.test. The native storage probe uses its
  // own preference namespace; UI tests never open the production app's store.
  testWidgets('native secure storage retains every selected language', (
    tester,
  ) async {
    const native = FlutterSecureStorage(
      aOptions: AndroidOptions(
        sharedPreferencesName: 'osia_onboarding_validation',
        preferencesKeyPrefix: 'onboarding_validation_',
      ),
      iOptions: IOSOptions(accountName: 'osia_onboarding_validation'),
    );
    final storage = StorageService(storage: native);
    final original = await storage.getLanguageCode();
    try {
      for (final language in osiaSupportedLanguages) {
        await storage.setLanguageCode(language);
        final restored = StorageService(storage: native);
        expect(await restored.getLanguageCode(), language);
      }
    } finally {
      if (original == null) {
        await native.delete(key: 'osia_language');
      } else {
        await storage.setLanguageCode(original);
      }
    }
  });

  // Rendering, font fallback, input and OS safe areas run on the real device.
  group('app startup and preference projection', startup.main);
}
