import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../services/direct_update.dart';

typedef _Copy = ({
  String check,
  String latest,
  String offer,
  String update,
  String allow,
  String permission,
  String ready,
  String failed,
});

_Copy _copy(String code) => switch (code) {
  'fr' => (
    check: 'Rechercher une mise à jour',
    latest: 'OSIA est à jour.',
    offer:
        'Une mise à jour est disponible. Android vous demandera de confirmer son installation.',
    update: 'Mettre à jour',
    allow: 'Ouvrir les réglages',
    permission:
        'Dans les réglages Android, autorisez OSIA à installer cette mise à jour, puis revenez ici.',
    ready: 'Installer',
    failed:
        'Mise à jour impossible. Vérifiez la connexion et l’espace disponible.',
  ),
  'zh' => (
    check: '检查更新',
    latest: 'OSIA 已是最新版本。',
    offer: '发现新版本。Android 会请您确认安装。',
    update: '更新',
    allow: '打开设置',
    permission: '请在 Android 设置中允许 OSIA 安装更新，然后返回。',
    ready: '安装',
    failed: '无法更新。请检查网络和可用空间。',
  ),
  'ja' => (
    check: '更新を確認',
    latest: 'OSIA は最新版です。',
    offer: '更新があります。Android でインストールを確認してください。',
    update: '更新',
    allow: '設定を開く',
    permission: 'Android の設定で OSIA による更新のインストールを許可し、ここに戻ってください。',
    ready: 'インストール',
    failed: '更新できません。通信と空き容量をご確認ください。',
  ),
  'de' => (
    check: 'Nach Updates suchen',
    latest: 'OSIA ist aktuell.',
    offer:
        'Ein Update ist verfügbar. Android bittet dich, die Installation zu bestätigen.',
    update: 'Aktualisieren',
    allow: 'Einstellungen öffnen',
    permission:
        'Erlaube OSIA in den Android-Einstellungen, das Update zu installieren. Kehre dann hierher zurück.',
    ready: 'Installieren',
    failed: 'Update fehlgeschlagen. Prüfe Verbindung und Speicherplatz.',
  ),
  'es' => (
    check: 'Buscar actualizaciones',
    latest: 'OSIA está al día.',
    offer:
        'Hay una actualización disponible. Android te pedirá que confirmes la instalación.',
    update: 'Actualizar',
    allow: 'Abrir ajustes',
    permission:
        'Permite que OSIA instale esta actualización en los ajustes de Android y vuelve aquí.',
    ready: 'Instalar',
    failed:
        'No se pudo actualizar. Comprueba la conexión y el espacio disponible.',
  ),
  _ => (
    check: 'Check for updates',
    latest: 'OSIA is up to date.',
    offer:
        'An update is available. Android will ask you to confirm installation.',
    update: 'Update',
    allow: 'Open settings',
    permission:
        'Allow OSIA to install this update in Android settings, then come back here.',
    ready: 'Install',
    failed: 'Could not update. Check your connection and free space.',
  ),
};

bool _busy = false;
DateTime? _lastCheck;

Future<void> checkDirectUpdate(
  BuildContext context, {
  bool automatic = false,
}) async {
  if (!directApkUpdates || _busy) return;
  final now = DateTime.now();
  if (automatic &&
      _lastCheck != null &&
      now.difference(_lastCheck!) < const Duration(hours: 12)) {
    return;
  }
  _busy = true;
  try {
    final release = await DirectUpdateService().check();
    if (!context.mounted ||
        (automatic &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed)) {
      return;
    }
    _lastCheck = now;
    if (release == null) {
      if (!automatic) {
        _notice(context, _copy(OsiaL10n.of(context).languageCode).latest);
      }
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DirectUpdateDialog(release: release),
    );
  } catch (_) {
    if (context.mounted && !automatic) {
      _notice(context, _copy(OsiaL10n.of(context).languageCode).failed);
    }
  } finally {
    _busy = false;
  }
}

