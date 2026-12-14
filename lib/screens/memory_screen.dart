import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../services/websocket_service.dart' as ws;
import '../theme.dart';

const List<String> _memoryTypes = [
  'route',
  'preference',
  'fact',
  'workflow',
  'contact',
  'shortcut',
];

const List<String> _memoryCategories = [
  'app',
  'site',
  'deep_link',
  'folder',
  'file',
  'game',
  'user',
  'workflow',
  'contact',
  'other',
];

const List<String> _valueKinds = [
  'path',
  'url',
  'uri',
  'steam_appid',
  'text',
  'steps',
];

String _writeError(OsiaStrings strings, ws.MemoryWriteResult result) =>
    switch (result) {
      ws.MemoryWriteResult.notSent => strings.cronNotSent,
      ws.MemoryWriteResult.unconfirmed => strings.memoryLabel('unconfirmed'),
      ws.MemoryWriteResult.conflict => strings.memoryLabel('conflict'),
      ws.MemoryWriteResult.secretRejected => strings.memoryLabel('secret'),
      ws.MemoryWriteResult.invalid => strings.memoryLabel('invalid'),
      ws.MemoryWriteResult.failed => strings.memoryError,
      ws.MemoryWriteResult.confirmed => '',
    };

DateTime? _entryDate(ws.MemoryEntryData entry) {
  final used = entry.lastUsedAt;
  final edited = entry.updatedAt ?? entry.createdAt;
  return used != null && (edited == null || used.isAfter(edited))
      ? used
      : edited;
}

class MemoryScreen extends StatefulWidget {
  final ws.WebSocketService wsService;

  const MemoryScreen({super.key, required this.wsService});

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  ws.MemorySnapshot? _snapshot;
  ws.ConnectionState _connState = ws.ConnectionState.disconnected;
  StreamSubscription? _memorySub;
  StreamSubscription? _memoryErrorSub;
  StreamSubscription? _connSub;
  StreamSubscription<ws.ConfigData>? _configSub;
  bool _clock12h = false;
  final _search = TextEditingController();
  List<ws.MemoryEntryData> _entries = const [];
  List<ws.MemoryEntryData> _matches = const [];
  bool _busy = false;
  bool _loading = false;
  bool _loadFailed = false;
  Timer? _loadTimer;

  bool get _connected => _connState == ws.ConnectionState.connected;
  bool get _canChange =>
      _connected && !_busy && !_loadFailed && _snapshot != null;

