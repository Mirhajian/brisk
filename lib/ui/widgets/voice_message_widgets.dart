import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/voice_message_service.dart';
import '../design/design_system.dart';

/// Formats a media duration as `MM:SS` (or `H:MM:SS` if >= 1 hour), with
/// Persian digits (`۰-۹`) when [isPersian] is `true`.
String formatBriskMediaDuration(Duration duration, {required bool isPersian}) {
  final safeSeconds = duration.isNegative ? 0 : duration.inSeconds;
  final hours = safeSeconds ~/ 3600;
  final minutes = (safeSeconds % 3600) ~/ 60;
  final seconds = safeSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  final raw = hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  return BriskDigits.localize(raw, isPersian: isPersian);
}

/// Formats a voice playback speed pill (`1×`, `1.5×`, `2×`) with Persian
/// digits (`۱×`, `۱.۵×`, `۲×`) when [isPersian] is `true`.
String formatBriskPlaybackSpeed(double speed, {required bool isPersian}) {
  final isWhole = (speed - speed.roundToDouble()).abs() < 0.01;
  final numStr = isWhole ? '${speed.round()}' : speed.toStringAsFixed(1);
  return BriskDigits.localize('$numStr×', isPersian: isPersian);
}

/// Inline composer bar displayed while recording a voice message.
///
/// Features live waveform bars, elapsed timer (Persian digits in FA),
/// hold/lock indicator, pause/resume when locked, cancel (deletes temp audio
/// immediately), and send button. Zero `BackdropFilter`, full EN/FA + RTL.
class BriskVoiceRecorderBar extends StatelessWidget {
  const BriskVoiceRecorderBar({
    super.key,
    required this.service,
    this.isRtl = false,
    this.onCancel,
    this.onSend,
    this.onLock,
  });

  final VoiceMessageService service;
  final bool isRtl;
  final Future<void> Function()? onCancel;
  final Future<void> Function(RecordedVoiceNote note)? onSend;
  final VoidCallback? onLock;

  static const Key cancelButtonKey = Key('brisk_voice_recorder_cancel');
  static const Key lockButtonKey = Key('brisk_voice_recorder_lock');
  static const Key pauseResumeButtonKey =
      Key('brisk_voice_recorder_pause_resume');
  static const Key sendButtonKey = Key('brisk_voice_recorder_send');
  static const Key timerTextKey = Key('brisk_voice_recorder_timer');

  Future<void> _handleCancel() async {
    if (onCancel != null) {
      await onCancel!();
    } else {
      await service.cancelRecording();
    }
  }

  Future<void> _handleSend() async {
    final note = await service.stopAndCollectRecording();
    if (note != null && onSend != null) {
      await onSend!(note);
    }
  }

