import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osia_mobile/l10n.dart';
import 'package:osia_mobile/services/direct_update.dart';
import 'package:osia_mobile/widgets/direct_update_dialog.dart';

final data = utf8.encode('verified bytes');
final fixture = {
  'available': true,
  'version': '0.9.61',
  'versionCode': 39,
  'signed': true,
  'signingIdentity':
      '4b6b58ed64aa30daca063a70f0f18139baf505e6ccd5707d25a7c225a8918d40',
  'distributionChannel': 'Direct APK',
  'url': 'https://download.osia.space/android/0.9.61/39/OSIA-Mobile.apk',
  'sizeBytes': data.length,
  'minimumAndroidApi': 24,
  'sha256': sha256.convert(data).toString(),
};

DirectRelease? offer([Map<String, Object?> patch = const {}]) =>
    DirectRelease.fromManifest(
      {
        'schemaVersion': 1,
        'artifacts': {
          'android': {...fixture, ...patch},
        },
      },
      installedCode: 38,
      sdk: 36,
    );

class _Update extends DirectUpdateService {
  bool allowed = false;
  int installs = 0;
  int downloads = 0;
  int settings = 0;
  final barrier = Completer<void>();
  @override
  Future<void> download(
    DirectRelease update,
    void Function(double) progress,
  ) async {
    downloads++;
    progress(.5);
    await barrier.future;
  }

  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openSettings() async {
    settings++;
  }

  @override
  Future<void> install(DirectRelease update) async {
    installs++;
  }
}

Future<void> _show(WidgetTester tester, _Update service) async {
  await tester.pumpWidget(
    OsiaL10n(
      strings: osiaStringsForCode('fr'),
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    DirectUpdateDialog(release: offer()!, service: service),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  test('only newer direct APKs from the same signed channel are eligible', () {
    expect(offer()!.code, 39);
    expect(offer({'available': false}), isNull);
    expect(offer({'minimumAndroidApi': 37}), isNull);
    for (final code in [37, 38]) {
      expect(
        offer({
          'versionCode': code,
          'url':
              'https://download.osia.space/android/0.9.61/$code/OSIA-Mobile.apk',
        }),
        isNull,
      );
    }
    for (final failure in [
      {'signed': false},
      {'signingIdentity': 'other'},
      {'sizeBytes': -1},
      {'sizeBytes': 999999999},
      {'version': '../bad'},
      {'sha256': 'bad'},
      {'versionCode': '39'},
      {'distributionChannel': 'Google Play'},
      {
        'url':
            'https://download.osia.space.attacker.invalid/android/0.9.61/39/OSIA-Mobile.apk',
      },
      {'url': 'https://download.osia.space/android/0.9.61/38/OSIA-Mobile.apk'},
    ]) {
      expect(() => offer(failure), throwsFormatException);
    }
  });

  test(
    'streamed download validates length and digest and never exposes partial files',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'osia-direct-test',
      );
      addTearDown(() => directory.delete(recursive: true));
      final release = offer()!;
      final progress = <double>[];
      final file = await release.receive(
        Stream.fromIterable([data.sublist(0, 3), data.sublist(3)]),
        directory,
        progress.add,
      );
      expect(progress.last, 1);
      expect(await release.matches(file), isTrue);
      for (final corrupt in [
        data.sublist(1),
        [...data, 1],
        [0, ...data.sublist(1)],
      ]) {
        await expectLater(
          release.receive(Stream.value(corrupt), directory, (_) {}),
          throwsFormatException,
        );
        expect(await file.readAsBytes(), data);
        expect(
          directory.listSync().map(
            (entry) => entry.uri.pathSegments.where((p) => p.isNotEmpty).last,
          ),
          ['ready'],
        );
      }
    },
  );

  testWidgets(
    'a declined offer or cancelled transfer never opens the installer',
    (tester) async {
      final service = _Update();
      await _show(tester, service);
      expect(service.downloads, 0);
      await tester.tap(find.textContaining('Mettre à jour'));
      await tester.pump();
      expect(find.text('50 %'), findsOneWidget);
      await tester.tap(find.text(osiaStringsForCode('fr').cancel));
      service.barrier.complete();
      await tester.pumpAndSettle();
      expect(service.installs, 0);
    },
  );

  testWidgets(
    'Android authorization returns to the verified update without another transfer',
    (tester) async {
      final service = _Update();
      await _show(tester, service);
      service.barrier.complete();
      await tester.tap(find.textContaining('Mettre à jour'));
      await tester.pumpAndSettle();
      expect(service.installs, 0);
      await tester.tap(find.text('Ouvrir les réglages'));
      await tester.pump();
      expect(service.settings, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      service.allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(service.installs, 1);
      expect(service.downloads, 1);
      expect(find.byType(DirectUpdateDialog), findsNothing);
    },
  );
}