  @override
  void initState() {
    super.initState();
    _connState = widget.wsService.state;
    _applySnapshot(widget.wsService.memorySnapshot);
    _configSub = widget.wsService.configStream.listen((data) {
      final clock = data.settings['time_format'];
      if (mounted && clock != null && _clock12h != (clock == '12h')) {
        setState(() => _clock12h = clock == '12h');
      }
    });
    _memorySub = widget.wsService.memoryStream.listen((snapshot) {
      if (!mounted ||
          !_connected ||
          snapshot != widget.wsService.memorySnapshot) {
        return;
      }
      setState(() => _applySnapshot(snapshot));
    });
    _memoryErrorSub = widget.wsService.memoryErrorStream.listen((_) {
      if (mounted && _connected) _failLoad();
    });
    _connSub = widget.wsService.connectionStream.listen((state) {
      if (!mounted) return;
      final wasConnected = _connected;
      setState(() {
        _connState = state;
        if (!_connected) {
          _clock12h = false;
          _applySnapshot(null);
        }
      });
      if (!wasConnected && _connected) _refresh();
    });
    if (_connected) {
      _refresh();
    } else {
      unawaited(widget.wsService.ensureConnected(reason: 'memory_open'));
    }
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _memorySub?.cancel();
    _memoryErrorSub?.cancel();
    _connSub?.cancel();
    _configSub?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _applySnapshot(ws.MemorySnapshot? snapshot) {
    _loadTimer?.cancel();
    _loading = false;
    _loadFailed = false;
    _snapshot = snapshot;
    _entries = [...?snapshot?.entries]
      ..sort((a, b) {
        final aTime = _entryDate(a)?.microsecondsSinceEpoch ?? 0;
        final bTime = _entryDate(b)?.microsecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });
    _filter();
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    _matches = query.isEmpty
        ? _entries
        : _entries
              .where(
                (entry) =>
                    entry.title.toLowerCase().contains(query) ||
                    entry.key.toLowerCase().contains(query) ||
                    entry.tags.any(
                      (tag) => tag.toLowerCase().contains(query),
                    ) ||
                    (entry.valueData?.toString() ?? '').toLowerCase().contains(
                      query,
                    ),
              )
              .toList(growable: false);
  }

  void _failLoad() {
    _loadTimer?.cancel();
    setState(() {
      _loading = false;
      _loadFailed = true;
    });
  }

  void _refresh() {
    if (!_connected || _loading) return;
    if (!widget.wsService.requestMemory()) {
      _failLoad();
      return;
    }
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 15), _failLoad);
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit({ws.MemoryEntryData? entry}) async {
    if (!_canChange) return;
    final service = widget.wsService;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _MemoryEditDialog(
        entry: entry,
        onSave: (value) async {
          if (!mounted || widget.wsService != service || !_canChange) {
            return ws.MemoryWriteResult.notSent;
          }
          final result = await service.upsertMemory(
            value,
            expectedUpdatedAt: entry?.updatedAt,
          );
          if (mounted &&
              (result == ws.MemoryWriteResult.conflict ||
                  result == ws.MemoryWriteResult.unconfirmed)) {
            _refresh();
          }
          return result;
        },
      ),
    );
    if (!mounted || saved != true) return;
    _snack(OsiaL10n.of(context).memorySaved);
  }

  Future<void> _delete([ws.MemoryEntryData? entry]) async {
    if (!_canChange || _entries.isEmpty || entry?.id.isEmpty == true) return;
    final all = entry == null;
    if (all && _search.text.trim().isNotEmpty) return;
    final revision = all ? _snapshot?.updatedAt : entry.updatedAt;
    final service = widget.wsService;
    final strings = OsiaL10n.of(context);
    final palette = OsiaTheme.of(context);
    final action = all ? strings.clearAll : strings.delete;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          all ? action : entry.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: Text(
          all ? strings.memoryClearConfirm : strings.memoryLabel('delete_one'),
          style: TextStyle(color: palette.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(strings.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action, style: TextStyle(color: palette.error)),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!_canChange || service != widget.wsService) {
      _snack(strings.cronNotSent);
      return;
    }
    setState(() => _busy = true);
    final result = await (all
        ? service.clearMemory(expectedUpdatedAt: revision)
        : service.deleteMemory(entry.id, expectedUpdatedAt: revision));
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == ws.MemoryWriteResult.confirmed) {
      _snack(all ? strings.memoryCleared : strings.memoryDeleted);
    } else {
      _snack(_writeError(strings, result));
      if (result == ws.MemoryWriteResult.conflict ||
          result == ws.MemoryWriteResult.unconfirmed) {
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    final strings = OsiaL10n.of(context);
    final filtered = _search.text.trim().isNotEmpty;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          strings.localMemories,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: palette.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        if (!_connected)
          _InfoBand(text: strings.connectedRequired, palette: palette)
        else if (_loadFailed) ...[
          _InfoBand(text: strings.memoryLabel('load_failed'), palette: palette),
          TextButton(onPressed: _refresh, child: Text(strings.retry)),
        ] else if (_loading || _busy) ...[
          LinearProgressIndicator(
            semanticsLabel: _busy ? strings.cronSaving : strings.loading,
            color: palette.accent,
            backgroundColor: palette.surfaceElevated,
          ),
          const SizedBox(height: 12),
        ],
        if (_entries.isNotEmpty) ...[
          TextField(
            controller: _search,
            onChanged: (_) => setState(_filter),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: strings.memoryLabel('search'),
              hintMaxLines: 1,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).clearButtonTooltip,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _search.clear();
                        setState(_filter);
                      },
                    ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (_snapshot != null && _entries.isEmpty && !_loadFailed)
          _EmptyMemoryState(
            enabled: _canChange,
            onAdd: () => _edit(),
            palette: palette,
            strings: strings,
          )
        else if (_entries.isNotEmpty && _matches.isEmpty)
          _InfoBand(text: strings.memoryLabel('no_match'), palette: palette),
      ],
    );
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: Text(
          strings.memoryTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: palette.background,
        iconTheme: IconThemeData(color: palette.accent),
        actions: [
          IconButton(
            tooltip: strings.refresh,
            onPressed: _connected && !_loading && !_busy ? _refresh : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: strings.add,
            onPressed: _canChange ? () => _edit() : null,
            icon: const Icon(Icons.add_rounded),
          ),
          IconButton(
            tooltip: strings.clearAll,
            onPressed: _canChange && !filtered && _entries.isNotEmpty
                ? () => _delete()
                : null,
            icon: const Icon(Icons.delete_sweep_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          itemCount: 1 + _matches.length,
          itemBuilder: (context, index) {
            if (index == 0) return header;
            final entry = _matches[index - 1];
            return Padding(
              key: ValueKey(entry.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _MemoryEntryCard(
                entry: entry,
                clock12h: _clock12h,
                enabled: _canChange,
                onEdit: () => _edit(entry: entry),
                onDelete: () => _delete(entry),
                palette: palette,
                strings: strings,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MemoryEntryCard extends StatelessWidget {
  final ws.MemoryEntryData entry;
  final bool clock12h;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final OsiaPalette palette;
  final OsiaStrings strings;

  const _MemoryEntryCard({
    required this.entry,
    required this.clock12h,
    required this.enabled,
    required this.onEdit,
    required this.onDelete,
    required this.palette,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final date = _entryDate(entry);
    final meta = [
      if (entry.type.isNotEmpty) strings.memoryLabel(entry.type),
      if (date != null) _formatDate(context, date, clock12h),
      if (entry.expiresAt?.isBefore(DateTime.now()) == true)
        strings.memoryLabel('expired'),
    ].join('  ·  ');

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border, width: 0.6),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title.isEmpty ? entry.key : entry.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    meta,
                    style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  _previewValue(entry),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: palette.textPrimary.withValues(alpha: 0.86),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            children: [
              IconButton(
                tooltip: '${strings.edit} · ${entry.title}',
                onPressed: enabled ? onEdit : null,
                icon: Icon(Icons.edit_rounded, color: palette.accent, size: 19),
              ),
              IconButton(
                tooltip: '${strings.delete} · ${entry.title}',
                onPressed: enabled ? onDelete : null,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: palette.error,
                  size: 19,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyMemoryState extends StatelessWidget {
  final bool enabled;
  final VoidCallback onAdd;
  final OsiaPalette palette;
  final OsiaStrings strings;

  const _EmptyMemoryState({
    required this.enabled,
    required this.onAdd,
    required this.palette,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border, width: 0.6),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.psychology_alt_rounded, color: palette.accent, size: 24),
          const SizedBox(height: 12),
          Text(
            strings.noMemoriesYet,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: enabled ? onAdd : null,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(strings.add),
          ),
        ],
      ),
    );
  }
}

class _InfoBand extends StatelessWidget {
  final String text;
  final OsiaPalette palette;

  const _InfoBand({required this.text, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border, width: 0.6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, color: palette.textMuted),
      ),
    );
  }
}

class _MemoryEditDialog extends StatefulWidget {
  final ws.MemoryEntryData? entry;

  final Future<ws.MemoryWriteResult> Function(Map<String, dynamic>) onSave;

  const _MemoryEditDialog({required this.onSave, this.entry});

  @override
  State<_MemoryEditDialog> createState() => _MemoryEditDialogState();
}

class _MemoryEditDialogState extends State<_MemoryEditDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _valueCtrl;
  late String _type;
  late String _category;
  late String _kind;
  String? _error;
  late final String _initialValue;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _titleCtrl = TextEditingController(text: entry?.title ?? '');
    _keyCtrl = TextEditingController(text: entry?.key ?? '');
    final data = entry?.valueData;
    _initialValue =
        entry?.valueKind == 'steps' &&
            data is List &&
            data.every((item) => item is String && !item.contains('\n'))
        ? data.join('\n')
        : data is Map || data is List
        ? const JsonEncoder.withIndent('  ').convert(data)
        : data?.toString() ?? '';
    _valueCtrl = TextEditingController(text: _initialValue);
    _type = _memoryTypes.contains(entry?.type) ? entry!.type : 'fact';
    _category = _memoryCategories.contains(entry?.category)
        ? entry!.category
        : 'user';
    _kind = _valueKinds.contains(entry?.valueKind) ? entry!.valueKind : 'text';
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  Object? _editedValue() {
    final entry = widget.entry;
    final raw = _valueCtrl.text;
    if (entry != null && _kind == entry.valueKind && raw == _initialValue) {
      return entry.valueData;
    }
    final text = raw.trim();
    if (_kind == 'steps') {
      if (text.startsWith('[') || text.startsWith('{')) return jsonDecode(text);
      return const LineSplitter()
          .convert(text)
          .map((step) => step.trim())
          .where((step) => step.isNotEmpty)
          .toList();
    }
    if (_kind == entry?.valueKind &&
        (entry?.valueData is List || entry?.valueData is Map)) {
      return jsonDecode(text);
    }
    return text;
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _titleCtrl.text.trim();
    final key = _keyCtrl.text.trim();
    final strings = OsiaL10n.of(context);
    if (title.isEmpty || key.isEmpty || _valueCtrl.text.trim().isEmpty) {
      setState(() => _error = strings.memoryRequiredFields);
      return;
    }
    final Object? data;
    try {
      data = _editedValue();
    } on FormatException {
      setState(() => _error = strings.memoryLabel('invalid'));
      return;
    }
    final entry = widget.entry;
    final json = <String, dynamic>{
      ...?entry?.toJson(),
      'type': _type,
      'category': _category,
      'key': key,
      'title': title,
      'value': {'kind': _kind, 'data': data},
      'source': 'mobile_settings',
      if (entry == null) 'device': {'origin': 'mobile', 'platform': 'mobile'},
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await widget.onSave(json);
    if (!mounted) return;
    if (result == ws.MemoryWriteResult.confirmed) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = _writeError(strings, result);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = OsiaL10n.of(context);
    final palette = OsiaTheme.of(context);

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      title: Text(
        widget.entry == null ? strings.memoryNewTitle : strings.memoryEditTitle,
      ),
      content: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 9, bottom: 4),
        child: AbsorbPointer(
          absorbing: _saving,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _titleCtrl,
                decoration: InputDecoration(
                  labelText: strings.memoryTitleField,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                decoration: InputDecoration(labelText: strings.memoryKeyField),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _valueCtrl,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: strings.memoryValueField,
                  helperText: _kind == 'steps'
                      ? strings.memoryLabel('steps_hint')
                      : null,
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _type,
                decoration: InputDecoration(labelText: strings.memoryTypeField),
                items: [
                  for (final type in _memoryTypes)
                    DropdownMenuItem(
                      value: type,
                      child: Text(
                        strings.memoryLabel(type),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _type = value);
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _category,
                decoration: InputDecoration(
                  labelText: strings.memoryCategoryField,
                ),
                items: [
                  for (final category in _memoryCategories)
                    DropdownMenuItem(
                      value: category,
                      child: Text(
                        strings.memoryLabel(category),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _category = value);
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _kind,
                decoration: InputDecoration(labelText: strings.memoryKindField),
                items: [
                  for (final kind in _valueKinds)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(
                        strings.memoryLabel(kind),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _kind = value);
                },
              ),
              if (_saving) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(semanticsLabel: strings.cronSaving),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(color: palette.error, fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        TextButton(
          onPressed: _saving ? null : _save,
          child: Text(strings.save),
        ),
      ],
    );
  }
}

String _previewValue(ws.MemoryEntryData entry) {
  final data = entry.valueData;
  if (data is List) return data.join('  ›  ');
  if (data is Map) return jsonEncode(data);
  return data?.toString() ?? '';
}

String _formatDate(BuildContext context, DateTime date, bool clock12h) {
  final local = date.toLocal();
  final format = MaterialLocalizations.of(context);
  final time = format.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: !clock12h,
  );
  final day = OsiaL10n.of(
    context,
  ).shortDate(local.year, local.month, local.day);
  return '$day · $time';
}