  void _handleLock() {
    if (onLock != null) {
      onLock!();
    } else {
      service.lockRecording();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final isPaused = service.isRecordingPaused;
          final isLocked = service.isRecordingLocked;
          final durationText = formatBriskMediaDuration(
            service.recordingDuration,
            isPersian: isRtl,
          );
          final cancelLabel = isRtl ? 'لغو' : 'Cancel';
          final sendLabel = isRtl ? 'ارسال پیام صوتی' : 'Send voice message';
          final lockLabel = isLocked
              ? (isRtl ? 'قفل‌شده' : 'Locked')
              : (isRtl ? 'قفل ضبط' : 'Lock recording');
          final pauseResumeLabel = isPaused
              ? (isRtl ? 'ادامه ضبط' : 'Resume recording')
              : (isRtl ? 'توقف موقت' : 'Pause recording');

          return Container(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: BriskRadius.lg,
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            child: Row(
              children: <Widget>[
                // Cancel button
                Tooltip(
                  message: cancelLabel,
                  child: IconButton(
                    key: cancelButtonKey,
                    onPressed: _handleCancel,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      LucideIcons.trash2,
                      size: 18,
                      color: c.statusDangerText,
                    ),
                    tooltip: cancelLabel,
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp4),
                // Live indicator dot + tabular timer
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: isPaused ? c.statusWarning : c.statusDanger,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Text(
                  durationText,
                  key: timerTextKey,
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: c.textPrimary,
                    weight: FontWeight.w600,
                    tabular: true,
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp12),
                // Live waveform bar strip
                Expanded(
                  child: SizedBox(
                    height: 28,
                    child: CustomPaint(
                      painter: _VoiceWaveformPainter(
                        bars: service.liveWaveform.isEmpty
                            ? const <double>[
                                0.14,
                                0.22,
                                0.16,
                                0.26,
                                0.18,
                                0.14,
                                0.20,
                                0.15,
                                0.24,
                                0.16,
                                0.19,
                                0.14,
                              ]
                            : service.liveWaveform.length > 32
                                ? service.liveWaveform.sublist(
                                    service.liveWaveform.length - 32,
                                  )
                                : service.liveWaveform,
                        progress: 1.0,
                        activeColor:
                            isPaused ? c.textMuted : c.brandPrimary,
                        inactiveColor: c.borderStrong,
                        isRtl: isRtl,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp8),
                // Lock button / Locked indicator
                InkWell(
                  key: lockButtonKey,
                  borderRadius: BriskRadius.full,
                  onTap: isLocked ? null : _handleLock,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp8,
                      vertical: BriskSpacing.sp4,
                    ),
                    decoration: BoxDecoration(
                      color: isLocked ? c.brandSubtle : c.surface2,
                      borderRadius: BriskRadius.full,
                      border: Border.all(
                        color: isLocked ? c.borderSelected : c.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          isLocked ? LucideIcons.lock : LucideIcons.lockOpen,
                          size: 14,
                          color: isLocked ? c.brandText : c.textSecondary,
                        ),
                        const SizedBox(width: BriskSpacing.sp4),
                        Text(
                          lockLabel,
                          style: BriskType.micro(
                            color: isLocked ? c.brandText : c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isLocked) ...<Widget>[
                  const SizedBox(width: BriskSpacing.sp4),
                  Tooltip(
                    message: pauseResumeLabel,
                    child: IconButton(
                      key: pauseResumeButtonKey,
                      onPressed: isPaused
                          ? service.resumeRecording
                          : service.pauseRecording,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isPaused ? LucideIcons.mic : LucideIcons.pause,
                        size: 18,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: BriskSpacing.sp8),
                // Send voice message button
                Semantics(
                  button: true,
                  label: sendLabel,
                  child: Tooltip(
                    message: sendLabel,
                    child: Material(
                      color: c.brandPrimary,
                      shape: const CircleBorder(),
                      child: InkWell(
                        key: sendButtonKey,
                        customBorder: const CircleBorder(),
                        onTap: _handleSend,
                        child: Padding(
                          padding: const EdgeInsets.all(BriskSpacing.sp8),
                          child: Icon(
                            LucideIcons.sendHorizontal,
                            size: 18,
                            color: c.brandOnPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Inline voice message player bubble with circular play/pause button,
/// tappable & draggable waveform scrubber, elapsed/total duration (Persian
/// digits in FA), and `1×` / `1.5×` / `2×` speed pill.
///
/// Zero `BackdropFilter`; adapts foreground/background contrast cleanly for
/// both outgoing (`isOwn == true`) and incoming (`isOwn == false`) bubbles.
class BriskVoiceMessageBubble extends StatefulWidget {
  const BriskVoiceMessageBubble({
    super.key,
    required this.messageId,
    required this.service,
    required this.onLoadBytes,
    required this.accountId,
    required this.roomId,
    required this.duration,
    this.waveform = const <double>[],
    this.isOwn = false,
    this.isRtl = false,
    this.mimeType = 'audio/mp4',
    this.extension = 'm4a',
    this.scrubOnDispose = true,
  });

  final String messageId;
  final VoiceMessageService service;
  final Future<Uint8List> Function() onLoadBytes;
  final String accountId;
  final String roomId;
  final Duration duration;
  final List<double> waveform;
  final bool isOwn;
  final bool isRtl;
  final String? mimeType;
  final String? extension;
  final bool scrubOnDispose;

  static const Key playPauseButtonKey = Key('brisk_voice_bubble_play_pause');
  static const Key waveformScrubberKey = Key('brisk_voice_bubble_scrubber');
  static const Key speedPillKey = Key('brisk_voice_bubble_speed');
  static const Key durationTextKey = Key('brisk_voice_bubble_duration');

  @override
  State<BriskVoiceMessageBubble> createState() =>
      _BriskVoiceMessageBubbleState();
}

class _BriskVoiceMessageBubbleState extends State<BriskVoiceMessageBubble> {
  static const List<double> _defaultWaveform = <double>[
    0.22,
    0.40,
    0.65,
    0.50,
    0.82,
    0.92,
    0.58,
    0.44,
    0.72,
    0.86,
    0.64,
    0.36,
    0.52,
    0.78,
    0.90,
    0.62,
    0.48,
    0.70,
    0.54,
    0.34,
    0.60,
    0.80,
    0.46,
    0.28,
  ];

  @override
  void dispose() {
    if (widget.scrubOnDispose) {
      unawaited(widget.service.disposePlayer(widget.messageId));
    }
    super.dispose();
  }

  List<double> get _bars =>
      widget.waveform.isEmpty ? _defaultWaveform : widget.waveform;

  Future<void> _handleTogglePlay() async {
    await widget.service.togglePlay(
      messageId: widget.messageId,
      loadBytes: widget.onLoadBytes,
      accountId: widget.accountId,
      roomId: widget.roomId,
      mimeType: widget.mimeType,
      extension: widget.extension,
      knownDuration: widget.duration,
    );
  }

  void _scrubAt(double localDx, double width, Duration totalDuration) {
    if (width <= 0 || totalDuration <= Duration.zero) return;
    final rawRatio = (localDx / width).clamp(0.0, 1.0);
    final ratio = widget.isRtl ? (1.0 - rawRatio) : rawRatio;
    final target = Duration(
      milliseconds: (totalDuration.inMilliseconds * ratio).round(),
    );
    unawaited(widget.service.seek(widget.messageId, target));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final bgColor = widget.isOwn ? c.bubbleOutgoing : c.bubbleIncoming;
    final primaryFg = widget.isOwn ? c.bubbleOutgoingText : c.textPrimary;
    final metaFg = widget.isOwn ? c.bubbleOutgoingMeta : c.textMuted;
    final playBtnBg =
        widget.isOwn ? c.bubbleOutgoingText : c.brandPrimary;
    final playBtnFg =
        widget.isOwn ? c.bubbleOutgoing : c.brandOnPrimary;
    final activeWave =
        widget.isOwn ? c.bubbleOutgoingText : c.brandPrimary;
    final inactiveWave = widget.isOwn
        ? c.bubbleOutgoingMeta.withValues(alpha: 0.45)
        : c.borderStrong;
    final pillBg = widget.isOwn
        ? c.bubbleOutgoingQuoteBg
        : c.surface2;
    final pillBorder = widget.isOwn
        ? c.bubbleOutgoingQuoteBorder
        : c.borderSubtle;

    return Directionality(
      textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          final track = widget.service.trackStateFor(
            widget.messageId,
            fallbackDuration: widget.duration,
          );
          final totalDuration =
              track.duration > Duration.zero ? track.duration : widget.duration;
          final elapsedText = formatBriskMediaDuration(
            track.position,
            isPersian: widget.isRtl,
          );
          final totalText = formatBriskMediaDuration(
            totalDuration,
            isPersian: widget.isRtl,
          );
          final speedText = formatBriskPlaybackSpeed(
            track.playbackSpeed,
            isPersian: widget.isRtl,
          );
          final playLabel = track.isPlaying
              ? (widget.isRtl ? 'توقف صدا' : 'Pause voice message')
              : (widget.isRtl ? 'پخش صدا' : 'Play voice message');
          final speedTooltip =
              widget.isRtl ? 'تغییر سرعت پخش' : 'Change playback speed';

          return Container(
            constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BriskRadius.lg,
              border: widget.isOwn
                  ? null
                  : Border.all(color: c.borderSubtle, width: 1.0),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    // Circular Play / Pause button
                    Semantics(
                      button: true,
                      label: playLabel,
                      child: Tooltip(
                        message: playLabel,
                        child: Material(
                          color: playBtnBg,
                          shape: const CircleBorder(),
                          child: InkWell(
                            key: BriskVoiceMessageBubble.playPauseButtonKey,
                            customBorder: const CircleBorder(),
                            onTap: _handleTogglePlay,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: track.isLoading
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.0,
                                          color: playBtnFg,
                                        ),
                                      )
                                    : Icon(
                                        track.isPlaying
                                            ? LucideIcons.pause
                                            : LucideIcons.play,
                                        size: 18,
                                        color: playBtnFg,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp12),
                    // Waveform scrubber + duration + speed pill
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final width = constraints.maxWidth;
                              return GestureDetector(
                                key:
                                    BriskVoiceMessageBubble.waveformScrubberKey,
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (details) => _scrubAt(
                                  details.localPosition.dx,
                                  width,
                                  totalDuration,
                                ),
                                onHorizontalDragUpdate: (details) => _scrubAt(
                                  details.localPosition.dx,
                                  width,
                                  totalDuration,
                                ),
                                child: SizedBox(
                                  height: 28,
                                  width: width,
                                  child: CustomPaint(
                                    painter: _VoiceWaveformPainter(
                                      bars: _bars,
                                      progress: track.progress,
                                      activeColor: activeWave,
                                      inactiveColor: inactiveWave,
                                      isRtl: widget.isRtl,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: BriskSpacing.sp4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              Text(
                                '$elapsedText / $totalText',
                                key: BriskVoiceMessageBubble.durationTextKey,
                                style: BriskType.micro(
                                  isPersian: widget.isRtl,
                                  color: metaFg,
                                  tabular: true,
                                ),
                              ),
                              Tooltip(
                                message: speedTooltip,
                                child: InkWell(
                                  key: BriskVoiceMessageBubble.speedPillKey,
                                  borderRadius: BriskRadius.full,
                                  onTap: () => widget.service.cyclePlaybackSpeed(
                                    messageId: widget.messageId,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: BriskSpacing.sp8,
                                      vertical: BriskSpacing.sp2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: pillBg,
                                      borderRadius: BriskRadius.full,
                                      border: Border.all(
                                        color: pillBorder,
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Text(
                                      speedText,
                                      style: BriskType.micro(color: primaryFg)
                                          .copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (track.status == VoicePlaybackStatus.error) ...<Widget>[
                  const SizedBox(height: BriskSpacing.sp4),
                  Text(
                    widget.isRtl
                        ? 'پخش پیام صوتی با خطا مواجه شد.'
                        : 'Could not play voice message.',
                    style: BriskType.micro(
                      color: widget.isOwn
                          ? c.bubbleOutgoingMeta
                          : c.statusDangerText,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VoiceWaveformPainter extends CustomPainter {
  const _VoiceWaveformPainter({
    required this.bars,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.isRtl,
  });

  final List<double> bars;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final bool isRtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0 || size.height <= 0) return;
    final count = bars.length;
    final step = size.width / count;
    final barWidth = math.max(2.0, math.min(3.5, step * 0.56));
    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.fill;
    final inactivePaint = Paint()
      ..color = inactiveColor
      ..style = PaintingStyle.fill;

    for (var i = 0; i < count; i++) {
      final amp = bars[i].clamp(0.08, 1.0);
      final barHeight = math.max(4.0, amp * (size.height - 4.0));
      final top = (size.height - barHeight) / 2.0;
      final visualIndex = isRtl ? (count - 1 - i) : i;
      final left = visualIndex * step + (step - barWidth) / 2.0;
      final barRatio = (i + 1) / count;
      final isPlayed = progress > 0 && barRatio <= progress + 0.0001;
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, barWidth, barHeight),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rrect, isPlayed ? activePaint : inactivePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceWaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.isRtl != isRtl ||
        oldDelegate.bars.length != bars.length ||
        !listEquals(oldDelegate.bars, bars);
  }
}
