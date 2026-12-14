import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const int attachmentProtocolVersion = 1;
const int attachmentMaxFiles = 10;
const int attachmentMaxBytes = 20 * 1024 * 1024;
const int attachmentChunkBytes = 20 * 1024;
const int attachmentAckWindow = 16;
const int attachmentMaxDisplayNameChars = 180;
const int attachmentMaxMimeChars = 127;
const Duration attachmentBatchTtl = Duration(minutes: 15);

enum AttachmentPhase {
  idle,
  preparing,
  hashing,
  uploading,
  verifying,
  ready,
  sent,
  failed,
  canceled,
}

class AttachmentProgress {
  final AttachmentPhase phase;
  final int completedBytes;
  final int totalBytes;
  final int completedFiles;
  final int totalFiles;
  final String category;

  const AttachmentProgress({
    required this.phase,
    this.completedBytes = 0,
    this.totalBytes = 0,
    this.completedFiles = 0,
    this.totalFiles = 0,
    this.category = '',
  });

  double get fraction =>
      totalBytes <= 0 ? 0 : (completedBytes / totalBytes).clamp(0.0, 1.0);
}

class AttachmentCancellation {
  bool _canceled = false;
  final Completer<void> _completer = Completer<void>();

  bool get isCanceled => _canceled;
  Future<void> get whenCanceled => _completer.future;

  void cancel() {
    if (_canceled) return;
    _canceled = true;
    _completer.complete();
  }
}

Future<String> ensureAttachmentTransportReady({
  required Future<void> Function() ensureConnected,
  required String Function() transportSession,
  AttachmentCancellation? cancellation,
}) async {
  if (cancellation?.isCanceled == true) {
    throw const AttachmentException('canceled');
  }
  try {
    await Future.any<void>([
      ensureConnected(),
      if (cancellation != null) cancellation.whenCanceled,
    ]);
  } on Object {
    throw const AttachmentException('transport_unavailable');
  }
  if (cancellation?.isCanceled == true) {
    throw const AttachmentException('canceled');
  }
  final session = transportSession();
  if (session.isEmpty) {
    throw const AttachmentException('transport_unavailable');
  }
  return session;
}

class AttachmentException implements Exception {
  final String category;
  final String displayName;

  const AttachmentException(this.category, {this.displayName = ''});

  @override
  String toString() => category;
}

class AttachmentSource {
  final String displayName;
  final int declaredSize;
  final String declaredMime;
  final Stream<List<int>> Function() openRead;

  const AttachmentSource({
    required this.displayName,
    required this.declaredSize,
    required this.openRead,
    this.declaredMime = 'application/octet-stream',
  });
}

class PreparedAttachment {
  final String fileId;
  final String displayName;
  final String stagedPath;
  final int byteSize;
  final String sha256;
  final String declaredMime;
  final String detectedCategory;
  final String extension;

  const PreparedAttachment({
    required this.fileId,
    required this.displayName,
    required this.stagedPath,
    required this.byteSize,
    required this.sha256,
    required this.declaredMime,
    required this.detectedCategory,
    required this.extension,
  });

  int get expectedChunkCount =>
      (byteSize + attachmentChunkBytes - 1) ~/ attachmentChunkBytes;

  Future<void> delete() async {
    try {
      final file = File(stagedPath);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Bounded best-effort cleanup. Startup orphan cleanup is the fallback.
    }
  }
}

bool attachmentIsDuplicate(
  Iterable<PreparedAttachment> existing,
  PreparedAttachment candidate,
) => existing.any(
  (file) =>
      file.byteSize == candidate.byteSize && file.sha256 == candidate.sha256,
);