void _notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class DirectUpdateButton extends StatefulWidget {
  const DirectUpdateButton({super.key});
  @override
  State<DirectUpdateButton> createState() => _DirectUpdateButtonState();
}

class _DirectUpdateButtonState extends State<DirectUpdateButton> {
  bool _checking = false;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _checking
        ? null
        : () async {
            setState(() => _checking = true);
            await checkDirectUpdate(context);
            if (mounted) setState(() => _checking = false);
          },
    icon: _checking
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.system_update_alt_rounded),
    label: Text(_copy(OsiaL10n.of(context).languageCode).check),
  );
}

enum _Stage { offer, downloading, permission, ready, installing, failure }

class DirectUpdateDialog extends StatefulWidget {
  final DirectRelease release;
  final DirectUpdateService? service;
  const DirectUpdateDialog({super.key, required this.release, this.service});
  @override
  State<DirectUpdateDialog> createState() => _DirectUpdateDialogState();
}

class _DirectUpdateDialogState extends State<DirectUpdateDialog> {
  late final _updates = widget.service ?? DirectUpdateService();
  _Stage _stage = _Stage.offer;
  double _progress = 0;
  bool _cancelled = false;
  bool _waiting = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_waiting && _stage == _Stage.permission) {
          _waiting = false;
          unawaited(_install());
        }
      },
    );
  }

  @override
  void dispose() {
    _cancelled = true;
    _lifecycle.dispose();
    _updates.cancel();
    super.dispose();
  }

  Future<void> _install() async {
    if (!mounted || _cancelled) return;
    setState(() => _stage = _Stage.installing);
    try {
      final allowed = await _updates.canInstall();
      if (!mounted || _cancelled) return;
      if (!allowed) {
        setState(() => _stage = _Stage.permission);
        return;
      }
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        setState(() => _stage = _Stage.ready);
        return;
      }
      await _updates.install(widget.release);
      if (mounted && !_cancelled) Navigator.of(context).pop();
    } catch (_) {
      if (mounted && !_cancelled) setState(() => _stage = _Stage.failure);
    }
  }

  Future<void> _advance() async {
    try {
      if (_stage == _Stage.permission) {
        _waiting = true;
        await _updates.openSettings();
        return;
      }
      if (_stage != _Stage.ready) {
        setState(() {
          _progress = 0;
          _stage = _Stage.downloading;
        });
        await _updates.download(widget.release, (fraction) {
          if (mounted &&
              !_cancelled &&
              (fraction - _progress >= 0.01 || fraction == 1)) {
            setState(() => _progress = fraction);
          }
        });
      }
      await _install();
    } catch (_) {
      _waiting = false;
      if (mounted && !_cancelled) setState(() => _stage = _Stage.failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = OsiaL10n.of(context);
    final labels = _copy(strings.languageCode);
    final downloading = _stage == _Stage.downloading;
    final installing = _stage == _Stage.installing;
    return PopScope(
      canPop: !installing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _cancelled = true;
          _updates.cancel();
        }
      },
      child: AlertDialog(
        title: Text('OSIA ${widget.release.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (downloading || installing) ...[
              LinearProgressIndicator(
                value: installing || _progress == 1 ? null : _progress,
              ),
              if (downloading) Text('${(_progress * 100).floor()} %'),
            ] else
              Text(switch (_stage) {
                _Stage.permission => labels.permission,
                _Stage.failure => labels.failed,
                _ => labels.offer,
              }),
          ],
        ),
        actions: [
          if (!installing)
            TextButton(
              onPressed: () {
                _cancelled = true;
                _updates.cancel();
                Navigator.of(context).pop();
              },
              child: Text(strings.cancel),
            ),
          if (!installing && !downloading)
            FilledButton(
              onPressed: _advance,
              child: Text(switch (_stage) {
                _Stage.permission => labels.allow,
                _Stage.failure => strings.retry,
                _Stage.ready => labels.ready,
                _ =>
                  '${labels.update} (${(widget.release.bytes / 1048576).ceil()} MB)',
              }),
            ),
        ],
      ),
    );
  }
}
