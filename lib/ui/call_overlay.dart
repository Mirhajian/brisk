import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/theme.dart';
import '../services/call_controller.dart';
import '../services/call_models.dart';

class CallOverlayLayer extends StatefulWidget {
  const CallOverlayLayer({super.key, required this.callController});

  final CallController callController;

  @override
  State<CallOverlayLayer> createState() => _CallOverlayLayerState();
}

class _CallOverlayLayerState extends State<CallOverlayLayer> {
  Offset _pipOffset = const Offset(20, 20);
  bool _drawingBoardOpen = false;
  bool _reactionPickerOpen = false;
  final List<_AnnotationStroke> _strokes = [];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.callController,
      builder: (_, _) {
        final call = widget.callController;
        if (call.phase == CallPhase.idle) {
          _drawingBoardOpen = false;
          _reactionPickerOpen = false;
          _strokes.clear();
          return const SizedBox.shrink();
        }

        if (call.phase == CallPhase.incomingRinging) {
          return _IncomingCallBanner(call: call);
        }

        if (call.phase == CallPhase.error) {
          return Positioned(
            top: 16,
            right: 16,
            child: Material(
              color: Colors.redAccent,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Text(
                        call.errorMessage ?? 'Call error',
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white, size: 16),
                      onPressed: call.hangUp,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        if (!call.stageExpanded) {
          return _ActiveCallMiniBar(call: call);
        }

        return _FullCallStage(
          call: call,
          pipOffset: _pipOffset,
          drawingBoardOpen: _drawingBoardOpen,
          reactionPickerOpen: _reactionPickerOpen,
          strokes: _strokes,
          onToggleDrawingBoard: () => setState(() {
            _drawingBoardOpen = !_drawingBoardOpen;
            if (_drawingBoardOpen) _reactionPickerOpen = false;
          }),
          onCloseDrawingBoard: () => setState(() => _drawingBoardOpen = false),
          onToggleReactionPicker: () => setState(() {
            _reactionPickerOpen = !_reactionPickerOpen;
          }),
          onPickReaction: (emoji) {
            call.sendReaction(emoji);
            setState(() => _reactionPickerOpen = false);
          },
          onAddStroke: (stroke) => setState(() => _strokes.add(stroke)),
          onUndoStroke: () => setState(() {
            if (_strokes.isNotEmpty) _strokes.removeLast();
          }),
          onClearStrokes: () => setState(_strokes.clear),
          onPipDrag: (delta) => setState(() {
            _pipOffset = Offset(
              (_pipOffset.dx - delta.dx).clamp(12, 900),
              (_pipOffset.dy - delta.dy).clamp(12, 600),
            );
          }),
        );
      },
    );
  }
}

class _IncomingCallBanner extends StatelessWidget {
  const _IncomingCallBanner({required this.call});
  final CallController call;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Positioned(
      top: 18,
      right: 18,
      child: Material(
        elevation: 12,
        color: p.headerBg,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 340,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.accent.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: p.accent,
                child: Icon(
                  call.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      call.peerName ?? 'Incoming call',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    Text(
                      call.isVideo ? 'Incoming video call…' : 'Incoming voice call…',
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.redAccent),
                icon: const Icon(Icons.call_end_rounded, color: Colors.white, size: 18),
                onPressed: call.declineCall,
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF3CCB7F)),
                icon: Icon(
                  call.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                onPressed: () => call.acceptCall(withVideo: call.isVideo),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActiveCallMiniBar extends StatelessWidget {
  const _ActiveCallMiniBar({required this.call});
  final CallController call;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screenW = MediaQuery.sizeOf(context).width;
    final isNarrow = screenW < 860;
    final topInset = isNarrow ? 34.0 : 10.0;
    return Positioned(
      top: topInset,
      left: 0,
      right: 0,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (screenW - 180).clamp(240.0, 368.0)),
          child: Material(
            elevation: 8,
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: call.toggleStageExpanded,
              child: Container(
                height: 40,
                padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      p.accent,
                      Color.lerp(p.accent, const Color(0xFF1A6ED8), 0.35)!,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: p.accent.withValues(alpha: 0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 17),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${call.peerName ?? "Call"} · ${call.phase == CallPhase.connected ? call.formattedDuration : "Connecting…"}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (call.micMuted) ...[
                      const SizedBox(width: 6),
                      const _MutedBadge(compact: true),
                    ],
                    const SizedBox(width: 6),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      icon: Icon(
                        call.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      onPressed: call.toggleMic,
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      tooltip: call.miniWindowEnabled
                          ? 'Pop out floating window (auto on unfocus: on)'
                          : 'Pop out floating window (auto on unfocus: off)',
                      icon: const Icon(
                        Icons.picture_in_picture_alt_rounded,
                        color: Colors.white,
                        size: 15.5,
                      ),
                      onPressed: call.popOutMiniWindow,
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      icon: const Icon(Icons.call_end_rounded, color: Colors.white, size: 16.5),
                      onPressed: call.hangUp,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

bool _isValidAspect(double ar) => ar.isFinite && ar > 0;

bool _isPortraitAspect(double ar) => _isValidAspect(ar) && ar < 0.85;

String _peerInitial(String? peerName) {
  final s = peerName ?? 'C';
  if (s.isEmpty) return 'C';
  return String.fromCharCode(s.runes.first).toUpperCase();
}

class _FullCallStage extends StatelessWidget {
  const _FullCallStage({
    required this.call,
    required this.pipOffset,
    required this.drawingBoardOpen,
    required this.reactionPickerOpen,
    required this.strokes,
    required this.onToggleDrawingBoard,
    required this.onCloseDrawingBoard,
    required this.onToggleReactionPicker,
    required this.onPickReaction,
    required this.onAddStroke,
    required this.onUndoStroke,
    required this.onClearStrokes,
    required this.onPipDrag,
  });

  final CallController call;
  final Offset pipOffset;
  final bool drawingBoardOpen;
  final bool reactionPickerOpen;
  final List<_AnnotationStroke> strokes;
  final VoidCallback onToggleDrawingBoard;
  final VoidCallback onCloseDrawingBoard;
  final VoidCallback onToggleReactionPicker;
  final ValueChanged<String> onPickReaction;
  final ValueChanged<_AnnotationStroke> onAddStroke;
  final VoidCallback onUndoStroke;
  final VoidCallback onClearStrokes;
  final ValueChanged<Offset> onPipDrag;

  Color _qualityColor(NetworkQuality q) => switch (q) {
        NetworkQuality.excellent => const Color(0xFF3CCB7F),
        NetworkQuality.good => const Color(0xFF8CD156),
        NetworkQuality.fair => Colors.amber,
        NetworkQuality.poor => Colors.redAccent,
        NetworkQuality.unknown => Colors.white54,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Positioned.fill(
      child: Material(
        color: const Color(0xF50B111A),
        child: Stack(
          children: [
            // Adaptive video / screen-share / voice stage
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 62, 16, 94),
                child: ValueListenableBuilder<RTCVideoValue>(
                  valueListenable: call.remoteRenderer,
                  builder: (context, remoteVal, _) {
                    return ValueListenableBuilder<RTCVideoValue>(
                      valueListenable: call.localRenderer,
                      builder: (context, localVal, _) {
                        return _buildStage(
                          context: context,
                          accent: p.accent,
                          remoteVal: remoteVal,
                          localVal: localVal,
                        );
                      },
                    );
                  },
                ),
              ),
            ),
            // Top bar: minimize back to chat browsing, layout switcher, network quality, pop out mini window
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: LayoutBuilder(
                builder: (_, constraints) {
                  final showStats = constraints.maxWidth >= 900;
                  final compactTop = constraints.maxWidth < 680;
                  return Row(
                    children: [
                      if (compactTop)
                        IconButton(
                          tooltip: 'Browse chats',
                          icon: const Icon(Icons.chat_bubble_outline_rounded, color: Colors.white, size: 18),
                          onPressed: call.toggleStageExpanded,
                        )
                      else
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                          label: const Text('Browse chats'),
                          onPressed: call.toggleStageExpanded,
                        ),
                      const Spacer(),
                      if (call.isGroupCall)
                        _GridModeSwitcher(
                          mode: call.gridMode,
                          accent: p.accent,
                          onChanged: call.setGridMode,
                        ),
                      const Spacer(),
                      if (call.phase == CallPhase.connected)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.black45,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.signal_cellular_alt_rounded,
                                size: 14,
                                color: _qualityColor(call.networkQuality),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                call.formattedDuration,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (showStats && call.mediaStats.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Text(
                                  call.mediaStats,
                                  style: const TextStyle(color: Colors.white60, fontSize: 10.5, fontFamily: 'Menlo'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message: call.miniWindowEnabled
                            ? 'Pop out floating mini window (auto on unfocus: on)'
                            : 'Pop out floating mini window (auto on unfocus: off)',
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
                              onPressed: call.popOutMiniWindow,
                            ),
                            if (call.miniWindowEnabled)
                              Positioned(
                                right: 7,
                                top: 7,
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: p.accent,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: const Color(0xFF0B111A), width: 1.2),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            // Non-fatal in-call warning (e.g. screen-share permission error)
            if (call.errorMessage != null && call.phase == CallPhase.connected)
              Positioned(
                top: 64,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 520),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      call.errorMessage!,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            // Draggable local camera PiP tile when not in Grid or Screen-share dock mode
            if (_shouldShowFloatingPip)
              ValueListenableBuilder<RTCVideoValue>(
                valueListenable: call.localRenderer,
                builder: (_, localVal, _) {
                  final localPortrait = _isPortraitAspect(localVal.aspectRatio);
                  final pipWidth = localPortrait ? 128.0 : 210.0;
                  final pipHeight = localPortrait ? 196.0 : 128.0;
                  final useContain = localPortrait || call.screenSharing;
                  return Positioned(
                    right: pipOffset.dx,
                    bottom: 96 + pipOffset.dy,
                    child: GestureDetector(
                      onPanUpdate: (d) => onPipDrag(d.delta),
                      child: Container(
                        width: pipWidth,
                        height: pipHeight,
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A0F16),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white24),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 18,
                              offset: Offset(0, 8),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RTCVideoView(
                              call.localRenderer,
                              mirror: !call.screenSharing,
                              objectFit: useContain
                                  ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                                  : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                            ),
                            if (call.micMuted)
                              const Positioned(
                                right: 8,
                                top: 8,
                                child: _MutedBadge(compact: true),
                              ),
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: _TileBadge(label: call.screenSharing ? 'Your screen' : 'You'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            // Transparent annotation / drawing board overlay over the stage
            if (drawingBoardOpen)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 62, 16, 94),
                  child: _AnnotationOverlay(
                    strokes: strokes,
                    accent: p.accent,
                    onAddStroke: onAddStroke,
                    onUndo: onUndoStroke,
                    onClear: onClearStrokes,
                    onClose: onCloseDrawingBoard,
                  ),
                ),
              ),
            // Floating emoji reaction bursts
            Positioned.fill(
              child: IgnorePointer(
                child: _ReactionBurstLayer(reactionStream: call.reactionStream),
              ),
            ),
            // Reaction picker popover above bottom call bar
            if (reactionPickerOpen)
              Positioned(
                bottom: 88,
                left: 0,
                right: 0,
                child: Center(
                  child: _ReactionPickerBar(onPick: onPickReaction),
                ),
              ),
            // Bottom control bar
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xD917212B),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white10),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x55000000),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CallControlButton(
                        icon: call.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        label: call.micMuted ? 'Unmute' : 'Mute',
                        active: !call.micMuted,
                        onTap: call.toggleMic,
                      ),
                      const SizedBox(width: 12),
                      if (call.isVideo) ...[
                        _CallControlButton(
                          icon: call.cameraEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
                          label: 'Camera',
                          active: call.cameraEnabled,
                          onTap: call.toggleCamera,
                        ),
                        const SizedBox(width: 12),
                        _CallControlButton(
                          icon: call.screenSharing ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
                          label: call.screenSharing ? 'Stop sharing' : 'Share screen',
                          active: call.screenSharing,
                          onTap: () => _onScreenShareTap(context, call),
                        ),
                        const SizedBox(width: 12),
                        if (call.videoDevices.length > 1) ...[
                          PopupMenuButton<String>(
                            tooltip: 'Switch camera',
                            icon: const Icon(Icons.cameraswitch_rounded, color: Colors.white),
                            onSelected: call.switchVideoDevice,
                            itemBuilder: (_) => [
                              for (final d in call.videoDevices)
                                PopupMenuItem(
                                  value: d.deviceId,
                                  child: Row(
                                    children: [
                                      if (call.selectedVideoInputId == d.deviceId)
                                        const Padding(
                                          padding: EdgeInsets.only(right: 8),
                                          child: Icon(Icons.check_rounded, size: 16),
                                        ),
                                      Expanded(
                                        child: Text(
                                          d.label.isEmpty ? d.deviceId : d.label,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 4),
                        ],
                      ],
                      _CallControlButton(
                        icon: Icons.add_reaction_rounded,
                        label: 'Send reaction',
                        active: !reactionPickerOpen,
                        activeColor: reactionPickerOpen ? p.accent : null,
                        onTap: onToggleReactionPicker,
                      ),
                      const SizedBox(width: 12),
                      _CallControlButton(
                        icon: Icons.draw_rounded,
                        label: drawingBoardOpen ? 'Close drawing board' : 'Drawing board',
                        active: true,
                        activeColor: drawingBoardOpen ? p.accent : null,
                        onTap: onToggleDrawingBoard,
                      ),
                      const SizedBox(width: 12),
                      _CallControlButton(
                        icon: Icons.tune_rounded,
                        label: 'Audio, video & window settings',
                        active: true,
                        onTap: () => _openDevicePickerPopover(context, call),
                      ),
                      const SizedBox(width: 12),
                      IconButton.filled(
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                          padding: const EdgeInsets.all(14),
                        ),
                        icon: const Icon(Icons.call_end_rounded, color: Colors.white),
                        onPressed: call.hangUp,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _hasLocalVideo => (call.isVideo && call.cameraEnabled) || call.screenSharing;
  bool get _hasRemoteVideo => call.hasRemoteStream && (call.isVideo || call.remoteIsScreenSharing);
  bool get _isAnyScreenSharing => call.screenSharing || call.remoteIsScreenSharing;

  bool get _shouldShowFloatingPip {
    if (!_hasLocalVideo) return false;
    if (_isAnyScreenSharing) return false;
    if (call.gridMode == CallGridMode.grid) return false;
    return true;
  }

  Widget _buildStage({
    required BuildContext context,
    required Color accent,
    required RTCVideoValue remoteVal,
    required RTCVideoValue localVal,
  }) {
    final remotePortrait = _isPortraitAspect(remoteVal.aspectRatio);
    final localPortrait = _isPortraitAspect(localVal.aspectRatio);
    final connected = call.phase == CallPhase.connected;

    // 1. Screen share layout: always promote shared screen to primary stage (Contain, never cropped)
    // and dock camera tile(s) cleanly alongside (wide) or below (narrow).
    if (_isAnyScreenSharing) {
      final localIsStage = call.screenSharing;
      final stageTile = _VideoFrameTile(
        renderer: localIsStage ? call.localRenderer : call.remoteRenderer,
        mirror: false,
        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
        label: localIsStage ? 'You are sharing' : '${call.peerName ?? "Peer"} · Screen share',
        leadingIcon: Icons.present_to_all_rounded,
        isMuted: localIsStage ? call.micMuted : call.remoteMuted,
        activeHalo: connected,
        accent: accent,
      );

      final Widget dockTile;
      if (localIsStage) {
        dockTile = _hasRemoteVideo
            ? _VideoFrameTile(
                renderer: call.remoteRenderer,
                mirror: false,
                objectFit: remotePortrait
                    ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                    : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                label: call.peerName ?? 'Peer',
                isMuted: call.remoteMuted,
                activeHalo: connected,
                accent: accent,
              )
            : _AvatarTile(
                peerName: call.peerName ?? 'Call',
                subtitle: _phaseSubtitle(),
                accent: accent,
                isMuted: call.remoteMuted,
                compact: true,
              );
      } else {
        dockTile = _hasLocalVideo
            ? _VideoFrameTile(
                renderer: call.localRenderer,
                mirror: true,
                objectFit: localPortrait
                    ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                    : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                label: 'You',
                isMuted: call.micMuted,
                accent: accent,
              )
            : _AvatarTile(
                peerName: 'You',
                subtitle: call.micMuted ? 'Muted' : 'Mic active',
                accent: accent,
                isMuted: call.micMuted,
                compact: true,
              );
      }

      return LayoutBuilder(
        builder: (_, constraints) {
          final wide = constraints.maxWidth >= 860;
          if (wide) {
            return Row(
              children: [
                Expanded(child: stageTile),
                const SizedBox(width: 14),
                SizedBox(
                  width: 224,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AspectRatio(
                        aspectRatio: localIsStage
                            ? (remotePortrait ? 3 / 4 : 16 / 10)
                            : (localPortrait ? 3 / 4 : 16 / 10),
                        child: dockTile,
                      ),
                    ],
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: stageTile),
              const SizedBox(height: 12),
              SizedBox(
                height: 118,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: localIsStage
                        ? (remotePortrait ? 3 / 4 : 16 / 10)
                        : (localPortrait ? 3 / 4 : 16 / 10),
                    child: dockTile,
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    // 2. Grid mode: adaptive responsive side-by-side (wide) or stacked (narrow) grid.
    if (call.gridMode == CallGridMode.grid) {
      final remoteWidget = _hasRemoteVideo
          ? _VideoFrameTile(
              renderer: call.remoteRenderer,
              mirror: false,
              objectFit: remotePortrait
                  ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                  : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              label: call.peerName ?? 'Peer',
              isMuted: call.remoteMuted,
              activeHalo: connected,
              accent: accent,
            )
          : _AvatarTile(
              peerName: call.peerName ?? 'Call',
              subtitle: _phaseSubtitle(),
              statusDetail: call.statusDetail,
              accent: accent,
              isMuted: call.remoteMuted,
              activeHalo: connected,
            );

      if (!_hasLocalVideo) {
        return remoteWidget;
      }

      final localWidget = _VideoFrameTile(
        renderer: call.localRenderer,
        mirror: true,
        objectFit: localPortrait
            ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
            : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        label: 'You',
        isMuted: call.micMuted,
        accent: accent,
      );

      return LayoutBuilder(
        builder: (_, constraints) {
          final wide = constraints.maxWidth >= 720;
          if (wide) {
            return Row(
              children: [
                Expanded(child: remoteWidget),
                const SizedBox(width: 14),
                Expanded(child: localWidget),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: remoteWidget),
              const SizedBox(height: 14),
              Expanded(child: localWidget),
            ],
          );
        },
      );
    }

    // 3. No remote video yet: clean voice avatar stage.
    if (!_hasRemoteVideo) {
      return _buildVoicePlaceholder(accent);
    }

    // 4. Smart & Spotlight modes: never crop remote stream (Contain in rounded dark mat frame).
    // When remote is portrait (< 0.85) or spotlight mode, clearly framed with subtle halo.
    return _VideoFrameTile(
      renderer: call.remoteRenderer,
      mirror: false,
      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
      label: call.peerName ?? 'Peer',
      isMuted: call.remoteMuted,
      activeHalo: connected,
      accent: accent,
    );
  }

  String _phaseSubtitle() => switch (call.phase) {
        CallPhase.outgoingRinging => 'Calling…',
        CallPhase.connecting => 'Connecting…',
        CallPhase.reconnecting => 'Reconnecting…',
        CallPhase.connected => call.formattedDuration,
        _ => '',
      };

  Widget _buildVoicePlaceholder(Color accent) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: call.phase == CallPhase.connected
                    ? accent.withValues(alpha: 0.45)
                    : Colors.white12,
                width: 2,
              ),
            ),
            child: CircleAvatar(
              radius: 52,
              backgroundColor: accent,
              child: Text(
                _peerInitial(call.peerName),
                style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            call.peerName ?? 'Call',
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            _phaseSubtitle(),
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          if (call.remoteMuted || call.micMuted) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                if (call.remoteMuted)
                  _MutedBadge(label: '${call.peerName ?? "Peer"} · Muted'),
                if (call.micMuted)
                  const _MutedBadge(label: 'You · Muted'),
              ],
            ),
          ],
          if (call.statusDetail.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              call.statusDetail,
              style: const TextStyle(color: Colors.white38, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _VideoFrameTile extends StatelessWidget {
  const _VideoFrameTile({
    required this.renderer,
    required this.mirror,
    required this.objectFit,
    required this.label,
    required this.accent,
    this.leadingIcon,
    this.isMuted = false,
    this.activeHalo = false,
  });

  final RTCVideoRenderer renderer;
  final bool mirror;
  final RTCVideoViewObjectFit objectFit;
  final String label;
  final Color accent;
  final IconData? leadingIcon;
  final bool isMuted;
  final bool activeHalo;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F16),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: activeHalo ? accent.withValues(alpha: 0.48) : Colors.white12,
          width: activeHalo ? 1.5 : 1,
        ),
        boxShadow: activeHalo
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: 0.16),
                  blurRadius: 20,
                  spreadRadius: 0,
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(
            renderer,
            mirror: mirror,
            objectFit: objectFit,
          ),
          if (isMuted)
            const Positioned(
              right: 12,
              top: 12,
              child: _MutedBadge(),
            ),
          Positioned(
            left: 12,
            bottom: 12,
            child: _TileBadge(label: label, icon: leadingIcon),
          ),
        ],
      ),
    );
  }
}

class _AvatarTile extends StatelessWidget {
  const _AvatarTile({
    required this.peerName,
    required this.subtitle,
    required this.accent,
    this.statusDetail = '',
    this.isMuted = false,
    this.compact = false,
    this.activeHalo = false,
  });

  final String peerName;
  final String subtitle;
  final Color accent;
  final String statusDetail;
  final bool isMuted;
  final bool compact;
  final bool activeHalo;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101824),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: activeHalo ? accent.withValues(alpha: 0.48) : Colors.white12,
          width: activeHalo ? 1.5 : 1,
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: compact ? 24 : 42,
                    backgroundColor: accent,
                    child: Text(
                      _peerInitial(peerName),
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 18 : 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 12),
                  Text(
                    peerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 12.5 : 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: Colors.white60, fontSize: compact ? 11 : 12.5),
                    ),
                  ],
                  if (!compact && statusDetail.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      statusDetail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (isMuted)
            Positioned(
              right: compact ? 8 : 12,
              top: compact ? 8 : 12,
              child: _MutedBadge(compact: compact),
            ),
        ],
      ),
    );
  }
}

class _MutedBadge extends StatelessWidget {
  const _MutedBadge({this.label = 'Muted', this.compact = false});

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: const Color(0xE6DC2626),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x44000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.mic_off_rounded,
            color: Colors.white,
            size: compact ? 10.5 : 12,
          ),
          SizedBox(width: compact ? 3 : 4),
          Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 9.5 : 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _TileBadge extends StatelessWidget {
  const _TileBadge({required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xA6000000),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: Colors.white, size: 12.5),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class _GridModeSwitcher extends StatelessWidget {
  const _GridModeSwitcher({
    required this.mode,
    required this.accent,
    required this.onChanged,
  });

  final CallGridMode mode;
  final Color accent;
  final ValueChanged<CallGridMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildOption(
            value: CallGridMode.smart,
            label: 'Smart',
            icon: Icons.auto_awesome_mosaic_rounded,
          ),
          _buildOption(
            value: CallGridMode.grid,
            label: 'Grid',
            icon: Icons.grid_view_rounded,
          ),
          _buildOption(
            value: CallGridMode.spotlight,
            label: 'Spotlight',
            icon: Icons.center_focus_strong_rounded,
          ),
        ],
      ),
    );
  }

  Widget _buildOption({
    required CallGridMode value,
    required String label,
    required IconData icon,
  }) {
    final selected = mode == value;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => onChanged(value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? accent : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: selected ? Colors.white : Colors.white70),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openDevicePickerPopover(BuildContext context, CallController call) async {
  unawaited(call.refreshDevices());
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black26,
    builder: (ctx) => _DevicePickerPopover(call: call),
  );
}

class _DevicePickerPopover extends StatelessWidget {
  const _DevicePickerPopover({required this.call});

  final CallController call;

  @override
  Widget build(BuildContext context) {
    final accent = context.palette.accent;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 88, left: 16, right: 16),
        child: Material(
          color: const Color(0xF217212B),
          elevation: 18,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 360,
            constraints: const BoxConstraints(maxHeight: 460),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white12),
            ),
            child: ListenableBuilder(
              listenable: call,
              builder: (_, _) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Row(
                        children: [
                          const Icon(Icons.headset_mic_rounded, color: Colors.white, size: 17),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Devices & Window',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh devices',
                            icon: const Icon(Icons.refresh_rounded, color: Colors.white70, size: 18),
                            onPressed: call.refreshDevices,
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: Colors.white10),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _DeviceSection(
                              title: 'Microphone',
                              icon: Icons.mic_rounded,
                              devices: call.audioInputDevices,
                              selectedId: call.selectedAudioInputId,
                              emptyLabel: 'No microphones detected',
                              accent: accent,
                              onSelect: call.selectAudioInput,
                            ),
                            const SizedBox(height: 8),
                            _DeviceSection(
                              title: 'Speaker / Output',
                              icon: Icons.volume_up_rounded,
                              devices: call.audioOutputDevices,
                              selectedId: call.selectedAudioOutputId,
                              emptyLabel: 'Using system default output',
                              accent: accent,
                              onSelect: call.selectAudioOutput,
                            ),
                            if (call.isVideo || call.videoDevices.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              _DeviceSection(
                                title: 'Camera',
                                icon: Icons.videocam_rounded,
                                devices: call.videoDevices,
                                selectedId: call.selectedVideoInputId,
                                emptyLabel: 'No cameras detected',
                                accent: accent,
                                onSelect: call.switchVideoDevice,
                              ),
                            ],
                            const SizedBox(height: 8),
                            const Divider(height: 1, color: Colors.white10),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 10, 6),
                              child: Row(
                                children: [
                                  const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white70, size: 17),
                                  const SizedBox(width: 10),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Floating mini window on unfocus',
                                          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Off by default — opens when switching apps',
                                          style: TextStyle(color: Colors.white54, fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: call.miniWindowEnabled,
                                    activeTrackColor: accent,
                                    onChanged: call.setMiniWindowEnabled,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceSection extends StatelessWidget {
  const _DeviceSection({
    required this.title,
    required this.icon,
    required this.devices,
    required this.selectedId,
    required this.emptyLabel,
    required this.accent,
    required this.onSelect,
  });

  final String title;
  final IconData icon;
  final List<MediaDeviceInfo> devices;
  final String? selectedId;
  final String emptyLabel;
  final Color accent;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(
            children: [
              Icon(icon, color: Colors.white54, size: 13.5),
              const SizedBox(width: 6),
              Text(
                title.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ),
        if (devices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(emptyLabel, style: const TextStyle(color: Colors.white38, fontSize: 12)),
          )
        else
          for (final d in devices)
            InkWell(
              onTap: () => onSelect(d.deviceId),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        d.label.isEmpty ? d.deviceId : d.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selectedId == d.deviceId ? Colors.white : Colors.white70,
                          fontSize: 12.5,
                          fontWeight: selectedId == d.deviceId ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (selectedId == d.deviceId)
                      Icon(Icons.check_rounded, color: accent, size: 16),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class _CallControlButton extends StatelessWidget {
  const _CallControlButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.activeColor,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final bg = activeColor ??
        (active ? Colors.white24 : Colors.orangeAccent.withValues(alpha: 0.85));
    return Tooltip(
      message: label,
      child: IconButton.filled(
        style: IconButton.styleFrom(
          backgroundColor: bg,
          padding: const EdgeInsets.all(12),
        ),
        icon: Icon(icon, color: Colors.white, size: 20),
        onPressed: onTap,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Call Reactions (picker pill + rising/swaying/fading floating bursts)
// ---------------------------------------------------------------------------

const List<String> _callReactionEmojis = ['❤️', '👍', '😂', '🔥', '👏', '🎉'];

class _ReactionPickerBar extends StatelessWidget {
  const _ReactionPickerBar({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xEB17212B),
      elevation: 16,
      borderRadius: BorderRadius.circular(28),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final emoji in _callReactionEmojis)
              InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => onPick(emoji),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  child: Text(
                    emoji,
                    style: const TextStyle(fontSize: 22),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ReactionBurstLayer extends StatefulWidget {
  const _ReactionBurstLayer({required this.reactionStream});

  final Stream<CallReactionBurst> reactionStream;

  @override
  State<_ReactionBurstLayer> createState() => _ReactionBurstLayerState();
}

class _ReactionBurstLayerState extends State<_ReactionBurstLayer> {
  StreamSubscription<CallReactionBurst>? _sub;
  final List<CallReactionBurst> _items = [];

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant _ReactionBurstLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reactionStream != widget.reactionStream) {
      _sub?.cancel();
      _subscribe();
    }
  }

  void _subscribe() {
    _sub = widget.reactionStream.listen((burst) {
      if (!mounted) return;
      setState(() {
        _items.add(burst);
        if (_items.length > 20) {
          _items.removeAt(0);
        }
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (_, constraints) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final item in _items)
              _FloatingReactionItem(
                key: ValueKey(item.id),
                burst: item,
                stageSize: Size(constraints.maxWidth, constraints.maxHeight),
                onComplete: () {
                  if (!mounted) return;
                  setState(() => _items.removeWhere((e) => e.id == item.id));
                },
              ),
          ],
        );
      },
    );
  }
}

class _FloatingReactionItem extends StatefulWidget {
  const _FloatingReactionItem({
    super.key,
    required this.burst,
    required this.stageSize,
    required this.onComplete,
  });

  final CallReactionBurst burst;
  final Size stageSize;
  final VoidCallback onComplete;

  @override
  State<_FloatingReactionItem> createState() => _FloatingReactionItemState();
}

class _FloatingReactionItemState extends State<_FloatingReactionItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2450),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onComplete();
        }
      });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxRise = math.max(220.0, widget.stageSize.height * 0.62);
    final baseLeft = (widget.stageSize.width * widget.burst.horizontalFraction) - 24;

    return AnimatedBuilder(
      animation: _controller,
      builder: (_, child) {
        final t = _controller.value;
        final easedY = Curves.easeOutCubic.transform(t);
        final sway = math.sin(t * math.pi * 2.5) * widget.burst.swayAmplitude;
        final opacity = t < 0.12
            ? (t / 0.12)
            : (t > 0.62 ? (1.0 - (t - 0.62) / 0.38).clamp(0.0, 1.0) : 1.0);
        final scale = t < 0.16
            ? 0.55 + (t / 0.16) * 0.65
            : (t < 0.32 ? 1.2 - ((t - 0.16) / 0.16) * 0.18 : 1.02 - (t - 0.32) * 0.12);

        return Positioned(
          left: baseLeft + sway,
          bottom: 108 + maxRise * easedY,
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: scale,
              child: child,
            ),
          ),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.burst.emoji,
            style: const TextStyle(
              fontSize: 40,
              shadows: [
                Shadow(
                  color: Color(0x88000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
          ),
          if (!widget.burst.isLocal &&
              widget.burst.senderLabel != null &&
              widget.burst.senderLabel!.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                widget.burst.senderLabel!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Drawing Board / Annotation Overlay
// ---------------------------------------------------------------------------

class _AnnotationStroke {
  _AnnotationStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
    required this.isEraser,
  });

  final List<Offset> points;
  final Color color;
  final double strokeWidth;
  final bool isEraser;
}

class _AnnotationOverlay extends StatefulWidget {
  const _AnnotationOverlay({
    required this.strokes,
    required this.accent,
    required this.onAddStroke,
    required this.onUndo,
    required this.onClear,
    required this.onClose,
  });

  final List<_AnnotationStroke> strokes;
  final Color accent;
  final ValueChanged<_AnnotationStroke> onAddStroke;
  final VoidCallback onUndo;
  final VoidCallback onClear;
  final VoidCallback onClose;

  @override
  State<_AnnotationOverlay> createState() => _AnnotationOverlayState();
}

class _AnnotationOverlayState extends State<_AnnotationOverlay> {
  static const List<Color> _palette = [
    Color(0xFFFF4D4F),
    Color(0xFF3B82F6),
    Color(0xFF3CCB7F),
    Color(0xFFF59E0B),
    Color(0xFFFFFFFF),
  ];
  static const List<double> _widths = [2.5, 5.0, 9.5];

  Color _selectedColor = const Color(0xFFFF4D4F);
  double _strokeWidth = 5.0;
  bool _eraserMode = false;
  _AnnotationStroke? _activeStroke;

  void _startStroke(DragStartDetails details) {
    setState(() {
      _activeStroke = _AnnotationStroke(
        points: [details.localPosition],
        color: _selectedColor,
        strokeWidth: _eraserMode ? _strokeWidth * 3.0 : _strokeWidth,
        isEraser: _eraserMode,
      );
    });
  }

  void _updateStroke(DragUpdateDetails details) {
    final active = _activeStroke;
    if (active == null) return;
    setState(() {
      active.points.add(details.localPosition);
    });
  }

  void _endStroke(DragEndDetails _) {
    final active = _activeStroke;
    if (active == null) return;
    widget.onAddStroke(active);
    setState(() {
      _activeStroke = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Subtle dashed-feel border indicating active annotation canvas
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: _startStroke,
              onPanUpdate: _updateStroke,
              onPanEnd: _endStroke,
              child: MouseRegion(
                cursor: _eraserMode
                    ? SystemMouseCursors.cell
                    : SystemMouseCursors.precise,
                child: CustomPaint(
                  painter: _AnnotationPainter(
                    strokes: widget.strokes,
                    activeStroke: _activeStroke,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Compact floating toolbar
        Positioned(
          top: 12,
          left: 0,
          right: 0,
          child: Center(
            child: Material(
              color: const Color(0xE8131C26),
              elevation: 14,
              borderRadius: BorderRadius.circular(24),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.white24),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 4, right: 8),
                        child: Icon(Icons.draw_rounded, color: Colors.white70, size: 16),
                      ),
                      // Color swatches
                      for (final color in _palette)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() {
                              _selectedColor = color;
                              _eraserMode = false;
                            }),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: !_eraserMode && _selectedColor == color
                                      ? widget.accent
                                      : Colors.white38,
                                  width: !_eraserMode && _selectedColor == color ? 2.5 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Container(width: 1, height: 20, color: Colors.white12),
                      const SizedBox(width: 6),
                      // Stroke width selector
                      for (final w in _widths)
                        Tooltip(
                          message: w < 4 ? 'Thin' : (w < 7 ? 'Medium' : 'Thick'),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() => _strokeWidth = w),
                            child: Container(
                              width: 28,
                              height: 28,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _strokeWidth == w ? Colors.white12 : Colors.transparent,
                                shape: BoxShape.circle,
                              ),
                              child: Container(
                                width: w + 3,
                                height: w + 3,
                                decoration: BoxDecoration(
                                  color: _eraserMode ? Colors.white70 : _selectedColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(width: 6),
                      Container(width: 1, height: 20, color: Colors.white12),
                      const SizedBox(width: 4),
                      // Eraser toggle
                      IconButton(
                        tooltip: _eraserMode ? 'Switch to pen' : 'Eraser',
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          backgroundColor: _eraserMode ? widget.accent : Colors.transparent,
                        ),
                        icon: Icon(
                          Icons.auto_fix_normal_rounded,
                          color: _eraserMode ? Colors.white : Colors.white70,
                          size: 17,
                        ),
                        onPressed: () => setState(() => _eraserMode = !_eraserMode),
                      ),
                      // Undo
                      IconButton(
                        tooltip: 'Undo',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.undo_rounded,
                          color: widget.strokes.isNotEmpty ? Colors.white : Colors.white30,
                          size: 17,
                        ),
                        onPressed: widget.strokes.isNotEmpty ? widget.onUndo : null,
                      ),
                      // Clear all
                      IconButton(
                        tooltip: 'Clear all',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: widget.strokes.isNotEmpty ? Colors.white70 : Colors.white30,
                          size: 17,
                        ),
                        onPressed: widget.strokes.isNotEmpty ? widget.onClear : null,
                      ),
                      // Close
                      IconButton(
                        tooltip: 'Close drawing board',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 17),
                        onPressed: widget.onClose,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AnnotationPainter extends CustomPainter {
  const _AnnotationPainter({
    required this.strokes,
    this.activeStroke,
  });

  final List<_AnnotationStroke> strokes;
  final _AnnotationStroke? activeStroke;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    if (activeStroke != null) {
      _paintStroke(canvas, activeStroke!);
    }
    canvas.restore();
  }

  void _paintStroke(Canvas canvas, _AnnotationStroke stroke) {
    if (stroke.points.isEmpty) return;
    final paint = Paint()
      ..color = stroke.isEraser ? Colors.transparent : stroke.color
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..blendMode = stroke.isEraser ? BlendMode.clear : BlendMode.srcOver;

    if (stroke.points.length == 1) {
      canvas.drawCircle(
        stroke.points.first,
        stroke.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
      return;
    }

    final path = Path()..moveTo(stroke.points.first.dx, stroke.points.first.dy);
    for (int i = 1; i < stroke.points.length - 1; i++) {
      final p0 = stroke.points[i];
      final p1 = stroke.points[i + 1];
      path.quadraticBezierTo(p0.dx, p0.dy, (p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
    }
    path.lineTo(stroke.points.last.dx, stroke.points.last.dy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _AnnotationPainter oldDelegate) => true;
}

Future<void> _onScreenShareTap(BuildContext context, CallController call) async {
  if (call.screenSharing) {
    await call.toggleScreenShare();
    return;
  }
  final chosen = await showDialog<DesktopCapturerSource>(
    context: context,
    builder: (ctx) => _ScreenSourcePickerDialog(call: call),
  );
  if (chosen != null) {
    await call.toggleScreenShare(selectedSource: chosen);
  }
}

class _ScreenSourcePickerDialog extends StatefulWidget {
  const _ScreenSourcePickerDialog({required this.call});
  final CallController call;

  @override
  State<_ScreenSourcePickerDialog> createState() => _ScreenSourcePickerDialogState();
}

class _ScreenSourcePickerDialogState extends State<_ScreenSourcePickerDialog> {
  bool _showWindows = false;
  late Future<List<DesktopCapturerSource>> _sourcesFuture;

  @override
  void initState() {
    super.initState();
    _sourcesFuture = widget.call.listScreenSources(includeWindows: false);
  }

  void _toggleWindows(bool value) {
    setState(() {
      _showWindows = value;
      _sourcesFuture = widget.call.listScreenSources(includeWindows: value);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF17212B),
      title: Row(
        children: [
          const Expanded(
            child: Text('Choose screen or window', style: TextStyle(color: Colors.white, fontSize: 16)),
          ),
          TextButton(
            onPressed: () => _toggleWindows(!_showWindows),
            child: Text(_showWindows ? 'Displays only' : 'Show windows'),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 360,
        child: FutureBuilder<List<DesktopCapturerSource>>(
          future: _sourcesFuture,
          builder: (_, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            final sources = snap.data ?? const [];
            if (sources.isEmpty) {
              return const Center(
                child: Text('No shareable sources found.', style: TextStyle(color: Colors.white70)),
              );
            }
            return GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.45,
              ),
              itemCount: sources.length,
              itemBuilder: (_, i) {
                final src = sources[i];
                final thumb = src.thumbnail;
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => Navigator.of(context).pop(src),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E1621),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white24),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        Expanded(
                          child: thumb != null && thumb.isNotEmpty
                              ? Image.memory(thumb, fit: BoxFit.cover, width: double.infinity)
                              : Icon(
                                  src.type == SourceType.Screen
                                      ? Icons.monitor_rounded
                                      : Icons.window_rounded,
                                  color: Colors.white54,
                                  size: 40,
                                ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          child: Text(
                            src.name.isEmpty ? (src.type == SourceType.Screen ? 'Display' : 'Window') : src.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 11.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