String attachmentSafeDisplayName(String value) {
  var name = value.replaceAll('\\', '/').split('/').last;
  if (name.length >= 2 && name[1] == ':') name = name.substring(2);
  name = name
      .replaceAll(RegExp(r'[\p{Cc}\p{Cf}]', unicode: true), '')
      .replaceAll(RegExp(r'[<>:"/\\|?*]'), '')
      .replaceAll(RegExp(r'\.{2,}'), '.')
      .trim();
  name = name.replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  if (name.isEmpty) name = 'attachment.bin';
  final dot = name.lastIndexOf('.');
  final suffix = dot > 0 ? name.substring(dot) : '';
  final extension = suffix.length <= 17 ? suffix : '';
  final stemSource = dot > 0 ? name.substring(0, dot) : name;
  var stem = _boundedRunes(
    stemSource,
    max(1, attachmentMaxDisplayNameChars - extension.runes.length),
  ).replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  if (stem.isEmpty) stem = 'attachment';
  const reserved = <String>{
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };
  if (reserved.contains(stem.toUpperCase())) stem = '_$stem';
  return _boundedRunes('$stem$extension', attachmentMaxDisplayNameChars);
}

String _boundedRunes(String value, int maxRunes) =>
    String.fromCharCodes(value.runes.take(maxRunes));

String _safeExtension(String displayName) {
  final dot = displayName.lastIndexOf('.');
  if (dot <= 0 || dot == displayName.length - 1) return '';
  final extension = displayName.substring(dot + 1).toLowerCase();
  return extension.length <= 16 && RegExp(r'^[a-z0-9]+$').hasMatch(extension)
      ? extension
      : '';
}

String _mimeForExtension(String extension) {
  return switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'txt' || 'md' || 'csv' || 'json' || 'xml' => 'text/plain',
    'pdf' => 'application/pdf',
    _ => 'application/octet-stream',
  };
}

