import 'dart:ui';

import 'package:flutter/material.dart';
import '../l10n.dart';
import '../motion.dart';
import '../theme.dart';

/// Shared motion constants so every implicit animation in the bar moves with
/// the same rhythm — sourced from the global motion tokens so the bar stays
/// in step with the rest of the app.
const Duration _kBarAnimDuration = MotionDurations.medium;
const Curve _kBarAnimCurve = MotionCurves.enter;

class ComposerAttachment {
  final String displayName;
  final int byteSize;

  const ComposerAttachment({required this.displayName, required this.byteSize});
}

class ComposerDirective {
  final String id;
  final String label;

  const ComposerDirective({required this.id, required this.label});
}

/// Floating glassmorphism input bar pinned to the bottom of the chat.
///
/// Two-row layout, like a modern AI chat app:
///   row 1: growing text field ("Message OSIA…")
///   row 2: [+] [model pill]            [mic] [send]
///
/// The model pill shows the currently active model and opens the model
/// selector sheet on tap. Recording state morphs the mic into a stop
/// control. The whole bar is a blurred translucent rounded rectangle so
/// the chat content shows faintly underneath.
class GlassInputBar extends StatelessWidget {
  final TextEditingController textController;

  /// Optional external focus handle for the text field. When provided, the
  /// chat screen owns it so it can conditionally request focus (new empty
  /// chat → open the keyboard) or unfocus (existing conversation → keep it
  /// down). When null the field falls back to its own internal node, so the
  /// manual-tap-to-focus behaviour is unchanged either way. Additive only.
  final FocusNode? focusNode;
  final bool enabled;
  final String? hintText;
  final bool auxiliaryControlsEnabled;
  final bool isRecording;
  final bool hasText;
  final VoidCallback onSend;
  final bool stopMode;
  final bool stopRequested;
  final VoidCallback? onStop;
  final VoidCallback onMicTap;
  final VoidCallback? onMicCancel;
  final bool micTransition;
  final VoidCallback onAttach;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;
  final TapRegionCallback? onTapOutside;
  final List<ComposerDirective> directives;
  final ValueChanged<String>? onRemoveDirective;
  final String? pendingFilename;
  final VoidCallback? onRemovePending;
  final List<ComposerAttachment> pendingAttachments;
  final ValueChanged<int>? onRemoveAttachment;
  final VoidCallback? onClearAttachments;
  final String? attachmentStatus;
  final double attachmentProgress;
  final bool attachmentBusy;
  final VoidCallback? onCancelAttachment;

  /// Label of the currently active model, shown in the pill.
  final String modelLabel;

  /// Opens the model selector sheet.
  final VoidCallback onModelTap;

