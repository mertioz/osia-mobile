import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

const directApkUpdates = bool.fromEnvironment('osia_direct_apk');
const _channel = MethodChannel('space.osia.app/direct_update');
const _signer =
    '4b6b58ed64aa30daca063a70f0f18139baf505e6ccd5707d25a7c225a8918d40';

class DirectRelease {
  final String version;
  final int code;
  final int bytes;
  final String digest;

  const DirectRelease._(this.version, this.code, this.bytes, this.digest);

  Uri get uri => Uri.https(
    'download.osia.space',
    '/android/$version/$code/OSIA-Mobile.apk',
  );

  static DirectRelease? fromManifest(
    Object? data, {
    required int installedCode,
    required int sdk,
  }) {
    if (data is! Map ||
        data['schemaVersion'] != 1 ||
        data['artifacts'] is! Map) {
      throw const FormatException('Unknown release manifest');
    }
    final row = data['artifacts']['android'];
    if (row is! Map || row['available'] != true) return null;
    final code = row['versionCode'];
    final name = row['version'];
    final bytes = row['sizeBytes'];
    final hash = row['sha256'];
    final minSdk = row['minimumAndroidApi'];
    if (row['distributionChannel'] != 'Direct APK' ||
        row['signed'] != true ||
        row['signingIdentity'] != _signer ||
        code is! int ||
        code <= 0 ||
        code > 2100000000 ||
        name is! String ||
        !RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(name) ||
        bytes is! int ||
        bytes < 1 ||
        bytes > 512 * 1024 * 1024 ||
        hash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
        minSdk is! int ||
        minSdk < 1) {
      throw const FormatException('Invalid Android release');
    }
    final candidate = DirectRelease._(name, code, bytes, hash);
    if (row['url'] != candidate.uri.toString()) {
      throw const FormatException('Unexpected APK location');
    }
    return code > installedCode && sdk >= minSdk ? candidate : null;
  }

  Future<bool> matches(File file) async {
    return await file.exists() &&
        await file.length() == bytes &&
        (await sha256.bind(file.openRead()).first).toString() == digest;
  }

  Future<File> receive(
    Stream<List<int>> data,
    Directory directory,
    void Function(double) progress,
  ) async {
    final ready = await Directory(
      '${directory.path}/ready',
    ).create(recursive: true);
    final incoming = await directory.createTemp('transfer-');
    final part = File('${incoming.path}/incoming.part');
    final target = File('${ready.path}/OSIA-Mobile.apk');
    var count = 0;
    try {
      final sink = await part.open(mode: FileMode.writeOnly);
      try {
        await for (final chunk in data) {
          count += chunk.length;
          if (count > bytes) throw const FormatException('APK too large');
          await sink.writeFrom(chunk);
          progress(count / bytes);
        }
      } finally {
        await sink.close();
      }
      if (!await matches(part)) throw const FormatException('APK mismatch');
      return await part.rename(target.path);
    } finally {
      await incoming.delete(recursive: true);
    }
  }
}

/// Explicitly scoped to the website edition. No pairing or credentials are used.
class DirectUpdateService {
  HttpClient? _transfer;
  bool _cancelled = false;

  Future<HttpClientResponse> _get(HttpClient client, Uri url) async {
    client.connectionTimeout = const Duration(seconds: 10);
    final request = await client
        .getUrl(url)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw const HttpException('Update unavailable');
    }
    return response;
  }

  Future<DirectRelease?> check() async {
    if (!directApkUpdates || !Platform.isAndroid) return null;
    final info = await PackageInfo.fromPlatform();
    final sdk = await _channel.invokeMethod<int>('sdk');
    if (info.packageName != 'space.osia.app' || sdk == null) {
      throw const FormatException('Unexpected build');
    }
    final client = HttpClient();
    try {
      final response = await _get(
        client,
        Uri.https('osia.space', '/release-manifest.json'),
      );
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        if (data.length + chunk.length > 1024 * 1024) {
          throw const FormatException('Manifest too large');
        }
        data.add(chunk);
      }
      return DirectRelease.fromManifest(
        jsonDecode(utf8.decode(data.takeBytes())),
        installedCode: int.parse(info.buildNumber),
        sdk: sdk,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> download(
    DirectRelease update,
    void Function(double) progress,
  ) async {
    if (!directApkUpdates || !Platform.isAndroid) {
      throw StateError('Wrong channel');
    }
    final cache = await getTemporaryDirectory();
    final directory = Directory('${cache.path}/osia-updates');
    final target = File('${directory.path}/ready/OSIA-Mobile.apk');
    if (await update.matches(target)) return;
    if (_cancelled) throw StateError('Cancelled');
    final client = _transfer = HttpClient();
    try {
      final response = await _get(client, update.uri);
      if (response.contentLength >= 0 &&
          response.contentLength != update.bytes) {
        throw const FormatException('Incorrect download size');
      }
      await update.receive(
        response.timeout(const Duration(seconds: 30)),
        directory,
        progress,
      );
    } finally {
      client.close(force: true);
      _transfer = null;
    }
  }

  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('permission') == true;
  Future<void> openSettings() => _channel.invokeMethod<void>('settings');
  Future<void> install(DirectRelease update) => _channel.invokeMethod<void>(
    'install',
    {'version': update.version, 'code': update.code},
  );

  void cancel() {
    _cancelled = true;
    _transfer?.close(force: true);
  }
}