String _detectedCategory(Uint8List prefix) {
  if (prefix.length >= 8 &&
      prefix[0] == 0x89 &&
      prefix[1] == 0x50 &&
      prefix[2] == 0x4e &&
      prefix[3] == 0x47 &&
      prefix[4] == 0x0d &&
      prefix[5] == 0x0a &&
      prefix[6] == 0x1a &&
      prefix[7] == 0x0a) {
    return 'image';
  }
  if (prefix.length >= 3 &&
      prefix[0] == 0xff &&
      prefix[1] == 0xd8 &&
      prefix[2] == 0xff) {
    return 'image';
  }
  if (prefix.length >= 6 &&
      ascii
          .decode(prefix.sublist(0, 6), allowInvalid: true)
          .startsWith('GIF8')) {
    return 'image';
  }
  if (prefix.length >= 12 &&
      ascii.decode(prefix.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ascii.decode(prefix.sublist(8, 12), allowInvalid: true) == 'WEBP') {
    return 'image';
  }
  return 'file';
}

String _newProtocolId(String prefix) {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${prefix}_$hex';
}

class AttachmentPreparer {
  final Directory root;
  final DateTime Function() now;

  AttachmentPreparer({required this.root, DateTime Function()? now})
    : now = now ?? DateTime.now;

  /// Interrupt a pending platform read even if the source emits no more data.
  Stream<List<int>> _read(
    AttachmentSource source,
    AttachmentCancellation? cancellation,
  ) async* {
    final iterator = StreamIterator(source.openRead());
    if (cancellation != null) {
      unawaited(
        cancellation.whenCanceled.then<void>((_) async {
          try {
            await iterator.cancel();
          } on Object {
            // A disconnected picker may already have torn down its stream.
          }
        }),
      );
    }
    try {
      while (await iterator.moveNext()) {
        if (cancellation?.isCanceled == true) break;
        yield iterator.current;
      }
    } finally {
      await iterator.cancel();
    }
    if (cancellation?.isCanceled == true) {
      throw const AttachmentException('canceled');
    }
  }

  Future<List<PreparedAttachment>> prepare(
    List<AttachmentSource> sources, {
    List<PreparedAttachment> existing = const [],
    AttachmentCancellation? cancellation,
    void Function(AttachmentProgress progress)? onProgress,
  }) async {
    if (sources.isEmpty) return const [];
    if (existing.length + sources.length > attachmentMaxFiles) {
      throw AttachmentException(
        'too_many_files',
        displayName: attachmentSafeDisplayName(sources.last.displayName),
      );
    }
    var declaredTotal = existing.fold<int>(
      0,
      (sum, file) => sum + file.byteSize,
    );
    for (final source in sources) {
      final safeName = attachmentSafeDisplayName(source.displayName);
      if (source.declaredSize <= 0) {
        throw AttachmentException('empty_file', displayName: safeName);
      }
      if (source.declaredSize > attachmentMaxBytes) {
        throw AttachmentException('file_too_large', displayName: safeName);
      }
      declaredTotal += source.declaredSize;
      if (declaredTotal > attachmentMaxBytes) {
        throw AttachmentException('aggregate_too_large', displayName: safeName);
      }
    }

    try {
      await root.create(recursive: true);
      await cleanupAttachmentStaging(root, now: now());
    } on FileSystemException {
      throw const AttachmentException('temporary_storage_failed');
    }
    final prepared = <PreparedAttachment>[];
    var completedBytes = existing.fold<int>(
      0,
      (sum, file) => sum + file.byteSize,
    );
    final totalFiles = existing.length + sources.length;
    final totalBytes = declaredTotal;
    onProgress?.call(
      AttachmentProgress(
        phase: AttachmentPhase.preparing,
        completedBytes: completedBytes,
        totalBytes: totalBytes,
        completedFiles: existing.length,
        totalFiles: totalFiles,
      ),
    );

    try {
      for (var index = 0; index < sources.length; index++) {
        final source = sources[index];
        final safeName = attachmentSafeDisplayName(source.displayName);
        if (cancellation?.isCanceled == true) {
          throw const AttachmentException('canceled');
        }
        final fileId = _newProtocolId('file');
        final staged = File(
          '${root.path}${Platform.pathSeparator}$fileId.stage',
        );
        IOSink? sink;
        var byteCount = 0;
        final digestSink = _DigestSink();
        final hashSink = sha256.startChunkedConversion(digestSink);
        final prefix = BytesBuilder(copy: false);
        try {
          await staged.create(exclusive: true);
          sink = staged.openWrite(mode: FileMode.writeOnly);
          var buffered = 0;
          await for (final rawChunk in _read(source, cancellation)) {
            if (cancellation?.isCanceled == true) {
              throw const AttachmentException('canceled');
            }
            if (rawChunk.isEmpty) continue;
            final chunk = rawChunk is Uint8List
                ? rawChunk
                : Uint8List.fromList(rawChunk);
            byteCount += chunk.length;
            if (byteCount > source.declaredSize ||
                completedBytes + byteCount > attachmentMaxBytes) {
              throw AttachmentException('file_changed', displayName: safeName);
            }
            if (prefix.length < 16) {
              final remaining = 16 - prefix.length;
              prefix.add(chunk.sublist(0, min(remaining, chunk.length)));
            }
            hashSink.add(chunk);
            sink.add(chunk);
            buffered += chunk.length;
            if (buffered >= 256 * 1024) {
              await sink.flush();
              buffered = 0;
            }
            onProgress?.call(
              AttachmentProgress(
                phase: AttachmentPhase.hashing,
                completedBytes: completedBytes + byteCount,
                totalBytes: totalBytes,
                completedFiles: existing.length + index,
                totalFiles: totalFiles,
              ),
            );
          }
          await sink.flush();
          await sink.close();
          sink = null;
          hashSink.close();
          if (cancellation?.isCanceled == true) {
            throw const AttachmentException('canceled');
          }
          if (byteCount == 0) {
            throw AttachmentException('empty_file', displayName: safeName);
          }
          if (byteCount != source.declaredSize) {
            throw AttachmentException('file_changed', displayName: safeName);
          }
          final extension = _safeExtension(safeName);
          final advisoryMime =
              source.declaredMime.length <= attachmentMaxMimeChars
              ? source.declaredMime
              : _mimeForExtension(extension);
          prepared.add(
            PreparedAttachment(
              fileId: fileId,
              displayName: safeName,
              stagedPath: staged.path,
              byteSize: byteCount,
              sha256: digestSink.value.toString(),
              declaredMime: advisoryMime.isEmpty
                  ? _mimeForExtension(extension)
                  : advisoryMime,
              detectedCategory: _detectedCategory(prefix.takeBytes()),
              extension: extension,
            ),
          );
          completedBytes += byteCount;
        } on AttachmentException {
          try {
            await sink?.close();
          } on Object {
            // Preserve the original terminal category.
          }
          try {
            if (await staged.exists()) await staged.delete();
          } on FileSystemException {
            // Startup cleanup owns any file a failing sink still holds.
          }
          rethrow;
        } on Object catch (error) {
          try {
            await sink?.close();
          } on Object {
            // The read/write failure below remains the user-facing category.
          }
          try {
            if (await staged.exists()) await staged.delete();
          } on FileSystemException {
            // Startup cleanup owns any file a failing sink still holds.
          }
          final permissionDenied =
              error is FileSystemException &&
              (error.osError?.errorCode == 5 ||
                  error.osError?.errorCode == 13 ||
                  error.message.toLowerCase().contains('permission'));
          throw AttachmentException(
            permissionDenied ? 'permission_denied' : 'read_failed',
            displayName: safeName,
          );
        }
      }
      return prepared;
    } catch (_) {
      for (final file in prepared) {
        await file.delete();
      }
      rethrow;
    }
  }
}

Future<int> cleanupAttachmentStaging(
  Directory root, {
  DateTime? now,
  Duration maxAge = const Duration(hours: 24),
  int maxEntries = 128,
}) async {
  if (!await root.exists()) return 0;
  final current = now ?? DateTime.now();
  var removed = 0;
  var inspected = 0;
  await for (final entity in root.list(followLinks: false)) {
    if (inspected++ >= maxEntries) break;
    if (entity is! File || !entity.path.endsWith('.stage')) continue;
    try {
      final stat = await entity.stat();
      if (current.difference(stat.modified) >= maxAge) {
        await entity.delete();
        removed++;
      }
    } on FileSystemException {
      // Another cleanup or upload may own it; leave it alone.
    }
  }
  return removed;
}

typedef AttachmentSendFrame =
    Future<bool> Function(
      Map<String, dynamic> frame,
      String expectedTransportSession,
    );

class AttachmentUploadResult {
  final String batchId;
  final String clientRequestId;
  final int fileCount;
  final int aggregateSize;
  final String transportSession;
  final int finalSequence;
  const AttachmentUploadResult({
    required this.batchId,
    required this.clientRequestId,
    required this.fileCount,
    required this.aggregateSize,
    required this.transportSession,
    required this.finalSequence,
  });
}

class AttachmentTransferClient {
  final AttachmentSendFrame sendFrame;
  final Stream<Map<String, dynamic>> events;
  final String Function() transportSession;
  final DateTime Function() now;
  final Duration responseTimeout;

  AttachmentTransferClient({
    required this.sendFrame,
    required this.events,
    required this.transportSession,
    DateTime Function()? now,
    this.responseTimeout = const Duration(seconds: 30),
  }) : now = now ?? DateTime.now;

  Future<AttachmentUploadResult> upload({
    required List<PreparedAttachment> files,
    required String conversationId,
    required String clientRequestId,
    AttachmentCancellation? cancellation,
    void Function(AttachmentProgress progress)? onProgress,
  }) async {
    _validatePrepared(files);
    final batchId = _newProtocolId('batch');
    final expectedSession = transportSession();
    if (expectedSession.isEmpty) {
      throw const AttachmentException('transport_unavailable');
    }
    final aggregateSize = files.fold<int>(
      0,
      (sum, file) => sum + file.byteSize,
    );
    var sequence = 0;
    Map<String, dynamic> common() => <String, dynamic>{
      'protocol_version': attachmentProtocolVersion,
      'batch_id': batchId,
      'conversation_id': conversationId,
      'client_request_id': clientRequestId,
      'request_id': clientRequestId,
      'event_id': _newProtocolId('event'),
      'sequence': ++sequence,
      'attachment_purpose': 'chat',
    };

    final accept = Completer<Map<String, dynamic>>();
    final committed = Completer<Map<String, dynamic>>();
    final failed = Completer<Map<String, dynamic>>();
    var committing = false;
    final requestWindow = expectedSession.startsWith('lan:');
    Completer<Map<String, dynamic>>? chunkReceipt;
    void channelClosed() {
      if (!failed.isCompleted) {
        failed.complete({'category': 'transport_changed'});
      }
    }

    final subscription = events.listen(
      (event) {
        if (event['batch_id'] != batchId ||
            (event['client_request_id'] ?? event['request_id']) !=
                clientRequestId ||
            (event.containsKey('request_id') &&
                event['request_id'] != clientRequestId) ||
            (event.containsKey('conversation_id') &&
                event['conversation_id'] != conversationId) ||
            (event.containsKey('protocol_version') &&
                event['protocol_version'] != attachmentProtocolVersion) ||
            (event.containsKey('attachment_purpose') &&
                event['attachment_purpose'] != 'chat')) {
          return;
        }
        final type = event['type']?.toString() ?? '';
        if (type == 'attachment_batch_accept' &&
            sequence == 1 &&
            !accept.isCompleted &&
            (!event.containsKey('sequence') || event['sequence'] == 1)) {
          accept.complete(event);
        } else if (type == 'attachment_chunk_ack' &&
            event['sequence'] == sequence &&
            event['conversation_id'] == conversationId &&
            chunkReceipt?.isCompleted == false) {
          chunkReceipt!.complete(event);
        } else if (type == 'attachment_batch_commit_ack' &&
            committing &&
            (!event.containsKey('sequence') || event['sequence'] == sequence) &&
            !committed.isCompleted) {
          committed.complete(event);
        } else if ((type == 'attachment_batch_reject' ||
                type == 'attachment_batch_failed') &&
            !failed.isCompleted) {
          failed.complete(event);
        }
      },
      onDone: channelClosed,
      onError: (Object _) => channelClosed(),
    );

    void requireCurrent() {
      if (cancellation?.isCanceled == true) {
        throw const AttachmentException('canceled');
      }
      if (transportSession() != expectedSession) {
        throw const AttachmentException('transport_changed');
      }
    }

    Future<void> send(Map<String, dynamic> frame) async {
      requireCurrent();
      if (failed.isCompleted) {
        final failure = await failed.future;
        throw AttachmentException(
          failure['category']?.toString() ?? 'remote_rejected',
        );
      }
      final bool sent;
      try {
        sent = await sendFrame(frame, expectedSession).timeout(responseTimeout);
      } on TimeoutException {
        throw const AttachmentException('response_timeout');
      } on Object {
        throw const AttachmentException('transfer_failed');
      }
      requireCurrent();
      if (!sent) throw const AttachmentException('transfer_failed');
    }

    Future<Map<String, dynamic>> waitFor(
      Completer<Map<String, dynamic>> success,
    ) async {
      final result =
          await Future.any<Object>([
            success.future.then<Object>(
              (value) => _TransferSignal(true, value),
            ),
            failed.future.then<Object>(
              (value) => _TransferSignal(false, value),
            ),
            if (cancellation != null)
              cancellation.whenCanceled.then<Object>(
                (_) => const AttachmentException('canceled'),
              ),
          ]).timeout(
            responseTimeout,
            onTimeout: () => const AttachmentException('response_timeout'),
          );
      requireCurrent();
      if (result is AttachmentException) throw result;
      final signal = result as _TransferSignal;
      if (!signal.success) {
        throw AttachmentException(
          signal.frame['category']?.toString() ?? 'remote_rejected',
        );
      }
      return signal.frame;
    }

    var committedSuccessfully = false;
    try {
      final createdAt = now().toUtc();
      await send(<String, dynamic>{
        'type': 'attachment_batch_prepare',
        ...common(),
        'source_device_role': 'mobile',
        if (requestWindow) 'ack_window': attachmentAckWindow,
        'file_count': files.length,
        'aggregate_size': aggregateSize,
        'created_at': createdAt.toIso8601String(),
        'expiry': createdAt.add(attachmentBatchTtl).toIso8601String(),
        'files': <Map<String, dynamic>>[
          for (var index = 0; index < files.length; index++)
            <String, dynamic>{
              'file_id': files[index].fileId,
              'logical_order': index,
              'display_name': files[index].displayName,
              'original_extension': files[index].extension,
              'declared_mime': files[index].declaredMime,
              'detected_type_category': files[index].detectedCategory,
              'declared_byte_size': files[index].byteSize,
              'sha256': files[index].sha256,
              'chunk_size': attachmentChunkBytes,
              'expected_chunk_count': files[index].expectedChunkCount,
            },
        ],
      });
      final accepted = await waitFor(accept);
      if ((accepted.containsKey('file_count') &&
              accepted['file_count'] != files.length) ||
          (accepted.containsKey('aggregate_size') &&
              accepted['aggregate_size'] != aggregateSize)) {
        throw const AttachmentException('accept_mismatch');
      }

      final windowed =
          requestWindow && accepted['ack_window'] == attachmentAckWindow;
      var uploadedBytes = 0;
      var sentChunks = 0;
      for (var fileIndex = 0; fileIndex < files.length; fileIndex++) {
        final file = files[fileIndex];
        await send(<String, dynamic>{
          'type': 'attachment_file_begin',
          ...common(),
          'file_id': file.fileId,
          'logical_order': fileIndex,
        });
        final digest = _DigestSink();
        final hasher = sha256.startChunkedConversion(digest);
        final reader = await File(file.stagedPath).open();
        try {
          var chunkIndex = 0;
          var offset = 0;
          while (offset < file.byteSize) {
            final requested = min(attachmentChunkBytes, file.byteSize - offset);
            final bytes = await reader.read(requested);
            if (bytes.length != requested) {
              throw AttachmentException(
                'staged_file_changed',
                displayName: file.displayName,
              );
            }
            hasher.add(bytes);
            if (offset + bytes.length == file.byteSize) {
              hasher.close();
              if (digest.value.toString() != file.sha256) {
                throw AttachmentException(
                  'staged_file_changed',
                  displayName: file.displayName,
                );
              }
            }
            sentChunks++;
            if (windowed && sentChunks % attachmentAckWindow == 0) {
              chunkReceipt = Completer<Map<String, dynamic>>();
            }
            await send(<String, dynamic>{
              'type': 'attachment_file_chunk',
              ...common(),
              if (windowed) 'ack_window': attachmentAckWindow,
              'file_id': file.fileId,
              'chunk_index': chunkIndex,
              'expected_chunk_count': file.expectedChunkCount,
              'byte_offset': offset,
              'payload_length': bytes.length,
              'data': base64Encode(bytes),
            });
            offset += bytes.length;
            uploadedBytes += bytes.length;
            chunkIndex++;
            final window = chunkReceipt;
            if (window != null) {
              final receipt = await waitFor(window);
              chunkReceipt = null;
              if (receipt['received_bytes'] != uploadedBytes) {
                throw const AttachmentException('chunk_ack_mismatch');
              }
            }
            onProgress?.call(
              AttachmentProgress(
                phase: AttachmentPhase.uploading,
                completedBytes: uploadedBytes,
                totalBytes: aggregateSize,
                completedFiles: fileIndex,
                totalFiles: files.length,
              ),
            );
          }
          if (await reader.position() != file.byteSize ||
              await File(file.stagedPath).length() != file.byteSize) {
            throw AttachmentException(
              'staged_file_changed',
              displayName: file.displayName,
            );
          }
        } finally {
          await reader.close();
        }
        await send(<String, dynamic>{
          'type': 'attachment_file_complete',
          ...common(),
          'file_id': file.fileId,
          'declared_byte_size': file.byteSize,
          'sha256': file.sha256,
        });
      }

      onProgress?.call(
        AttachmentProgress(
          phase: AttachmentPhase.verifying,
          completedBytes: aggregateSize,
          totalBytes: aggregateSize,
          completedFiles: files.length,
          totalFiles: files.length,
        ),
      );
      committing = true;
      await send(<String, dynamic>{
        'type': 'attachment_batch_commit',
        ...common(),
        'file_count': files.length,
        'aggregate_size': aggregateSize,
      });
      final ack = await waitFor(committed);
      if (ack['file_count'] != files.length ||
          ack['aggregate_size'] != aggregateSize) {
        throw const AttachmentException('commit_ack_mismatch');
      }
      final ackFiles = ack['attachments'];
      if (ackFiles is! List || ackFiles.length != files.length) {
        throw const AttachmentException('commit_ack_mismatch');
      }
      final verifiedIds = <String>{};
      for (var index = 0; index < files.length; index++) {
        final acknowledged = ackFiles[index];
        if (acknowledged is! Map ||
            acknowledged['file_id'] != files[index].fileId ||
            acknowledged['logical_order'] != index ||
            acknowledged['byte_size'] != files[index].byteSize ||
            acknowledged['hash_match'] != true ||
            acknowledged['attachment_id'] is! String ||
            !verifiedIds.add(acknowledged['attachment_id'] as String) ||
            !RegExp(
              r'^att_[0-9a-f]{32}$',
            ).hasMatch(acknowledged['attachment_id']?.toString() ?? '')) {
          throw const AttachmentException('commit_ack_mismatch');
        }
      }
      committedSuccessfully = true;
      onProgress?.call(
        AttachmentProgress(
          phase: AttachmentPhase.ready,
          completedBytes: aggregateSize,
          totalBytes: aggregateSize,
          completedFiles: files.length,
          totalFiles: files.length,
        ),
      );
      return AttachmentUploadResult(
        batchId: batchId,
        clientRequestId: clientRequestId,
        fileCount: files.length,
        aggregateSize: aggregateSize,
        transportSession: expectedSession,
        finalSequence: sequence,
      );
    } on Object catch (failure) {
      final error = failure is AttachmentException
          ? failure
          : AttachmentException(
              failure is FileSystemException
                  ? 'staged_file_changed'
                  : 'transfer_failed',
            );
      onProgress?.call(
        AttachmentProgress(
          phase: error.category == 'canceled'
              ? AttachmentPhase.canceled
              : AttachmentPhase.failed,
          completedBytes: 0,
          totalBytes: aggregateSize,
          completedFiles: 0,
          totalFiles: files.length,
          category: error.category,
        ),
      );
      throw error;
    } finally {
      if (!committedSuccessfully && transportSession() == expectedSession) {
        final cancelFrame = <String, dynamic>{
          'type': 'attachment_batch_cancel',
          ...common(),
          'category': cancellation?.isCanceled == true ? 'canceled' : 'failed',
        };
        try {
          await sendFrame(
            cancelFrame,
            expectedSession,
          ).timeout(responseTimeout);
        } on Object {
          // Transport failure already makes the batch terminal locally.
        }
      }
      await subscription.cancel();
    }
  }

  Future<bool> cancelCommitted(
    AttachmentUploadResult result, {
    required String conversationId,
    String category = 'turn_not_sent',
  }) async {
    if (transportSession() != result.transportSession) return false;
    try {
      return await sendFrame(<String, dynamic>{
        'type': 'attachment_batch_cancel',
        'protocol_version': attachmentProtocolVersion,
        'batch_id': result.batchId,
        'conversation_id': conversationId,
        'client_request_id': result.clientRequestId,
        'request_id': result.clientRequestId,
        'event_id': _newProtocolId('event'),
        'sequence': result.finalSequence + 1,
        'attachment_purpose': 'chat',
        'category': category,
      }, result.transportSession).timeout(responseTimeout);
    } on Object {
      return false;
    }
  }

  void _validatePrepared(List<PreparedAttachment> files) {
    if (files.isEmpty || files.length > attachmentMaxFiles) {
      throw const AttachmentException('invalid_file_count');
    }
    final ids = <String>{};
    var total = 0;
    for (final file in files) {
      if (!ids.add(file.fileId)) {
        throw AttachmentException(
          'duplicate_file',
          displayName: file.displayName,
        );
      }
      if (file.byteSize <= 0 || file.byteSize > attachmentMaxBytes) {
        throw AttachmentException(
          'file_too_large',
          displayName: file.displayName,
        );
      }
      total += file.byteSize;
      if (total > attachmentMaxBytes) {
        throw AttachmentException(
          'aggregate_too_large',
          displayName: file.displayName,
        );
      }
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(file.sha256)) {
        throw AttachmentException(
          'invalid_hash',
          displayName: file.displayName,
        );
      }
    }
  }
}

class _TransferSignal {
  final bool success;
  final Map<String, dynamic> frame;

  const _TransferSignal(this.success, this.frame);
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value {
    final result = _value;
    if (result == null) throw StateError('SHA-256 digest was not completed');
    return result;
  }

  @override
  void add(Digest data) {
    if (_value != null) throw StateError('SHA-256 digest completed twice');
    _value = data;
  }

  @override
  void close() {}
}