  const GlassInputBar({
    super.key,
    required this.textController,
    this.focusNode,
    this.enabled = true,
    this.hintText,
    this.auxiliaryControlsEnabled = true,
    required this.isRecording,
    required this.hasText,
    required this.onSend,
    this.stopMode = false,
    this.stopRequested = false,
    this.onStop,
    required this.onMicTap,
    this.onMicCancel,
    this.micTransition = false,
    required this.onAttach,
    required this.modelLabel,
    required this.onModelTap,
    this.onChanged,
    this.onSubmitted,
    this.onKeyEvent,
    this.onTapOutside,
    this.directives = const [],
    this.onRemoveDirective,
    this.pendingFilename,
    this.onRemovePending,
    this.pendingAttachments = const [],
    this.onRemoveAttachment,
    this.onClearAttachments,
    this.attachmentStatus,
    this.attachmentProgress = 0,
    this.attachmentBusy = false,
    this.onCancelAttachment,
  });

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    final strings = OsiaL10n.of(context);
    final glassFill = palette.surface.withValues(
      alpha: palette.isDark ? 0.55 : 0.70,
    );
    final borderColor = palette.accent.withValues(
      alpha: palette.isDark ? 0.20 : 0.30,
    );
    final radius = BorderRadius.circular(16);

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          decoration: BoxDecoration(
            color: glassFill,
            borderRadius: radius,
            border: Border.all(color: borderColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: palette.isDark ? 0.35 : 0.08,
                ),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (directives.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      key: const Key('slash-directive-chips'),
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final directive in directives)
                          InputChip(
                            key: ValueKey('slash-chip-${directive.id}'),
                            label: Text(directive.label),
                            onDeleted: onRemoveDirective == null
                                ? null
                                : () => onRemoveDirective!(directive.id),
                            deleteIcon: const Icon(
                              Icons.close_rounded,
                              size: 16,
                            ),
                            backgroundColor: palette.accent.withValues(
                              alpha: 0.12,
                            ),
                            side: BorderSide(
                              color: palette.accent.withValues(alpha: 0.28),
                            ),
                            labelStyle: TextStyle(
                              color: palette.textPrimary,
                              fontSize: 12,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                ),
              // Pending attachment chip — animates in/out of the layout.
              Flexible(
                child: AnimatedSize(
                  duration: _kBarAnimDuration,
                  curve: _kBarAnimCurve,
                  alignment: Alignment.topCenter,
                  child:
                      pendingAttachments.isEmpty &&
                          pendingFilename == null &&
                          (attachmentStatus == null ||
                              attachmentStatus!.isEmpty)
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                          child: _PendingFilesPanel(
                            attachments: pendingAttachments.isNotEmpty
                                ? pendingAttachments
                                : pendingFilename != null
                                ? <ComposerAttachment>[
                                    ComposerAttachment(
                                      displayName: pendingFilename!,
                                      byteSize: 0,
                                    ),
                                  ]
                                : const <ComposerAttachment>[],
                            onRemove:
                                onRemoveAttachment ??
                                (onRemovePending == null
                                    ? null
                                    : (_) => onRemovePending!()),
                            onClear: onClearAttachments,
                            status: attachmentStatus,
                            progress: attachmentProgress,
                            busy: attachmentBusy,
                            onCancel: onCancelAttachment,
                          ),
                        ),
                ),
              ),
              // Row 1 — text field. AnimatedSize smooths the height change
              // as the text wraps onto new lines (up to 5, then it scrolls
              // internally).
              AnimatedSize(
                duration: _kBarAnimDuration,
                curve: _kBarAnimCurve,
                alignment: Alignment.topCenter,
                child: Focus(
                  onKeyEvent: onKeyEvent,
                  child: TextField(
                    controller: textController,
                    focusNode: focusNode,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: TextInputAction.send,
                    enabled: enabled,
                    onChanged: onChanged,
                    onSubmitted: enabled ? onSubmitted : null,
                    onTapOutside: onTapOutside,
                    cursorColor: palette.accent,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 15,
                      height: 1.35,
                    ),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      hintText: hintText ?? strings.messageHint,
                      hintStyle: TextStyle(
                        color: palette.textMuted,
                        fontSize: 15,
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              // Row 2 — attach + model pill on the left, mic + send on the
              // right.
              Row(
                children: [
                  _GlassIconButton(
                    icon: Icons.add_rounded,
                    onTap:
                        enabled && auxiliaryControlsEnabled && !attachmentBusy
                        ? onAttach
                        : null,
                    tooltip: strings.attachFile,
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _ModelPill(
                        label: modelLabel,
                        onTap: auxiliaryControlsEnabled ? onModelTap : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (isRecording && onMicCancel != null)
                    _GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: strings.cancelVoice,
                      onTap: onMicCancel,
                    ),
                  if (micTransition)
                    SizedBox.square(
                      dimension: 40,
                      child: Padding(
                        padding: const EdgeInsets.all(11),
                        child: CircularProgressIndicator(
                          color: palette.accent,
                          strokeWidth: 2,
                          semanticsLabel: strings.loading,
                        ),
                      ),
                    )
                  else
                    Tooltip(
                      message: isRecording
                          ? strings.sendVoice
                          : strings.recordVoice,
                      child: _GlassMicButton(
                        isRecording: isRecording,
                        enabled:
                            isRecording ||
                            (enabled && auxiliaryControlsEnabled),
                        onTap: onMicTap,
                      ),
                    ),
                  const SizedBox(width: 6),
                  _GlassSendButton(
                    active: enabled && hasText,
                    onTap: onSend,
                    stopMode: stopMode,
                    stopRequested: stopRequested,
                    onStop: onStop,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pill showing the currently active model. Tapping it opens the model
/// selector sheet; the label cross-fades when the selection changes.
class _ModelPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _ModelPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    return PressableScale(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: AnimatedContainer(
            duration: _kBarAnimDuration,
            curve: _kBarAnimCurve,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: palette.accent.withValues(alpha: 0.28),
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 13,
                  color: palette.accent,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: AnimatedSwitcher(
                    duration: _kBarAnimDuration,
                    switchInCurve: _kBarAnimCurve,
                    switchOutCurve: MotionCurves.exit,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [...previous, ?current],
                    ),
                    child: Text(
                      label,
                      key: ValueKey(label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: palette.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: palette.accent.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingFilesPanel extends StatelessWidget {
  final List<ComposerAttachment> attachments;
  final ValueChanged<int>? onRemove;
  final VoidCallback? onClear;
  final String? status;
  final double progress;
  final bool busy;
  final VoidCallback? onCancel;

  const _PendingFilesPanel({
    required this.attachments,
    this.onRemove,
    this.onClear,
    this.status,
    this.progress = 0,
    this.busy = false,
    this.onCancel,
  });

  String _formatSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    final strings = OsiaL10n.of(context);
    final total = attachments.fold<int>(0, (sum, file) => sum + file.byteSize);
    return Semantics(
      container: true,
      label:
          '${attachments.length} ${strings.attachmentHeading}, ${_formatSize(total)}',
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
        decoration: BoxDecoration(
          color: palette.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: palette.accent.withValues(alpha: 0.35),
            width: 0.6,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.attach_file_rounded,
                  size: 16,
                  color: palette.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${attachments.length}/10 • ${_formatSize(total)} / 20 MiB',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!busy && attachments.length > 1 && onClear != null)
                  TextButton(
                    onPressed: onClear,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      strings.attachmentClear,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
            if (attachments.isNotEmpty)
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.20,
                  ),
                  child: SingleChildScrollView(
                    key: const Key('attachment-list'),
                    primary: false,
                    child: Column(
                      children: [
                        for (var index = 0; index < attachments.length; index++)
                          Semantics(
                            label:
                                '${attachments[index].displayName}, ${_formatSize(attachments[index].byteSize)}',
                            child: Row(
                              children: [
                                const SizedBox(width: 22),
                                Expanded(
                                  child: Text(
                                    attachments[index].displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.textPrimary.withValues(
                                        alpha: 0.9,
                                      ),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _formatSize(attachments[index].byteSize),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.textMuted,
                                  ),
                                ),
                                if (!busy)
                                  Semantics(
                                    button: true,
                                    label:
                                        '${strings.attachmentRemove} ${attachments[index].displayName}',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: onRemove == null
                                          ? null
                                          : () => onRemove!(index),
                                      child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (status != null && status!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      label: status,
                      value: '${(progress.clamp(0.0, 1.0) * 100).round()}%',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            status!,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.accent,
                            ),
                          ),
                          const SizedBox(height: 3),
                          if (busy)
                            LinearProgressIndicator(
                              value: progress > 0
                                  ? progress.clamp(0.0, 1.0)
                                  : null,
                              minHeight: 3,
                              color: palette.accent,
                              backgroundColor: palette.border.withValues(
                                alpha: 0.35,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (busy && onCancel != null)
                    TextButton(
                      onPressed: onCancel,
                      child: Text(
                        strings.cancel,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  const _GlassIconButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    final btn = InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(icon, size: 20, color: palette.textMuted),
      ),
    );
    return PressableScale(
      child: tooltip == null ? btn : Tooltip(message: tooltip!, child: btn),
    );
  }
}

class _GlassMicButton extends StatefulWidget {
  final bool isRecording;
  final bool enabled;
  final VoidCallback onTap;
  const _GlassMicButton({
    required this.isRecording,
    this.enabled = true,
    required this.onTap,
  });

  @override
  State<_GlassMicButton> createState() => _GlassMicButtonState();
}

class _GlassMicButtonState extends State<_GlassMicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: MotionDurations.pulse);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _GlassMicButton old) {
    super.didUpdateWidget(old);
    if (widget.isRecording != old.isRecording) _syncPulse();
  }

  /// Run the recording-glow pulse only while recording and motion is allowed.
  /// Under reduced motion, hold a steady (non-pulsing) glow so the recording
  /// state is still visible without continuous animation.
  void _syncPulse() {
    if (widget.isRecording && !_reduced) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = (widget.isRecording && _reduced) ? 0.5 : 0.0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    // Glyph swaps instantly between mic and stop — no cross-fade — so toggling
    // recording paints the new icon/color immediately. Built once and threaded
    // through AnimatedBuilder's `child` so the pulse only repaints the glow.
    final glyph = Icon(
      widget.isRecording ? Icons.stop_rounded : Icons.mic_none_rounded,
      size: 20,
      color: widget.isRecording ? palette.accent : palette.textMuted,
    );
    return PressableScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedBuilder(
          animation: _pulse,
          child: glyph,
          builder: (context, child) {
            final glow = widget.isRecording ? 0.3 + 0.4 * _pulse.value : 0.0;
            // Plain Container: the fill colour is chosen directly from
            // isRecording, so the grey ↔ accent change paints immediately (no
            // morph). Only the recording glow keeps pulsing.
            return Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.isRecording
                    ? palette.accent.withValues(alpha: 0.18)
                    : Colors.transparent,
                boxShadow: widget.isRecording
                    ? [
                        BoxShadow(
                          color: palette.accent.withValues(alpha: glow),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: child,
            );
          },
        ),
      ),
    );
  }
}

class _GlassSendButton extends StatelessWidget {
  final bool active;
  final VoidCallback onTap;
  final bool stopMode;
  final bool stopRequested;
  final VoidCallback? onStop;
  const _GlassSendButton({
    required this.active,
    required this.onTap,
    required this.stopMode,
    required this.stopRequested,
    required this.onStop,
  });

  /// Rounded-square corner radius — a soft square rather than a full circle.
  static final BorderRadius _shape = BorderRadius.circular(14);

  @override
  Widget build(BuildContext context) {
    final palette = OsiaTheme.of(context);
    final strings = OsiaL10n.of(context);
    final stopEnabled = stopMode && !stopRequested && onStop != null;
    final buttonEnabled = stopMode ? stopEnabled : active;
    final buttonColor = stopMode
        ? palette.accent
        : active
        ? palette.accent
        : palette.border.withValues(alpha: 0.4);
    final foreground = buttonEnabled || stopRequested
        ? (palette.isDark ? palette.background : Colors.white)
        : palette.textMuted;
    final label = stopMode
        ? (strings.languageCode == 'fr' ? 'Arrêter' : 'Stop')
        : (strings.languageCode == 'fr' ? 'Envoyer' : 'Send');
    // Plain Container: the fill colour is chosen directly from `active`, so the
    // button goes accent ↔ grey instantly (no morph) when text is typed or
    // cleared / the message is sent. Rounded-square shape (radius 14) unchanged.
    final btn = Container(
      key: ValueKey(stopMode ? 'composer-stop-button' : 'composer-send-button'),
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: buttonColor,
        borderRadius: _shape,
        boxShadow: buttonEnabled || stopRequested
            ? [
                BoxShadow(
                  color: palette.accent.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: InkWell(
        borderRadius: _shape,
        onTap: buttonEnabled ? (stopMode ? onStop : onTap) : null,
        child: Center(
          child: stopRequested
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(foreground),
                  ),
                )
              : Icon(
                  stopMode ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                  size: 20,
                  color: foreground,
                ),
        ),
      ),
    );
    // Always wrap (stable identity) but only respond to presses while active —
    // a disabled send button shouldn't squeeze, and toggling active mustn't
    // tear down the press controller mid-tap.
    return Semantics(
      button: true,
      enabled: buttonEnabled,
      label: label,
      child: PressableScale(enabled: buttonEnabled, child: btn),
    );
  }
}
