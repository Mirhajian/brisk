import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../platform/call_device_power_service.dart';
import '../services/call_controller.dart';
import '../services/call_diagnostics_service.dart';
import '../services/call_models.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'widgets/motion.dart';

class CallOverlayLayer extends StatefulWidget {
  const CallOverlayLayer({
    super.key,
    required this.callController,
    this.appController,
    this.powerService,
    this.peerDisplayNameOverride,
    this.peerUserIdOverride,
    this.peerAvatarBytesOverride,
    this.localDisplayNameOverride,
    this.localAvatarBytesOverride,
  });

  final CallController callController;
  final AppController? appController;
  final CallDevicePowerService? powerService;
  final String? peerDisplayNameOverride;
  final String? peerUserIdOverride;
  final Uint8List? peerAvatarBytesOverride;
  final String? localDisplayNameOverride;
  final Uint8List? localAvatarBytesOverride;

  @override
  State<CallOverlayLayer> createState() => _CallOverlayLayerState();
}

enum _PinnedTile { none, screen, remote, local }

enum _OneToOneLayout { pip, equalSplit }

enum _PipCorner { topLeft, topRight, bottomLeft, bottomRight }

class _CallStrings {
  const _CallStrings(this.isRtl);

  final bool isRtl;

  static _CallStrings of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl ||
        locale?.languageCode == 'fa';
    return _CallStrings(rtl);
  }

  String get browseChats => isRtl ? 'مشاهده گفتگوها' : 'Browse chats';
  String get equalSplit => isRtl ? 'تقسیم مساوی' : 'Split view';
  String get spotlightPip => isRtl ? 'نمای اصلی' : 'Spotlight';
  String get switchToEqualSplit =>
      isRtl ? 'تغییر به تقسیم مساوی ۵۰/۵۰' : 'Switch to 50/50 equal split';
  String get switchToSpotlight =>
      isRtl ? 'بازگشت به نمای اصلی' : 'Switch to spotlight PiP view';
  String get tapToSwap => isRtl ? 'برای جابه‌جایی ضربه بزنید' : 'Tap to swap';
  String get you => isRtl ? 'شما' : 'You';
  String get peer => isRtl ? 'مخاطب' : 'Peer';
  String get muted => isRtl ? 'بی‌صدا' : 'Muted';
  String get cameraOff => isRtl ? 'دوربین خاموش' : 'Camera off';
  String get remoteVideoOff => isRtl ? 'ویدیو خاموش است' : 'Video off';
  String get incomingCall => isRtl ? 'تماس ورودی' : 'Incoming call';
  String get incomingVideoCall =>
      isRtl ? 'تماس تصویری ورودی…' : 'Incoming video call…';
  String get incomingVoiceCall =>
      isRtl ? 'تماس صوتی ورودی…' : 'Incoming voice call…';
  String get calling => isRtl ? 'در حال تماس…' : 'Calling…';
  String get connecting => isRtl ? 'در حال اتصال…' : 'Connecting…';
  String get reconnecting => isRtl ? 'در حال اتصال مجدد…' : 'Reconnecting…';
  String get yourScreen => isRtl ? 'صفحه شما' : 'Your screen';
  String get youArePresenting =>
      isRtl ? 'در حال اشتراک‌گذاری صفحه هستید' : 'You are presenting';
  String peerPresenting(String name) =>
      isRtl ? '$name در حال اشتراک صفحه است' : '$name is presenting';
  String peerScreenCompact(String name) =>
      isRtl ? '$name · صفحه' : '$name · Screen';
  String peerPresentingFallback(String name) =>
      isRtl ? '$name (اشتراک صفحه)' : '$name (presenting)';
  String get stop => isRtl ? 'توقف' : 'Stop';
  String get connectionDiagnostics =>
      isRtl ? 'وضعیت اتصال و عیب‌یابی' : 'Connection & diagnostics';
  String get networkQuality => isRtl ? 'کیفیت شبکه' : 'Network quality';
  String get callStatus => isRtl ? 'وضعیت تماس' : 'Call status';
  String get duration => isRtl ? 'مدت تماس' : 'Duration';
  String get mediaStream => isRtl ? 'آمار رسانه' : 'Media stream';
  String get txRate => isRtl ? 'ارسال (TX)' : 'TX';
  String get rxRate => isRtl ? 'دریافت (RX)' : 'RX';
  String get jitter => isRtl ? 'جیتر' : 'Jitter';
  String get packetLoss => isRtl ? 'بسته‌های از دست‌رفته' : 'Packet loss';
  String get noLiveStatsYet =>
      isRtl ? 'آمار زنده هنوز در دسترس نیست' : 'No live stream stats yet';
  String get close => isRtl ? 'بستن' : 'Close';

  String qualityName(NetworkQuality q) => switch (q) {
        NetworkQuality.excellent => isRtl ? 'عالی' : 'Excellent',
        NetworkQuality.good => isRtl ? 'خوب' : 'Good',
        NetworkQuality.fair => isRtl ? 'متوسط' : 'Fair',
        NetworkQuality.poor => isRtl ? 'ضعیف' : 'Poor',
        NetworkQuality.unknown => isRtl ? 'نامشخص' : 'Checking…',
      };

  String phaseLabel(CallPhase phase) => switch (phase) {
        CallPhase.outgoingRinging => calling,
        CallPhase.incomingRinging => incomingCall,
        CallPhase.connecting => connecting,
        CallPhase.connected => isRtl ? 'متصل' : 'Connected',
        CallPhase.reconnecting => reconnecting,
        CallPhase.ended => isRtl ? 'پایان‌یافته' : 'Ended',
        CallPhase.error => isRtl ? 'خطا' : 'Error',
        CallPhase.idle => isRtl ? 'آماده' : 'Idle',
      };
}

class _CallOverlayLayerState extends State<CallOverlayLayer> {
  late CallDevicePowerService _powerService;
  bool _drawingBoardOpen = false;
  bool _reactionPickerOpen = false;
  _PinnedTile _pinnedTile = _PinnedTile.none;
  _OneToOneLayout _oneToOneLayout = _OneToOneLayout.pip;
  bool _localIsPrimary = false;
  _PipCorner _pipCorner = _PipCorner.bottomRight;
  Offset? _pipDragPosition;
  _OneToOneLayout? _savedLayoutBeforeScreenShare;
  bool? _savedLocalPrimaryBeforeScreenShare;
  bool _wasPresenting = false;
  final List<_AnnotationStroke> _strokes = [];

  @override
  void initState() {
    super.initState();
    _powerService = widget.powerService ?? CallDevicePowerService();
    widget.callController.addListener(_onCallChanged);
    _reconcileCallState(initial: true);
    _syncPowerState();
  }

  @override
  void didUpdateWidget(covariant CallOverlayLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.powerService != widget.powerService &&
        widget.powerService != null) {
      unawaited(_powerService.releaseAll());
      _powerService = widget.powerService!;
      _syncPowerState();
    }
    if (oldWidget.callController != widget.callController) {
      oldWidget.callController.removeListener(_onCallChanged);
      widget.callController.addListener(_onCallChanged);
      _reconcileCallState(initial: false);
      _syncPowerState();
    }
  }

  @override
  void dispose() {
    widget.callController.removeListener(_onCallChanged);
    unawaited(_powerService.releaseAll());
    super.dispose();
  }

  void _onCallChanged() {
    _reconcileCallState(initial: false);
    _syncPowerState();
  }

  void _reconcileCallState({required bool initial}) {
    final call = widget.callController;
    if (call.phase == CallPhase.idle) {
      _drawingBoardOpen = false;
      _reactionPickerOpen = false;
      _pinnedTile = _PinnedTile.none;
      _oneToOneLayout = _OneToOneLayout.pip;
      _localIsPrimary = false;
      _pipCorner = _PipCorner.bottomRight;
      _pipDragPosition = null;
      _savedLayoutBeforeScreenShare = null;
      _savedLocalPrimaryBeforeScreenShare = null;
      _wasPresenting = false;
      _strokes.clear();
      return;
    }

    final isPresenting = call.screenSharing || call.remoteIsScreenSharing;
    if (initial && isPresenting) {
      _savedLayoutBeforeScreenShare = _oneToOneLayout;
      _savedLocalPrimaryBeforeScreenShare = _localIsPrimary;
      _pinnedTile = _PinnedTile.screen;
    } else if (!_wasPresenting && isPresenting) {
      // Auto-focus screen share as primary stage while saving previous 1:1 state.
      _savedLayoutBeforeScreenShare = _oneToOneLayout;
      _savedLocalPrimaryBeforeScreenShare = _localIsPrimary;
      _pinnedTile = _PinnedTile.screen;
    } else if (_wasPresenting && !isPresenting) {
      // Smoothly restore the user's previous 1:1 layout when screen share stops.
      if (_savedLayoutBeforeScreenShare != null) {
        _oneToOneLayout = _savedLayoutBeforeScreenShare!;
      }
      if (_savedLocalPrimaryBeforeScreenShare != null) {
        _localIsPrimary = _savedLocalPrimaryBeforeScreenShare!;
      }
      _savedLayoutBeforeScreenShare = null;
      _savedLocalPrimaryBeforeScreenShare = null;
      _pinnedTile = _PinnedTile.none;
    }
    _wasPresenting = isPresenting;
  }

  void _syncPowerState() {
    final call = widget.callController;
    unawaited(
      _powerService.syncForCall(
        isInCall: call.isInCall,
        isVideo: call.isVideo,
        screenSharing: call.screenSharing,
        remoteIsScreenSharing: call.remoteIsScreenSharing,
        speakerphoneOn: call.speakerphoneOn,
        selectedAudioOutputId: call.selectedAudioOutputId,
        audioOutputDevices: call.audioOutputDevices,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.callController,
      builder: (_, _) {
        final call = widget.callController;
        if (call.phase == CallPhase.idle) {
          return const SizedBox.shrink();
        }

        final cs = _CallStrings.of(context);
        final identity = _resolveCallIdentity(
          call: call,
          cs: cs,
          appController: widget.appController,
          peerDisplayNameOverride: widget.peerDisplayNameOverride,
          peerUserIdOverride: widget.peerUserIdOverride,
          peerAvatarBytesOverride: widget.peerAvatarBytesOverride,
          localDisplayNameOverride: widget.localDisplayNameOverride,
          localAvatarBytesOverride: widget.localAvatarBytesOverride,
        );

        if (call.phase == CallPhase.incomingRinging) {
          return _IncomingCallBanner(call: call, identity: identity);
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
          return _ActiveCallMiniBar(call: call, identity: identity);
        }

        return _FullCallStage(
          call: call,
          identity: identity,
          oneToOneLayout: _oneToOneLayout,
          localIsPrimary: _localIsPrimary,
          pipCorner: _pipCorner,
          pipDragPosition: _pipDragPosition,
          pinnedTile: _pinnedTile,
          drawingBoardOpen: _drawingBoardOpen,
          reactionPickerOpen: _reactionPickerOpen,
          strokes: _strokes,
          onToggleOneToOneLayout: () => setState(() {
            _oneToOneLayout = _oneToOneLayout == _OneToOneLayout.pip
                ? _OneToOneLayout.equalSplit
                : _OneToOneLayout.pip;
            _pipDragPosition = null;
          }),
          onSwapPrimaryPip: () => setState(() {
            _localIsPrimary = !_localIsPrimary;
          }),
          onPinTile: (tile) => setState(() {
            _pinnedTile = _pinnedTile == tile ? _PinnedTile.none : tile;
          }),
          onPipDragStart: (startPos) {
            _pipDragPosition = startPos;
          },
          onPipDragDelta: (delta, minX, maxX, minY, maxY, fallbackStart) => setState(() {
            final base = _pipDragPosition ?? fallbackStart;
            _pipDragPosition = Offset(
              (base.dx + delta.dx).clamp(minX, maxX),
              (base.dy + delta.dy).clamp(minY, maxY),
            );
          }),
          onPipDragFinish: (stageW, stageH, pipW, pipH, fallbackStart) => setState(() {
            final current = _pipDragPosition ?? fallbackStart;
            final centerX = current.dx + pipW * 0.5;
            final centerY = current.dy + pipH * 0.5;
            final rightHalf = centerX >= stageW * 0.5;
            final bottomHalf = centerY >= stageH * 0.5;
            if (rightHalf && bottomHalf) {
              _pipCorner = _PipCorner.bottomRight;
            } else if (!rightHalf && bottomHalf) {
              _pipCorner = _PipCorner.bottomLeft;
            } else if (rightHalf && !bottomHalf) {
              _pipCorner = _PipCorner.topRight;
            } else {
              _pipCorner = _PipCorner.topLeft;
            }
            _pipDragPosition = null;
          }),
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
        );
      },
    );
  }
}

bool _looksLikeMatrixId(String value) {
  final trimmed = value.trim();
  return trimmed.startsWith('@') && trimmed.contains(':');
}

class _CallParticipantIdentity {
  const _CallParticipantIdentity({
    required this.peerDisplayName,
    this.peerUserId,
    required this.peerAvatarSeed,
    this.peerAvatarBytes,
    this.peerAvatarKey,
    this.peerAvatarLoader,
    required this.localDisplayName,
    this.localUserId,
    required this.localAvatarSeed,
    this.localAvatarBytes,
    this.localAvatarKey,
    this.localAvatarLoader,
  });

  final String peerDisplayName;
  final String? peerUserId;
  final String peerAvatarSeed;
  final Uint8List? peerAvatarBytes;
  final String? peerAvatarKey;
  final Future<Uint8List?> Function()? peerAvatarLoader;

  final String localDisplayName;
  final String? localUserId;
  final String localAvatarSeed;
  final Uint8List? localAvatarBytes;
  final String? localAvatarKey;
  final Future<Uint8List?> Function()? localAvatarLoader;

  /// Full Matrix ID shown as smaller secondary line ONLY when distinct from
  /// [peerDisplayName] (case-insensitive) so it is never duplicated.
  String? get secondaryPeerUserId {
    final id = peerUserId?.trim();
    if (id == null || id.isEmpty) return null;
    if (id.toLowerCase() == peerDisplayName.trim().toLowerCase()) return null;
    return id;
  }

  String? get secondaryLocalUserId {
    final id = localUserId?.trim();
    if (id == null || id.isEmpty) return null;
    if (id.toLowerCase() == localDisplayName.trim().toLowerCase()) return null;
    return id;
  }
}

_CallParticipantIdentity _resolveCallIdentity({
  required CallController call,
  required _CallStrings cs,
  AppController? appController,
  String? peerDisplayNameOverride,
  String? peerUserIdOverride,
  Uint8List? peerAvatarBytesOverride,
  String? localDisplayNameOverride,
  Uint8List? localAvatarBytesOverride,
}) {
  final RoomSummary? room =
      (appController != null && call.roomId != null && call.roomId!.isNotEmpty)
          ? appController.roomById(call.roomId!)
          : null;

  final rawCallPeer = call.peerName?.trim() ?? '';
  final rawRoomName = room?.displayName.trim() ?? '';

  String? resolvedPeerId = peerUserIdOverride?.trim();
  if (resolvedPeerId == null || resolvedPeerId.isEmpty) {
    if (room != null && room.isDirect) {
      resolvedPeerId = appController?.directPeerUserId(room)?.trim() ??
          room.directPeerUserId?.trim();
    }
  }
  if ((resolvedPeerId == null || resolvedPeerId.isEmpty) &&
      _looksLikeMatrixId(rawCallPeer)) {
    resolvedPeerId = rawCallPeer;
  }
  if (resolvedPeerId != null && resolvedPeerId.isEmpty) {
    resolvedPeerId = null;
  }

  String resolvedPeerName;
  if (peerDisplayNameOverride != null &&
      peerDisplayNameOverride.trim().isNotEmpty) {
    resolvedPeerName = peerDisplayNameOverride.trim();
  } else if (rawRoomName.isNotEmpty &&
      (rawCallPeer.isEmpty ||
          (_looksLikeMatrixId(rawCallPeer) &&
              !_looksLikeMatrixId(rawRoomName)))) {
    resolvedPeerName = rawRoomName;
  } else if (rawCallPeer.isNotEmpty) {
    resolvedPeerName = rawCallPeer;
  } else if (rawRoomName.isNotEmpty) {
    resolvedPeerName = rawRoomName;
  } else if (resolvedPeerId != null) {
    resolvedPeerName = resolvedPeerId;
  } else {
    resolvedPeerName = cs.peer;
  }

  final peerAvatarUrl = room?.avatarUrl;
  final peerBytes = peerAvatarBytesOverride ??
      (peerAvatarUrl != null
          ? appController?.cachedAvatarBytes(peerAvatarUrl)
          : null);
  final peerLoader = (peerAvatarBytesOverride == null &&
          peerAvatarUrl != null &&
          appController != null)
      ? () => appController.getAvatarBytes(peerAvatarUrl)
      : null;

  final myProfile = appController?.myProfile;
  final rawLocalName = localDisplayNameOverride?.trim().isNotEmpty == true
      ? localDisplayNameOverride!.trim()
      : (myProfile?.displayName?.trim().isNotEmpty == true
          ? myProfile!.displayName!.trim()
          : cs.you);
  final localUid = appController?.session?.userId;
  final localAvatarUrl = myProfile?.avatarUrl;
  final localBytes = localAvatarBytesOverride ??
      (localAvatarUrl != null
          ? appController?.cachedAvatarBytes(localAvatarUrl)
          : null);
  final localLoader = (localAvatarBytesOverride == null &&
          localAvatarUrl != null &&
          appController != null)
      ? () => appController.getAvatarBytes(localAvatarUrl)
      : null;

  return _CallParticipantIdentity(
    peerDisplayName: resolvedPeerName,
    peerUserId: resolvedPeerId,
    peerAvatarSeed: resolvedPeerId ?? room?.id ?? resolvedPeerName,
    peerAvatarBytes: peerBytes,
    peerAvatarKey: peerAvatarUrl,
    peerAvatarLoader: peerLoader,
    localDisplayName: rawLocalName,
    localUserId: localUid,
    localAvatarSeed: localUid ?? rawLocalName,
    localAvatarBytes: localBytes,
    localAvatarKey: localAvatarUrl,
    localAvatarLoader: localLoader,
  );
}

bool _hasLiveVideoFrame(
  RTCVideoRenderer renderer,
  RTCVideoValue val, {
  bool remoteVideoMuted = false,
}) {
  if (remoteVideoMuted) return false;
  final stream = renderer.srcObject;
  if (stream != null) {
    final tracks = stream.getVideoTracks();
    // Only hide the video if concrete tracks exist and ALL of them are
    // explicitly disabled or muted. On Windows Unified Plan, a remote
    // MediaStreamNative wrapper can briefly report an empty Dart video track
    // list even while C++ FlutterVideoRenderer is actively rendering frames
    // (val.renderVideo && val.width > 0 && val.height > 0).
    if (tracks.isNotEmpty) {
      final anyEnabledUnmuted = tracks.any((t) => t.enabled && t.muted != true);
      if (!anyEnabledUnmuted) return false;
    } else if (!val.renderVideo || val.width <= 0 || val.height <= 0) {
      return false;
    }
  }
  return val.renderVideo && val.width > 0 && val.height > 0;
}

class _IncomingCallBanner extends StatelessWidget {
  const _IncomingCallBanner({
    required this.call,
    required this.identity,
  });
  final CallController call;
  final _CallParticipantIdentity identity;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final cs = _CallStrings.of(context);
    final size = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    final isNarrow = size.width < 860;
    final topOffset = isNarrow ? math.max(18.0, safePadding.top + 10.0) : 18.0;
    final endOffset = isNarrow ? 12.0 : 18.0;
    final bannerWidth = isNarrow ? (size.width - 24.0).clamp(240.0, 360.0) : 360.0;
    final displayName = identity.peerDisplayName;
    final secondaryMxid = identity.secondaryPeerUserId;

    return PositionedDirectional(
      top: topOffset,
      end: endOffset,
      child: Material(
        elevation: 6,
        color: c.elevated,
        borderRadius: BriskRadius.lg,
        child: Container(
          key: const ValueKey('call_incoming_card'),
          width: bannerWidth,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BriskRadius.lg,
            border: Border.all(color: c.brandPrimary.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              BriskAvatar(
                key: const ValueKey('call_incoming_avatar'),
                initials: BriskAvatarHelper.initialsFor(displayName),
                color: BriskAvatarHelper.toneFor(identity.peerAvatarSeed, c),
                size: 46,
                borderColor: c.borderStrong,
                imageBytes: identity.peerAvatarBytes,
                imageKey: identity.peerAvatarKey,
                imageLoader: identity.peerAvatarLoader,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      key: const ValueKey('call_incoming_peer_name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection:
                          _looksLikeMatrixId(displayName) ? TextDirection.ltr : null,
                      style: BriskType.sectionTitle(
                        isPersian: cs.isRtl && !_looksLikeMatrixId(displayName),
                        color: c.textPrimary,
                        weight: FontWeight.w700,
                      ),
                    ),
                    if (secondaryMxid != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        secondaryMxid,
                        key: const ValueKey('call_incoming_peer_mxid'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        style: BriskType.caption(
                          isPersian: false,
                          color: c.textSecondary,
                          tabular: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          call.isVideo ? LucideIcons.video : LucideIcons.phoneIncoming,
                          size: 12.5,
                          color: c.brandText,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            call.isVideo ? cs.incomingVideoCall : cs.incomingVoiceCall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: cs.isRtl,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: c.statusDanger),
                icon: const Icon(LucideIcons.phoneOff, color: Colors.white, size: 18),
                onPressed: call.declineCall,
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: c.statusOnline),
                icon: Icon(
                  call.isVideo ? LucideIcons.video : LucideIcons.phone,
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
  const _ActiveCallMiniBar({
    required this.call,
    required this.identity,
  });
  final CallController call;
  final _CallParticipantIdentity identity;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    final safeTop = MediaQuery.paddingOf(context).top;
    final isNarrow = screenW < 860;
    final cs = _CallStrings.of(context);
    final topInset = isNarrow ? math.max(34.0, safeTop + 10.0) : 10.0;
    final durationText = call.phase == CallPhase.connected
        ? BriskDigits.localize(call.formattedDuration, isPersian: cs.isRtl)
        : cs.connecting;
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
                  color: context.briskColors.brandPrimary,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 17),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${identity.peerDisplayName} · $durationText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: BriskType.fontFamily,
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

class _FullCallStage extends StatelessWidget {
  const _FullCallStage({
    required this.call,
    required this.identity,
    required this.oneToOneLayout,
    required this.localIsPrimary,
    required this.pipCorner,
    required this.pipDragPosition,
    required this.pinnedTile,
    required this.drawingBoardOpen,
    required this.reactionPickerOpen,
    required this.strokes,
    required this.onToggleOneToOneLayout,
    required this.onSwapPrimaryPip,
    required this.onPinTile,
    required this.onPipDragStart,
    required this.onPipDragDelta,
    required this.onPipDragFinish,
    required this.onToggleDrawingBoard,
    required this.onCloseDrawingBoard,
    required this.onToggleReactionPicker,
    required this.onPickReaction,
    required this.onAddStroke,
    required this.onUndoStroke,
    required this.onClearStrokes,
  });

  final CallController call;
  final _CallParticipantIdentity identity;
  final _OneToOneLayout oneToOneLayout;
  final bool localIsPrimary;
  final _PipCorner pipCorner;
  final Offset? pipDragPosition;
  final _PinnedTile pinnedTile;
  final bool drawingBoardOpen;
  final bool reactionPickerOpen;
  final List<_AnnotationStroke> strokes;
  final VoidCallback onToggleOneToOneLayout;
  final VoidCallback onSwapPrimaryPip;
  final ValueChanged<_PinnedTile> onPinTile;
  final ValueChanged<Offset> onPipDragStart;
  final void Function(
    Offset delta,
    double minX,
    double maxX,
    double minY,
    double maxY,
    Offset fallbackStart,
  ) onPipDragDelta;
  final void Function(
    double stageW,
    double stageH,
    double pipW,
    double pipH,
    Offset fallbackStart,
  ) onPipDragFinish;
  final VoidCallback onToggleDrawingBoard;
  final VoidCallback onCloseDrawingBoard;
  final VoidCallback onToggleReactionPicker;
  final ValueChanged<String> onPickReaction;
  final ValueChanged<_AnnotationStroke> onAddStroke;
  final VoidCallback onUndoStroke;
  final VoidCallback onClearStrokes;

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
    final size = MediaQuery.sizeOf(context);
    final cs = _CallStrings.of(context);
    final isPipMode = size.height < 280 || size.width < 280;
    if (isPipMode) {
      final hasRemoteFrame = _hasRemoteVideo &&
          _hasLiveVideoFrame(
            call.remoteRenderer,
            call.remoteRenderer.value,
            remoteVideoMuted: call.remoteVideoMuted,
          );
      final hasLocalFrame =
          _hasLocalCamera && _hasLiveVideoFrame(call.localRenderer, call.localRenderer.value);
      final Widget pipBody;
      if (hasRemoteFrame) {
        pipBody = RTCVideoView(
          call.remoteRenderer,
          mirror: false,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        );
      } else if (hasLocalFrame) {
        pipBody = RTCVideoView(
          call.localRenderer,
          mirror: false,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        );
      } else if (call.screenSharing) {
        pipBody = RTCVideoView(
          call.screenRenderer,
          mirror: false,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
        );
      } else {
        pipBody = _AvatarTile(
          peerName: identity.peerDisplayName,
          avatarSeed: identity.peerAvatarSeed,
          avatarBytes: identity.peerAvatarBytes,
          avatarKeyStr: identity.peerAvatarKey,
          avatarLoader: identity.peerAvatarLoader,
          subtitle: _phaseSubtitle(cs),
          accent: p.accent,
          isMuted: call.remoteMuted,
          compact: true,
          activeHalo: call.phase == CallPhase.connected && !call.remoteMuted,
          showCameraOffPill: call.isVideo,
          isRtl: cs.isRtl,
        );
      }
      return Positioned.fill(
        child: ColoredBox(
          color: const Color(0xFF101724),
          child: pipBody,
        ),
      );
    }

    final safePadding = MediaQuery.paddingOf(context);
    final isNarrow = size.width < 860;
    final isCompact = size.width < 560;
    final safeTop = isNarrow ? safePadding.top : 0.0;
    final safeBottom = isNarrow ? safePadding.bottom : 0.0;
    final stageBottomPad = (isCompact ? 86.0 : 94.0) + safeBottom;
    final showOneToOneSplitToggle = !call.isGroupCall &&
        !_isAnyScreenSharing &&
        (call.isVideo || _hasRemoteVideo || _hasLocalCamera);

    return Positioned.fill(
      child: Material(
        color: const Color(0xFF0D131F),
        child: Stack(
          children: [
            // Adaptive video / screen-share / voice stage
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  isCompact ? 12 : 16,
                  66 + safeTop,
                  isCompact ? 12 : 16,
                  stageBottomPad,
                ),
                child: ValueListenableBuilder<RTCVideoValue>(
                  valueListenable: call.remoteRenderer,
                  builder: (context, remoteVal, _) {
                    return ValueListenableBuilder<RTCVideoValue>(
                      valueListenable: call.localRenderer,
                      builder: (context, localVal, _) {
                        return ValueListenableBuilder<RTCVideoValue>(
                          valueListenable: call.screenRenderer,
                          builder: (context, localScreenVal, _) {
                            return ValueListenableBuilder<RTCVideoValue>(
                              valueListenable: call.remoteScreenRenderer,
                              builder: (context, remoteScreenVal, _) {
                                return _buildStage(
                                  context: context,
                                  accent: p.accent,
                                  cs: cs,
                                  remoteVal: remoteVal,
                                  localVal: localVal,
                                  remoteScreenVal: remoteScreenVal,
                                  localScreenVal: localScreenVal,
                                );
                              },
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ),
            // Top bar: browse chats, peer identity (name + MXID), layout switcher,
            // compact signal indicator (click to open diagnostics popover), PiP pop-out.
            Positioned(
              top: 14 + safeTop,
              left: 16,
              right: 16,
              child: LayoutBuilder(
                builder: (barContext, constraints) {
                  final compactTop = constraints.maxWidth < 680;
                  return Row(
                    children: [
                      if (compactTop)
                        IconButton(
                          tooltip: cs.browseChats,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chat_bubble_outline_rounded, color: Colors.white, size: 18),
                          onPressed: call.toggleStageExpanded,
                        )
                      else
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                          label: Text(cs.browseChats),
                          onPressed: call.toggleStageExpanded,
                        ),
                      if (!call.isGroupCall) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: _CallHeaderIdentity(
                            identity: identity,
                            isRtl: cs.isRtl,
                            compact: compactTop,
                          ),
                        ),
                      ] else
                        const Spacer(),
                      const SizedBox(width: 8),
                      if (call.isGroupCall)
                        _GridModeSwitcher(
                          mode: call.gridMode,
                          accent: p.accent,
                          onChanged: call.setGridMode,
                        )
                      else if (showOneToOneSplitToggle)
                        _OneToOneLayoutToggle(
                          layout: oneToOneLayout,
                          accent: p.accent,
                          compact: constraints.maxWidth < 560,
                          strings: cs,
                          onToggle: onToggleOneToOneLayout,
                        ),
                      const SizedBox(width: 8),
                      if (call.phase == CallPhase.connected) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF161F2E),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Text(
                            BriskDigits.localize(
                              call.formattedDuration,
                              isPersian: cs.isRtl,
                            ),
                            style: const TextStyle(
                              fontFamily: BriskType.fontFamily,
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      _SignalIndicatorButton(
                        key: const ValueKey('call_signal_indicator'),
                        quality: call.networkQuality,
                        color: _qualityColor(call.networkQuality),
                        tooltip: '${cs.connectionDiagnostics} · ${cs.qualityName(call.networkQuality)}',
                        onTap: () => _openCallDiagnosticsPopover(
                          context: barContext,
                          call: call,
                          strings: cs,
                          qualityColor: _qualityColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: call.miniWindowEnabled
                            ? 'Pop out floating mini window (auto on unfocus: on)'
                            : 'Pop out floating mini window (auto on unfocus: off)',
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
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
                                    border: Border.all(color: const Color(0xFF0D131F), width: 1.2),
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
                top: 64 + safeTop,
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
            // Transparent annotation / drawing board overlay over the stage
            if (drawingBoardOpen)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 62 + safeTop, 16, 94 + safeBottom),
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
                bottom: 88 + safeBottom,
                left: 0,
                right: 0,
                child: Center(
                  child: _ReactionPickerBar(onPick: onPickReaction),
                ),
              ),
            // Bottom control bar
            Positioned(
              bottom: (isCompact ? 16.0 : 24.0) + safeBottom,
              left: 12,
              right: 12,
              child: Center(
                child: isCompact
                    ? _buildCompactControlBar(context, p.accent)
                    : _buildDesktopControlBar(context, p.accent, size.width - 24),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactControlBar(BuildContext context, Color accent) {
    final canShare = call.isVideo || call.phase == CallPhase.connected;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xE0161B22),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white12),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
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
            compact: true,
            onTap: call.toggleMic,
          ),
          if (call.isVideo) ...[
            const SizedBox(width: 8),
            _CallControlButton(
              icon: call.cameraEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
              label: 'Camera',
              active: call.cameraEnabled,
              compact: true,
              onTap: call.toggleCamera,
            ),
          ],
          if (canShare) ...[
            const SizedBox(width: 8),
            _CallControlButton(
              icon: call.screenSharing ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
              label: call.screenSharing ? 'Stop sharing' : 'Share screen',
              active: true,
              activeColor: call.screenSharing ? accent : null,
              compact: true,
              onTap: () => _onScreenShareTap(context, call),
            ),
          ],
          const SizedBox(width: 8),
          _CallControlButton(
            icon: Icons.more_horiz_rounded,
            label: 'More options',
            active: true,
            activeColor: (drawingBoardOpen || reactionPickerOpen) ? accent : null,
            compact: true,
            onTap: () => _openCompactMoreSheet(
              context: context,
              call: call,
              accent: accent,
              drawingBoardOpen: drawingBoardOpen,
              onPickReaction: onPickReaction,
              onToggleDrawingBoard: onToggleDrawingBoard,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 46,
            height: 46,
            child: IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: Colors.redAccent,
                padding: EdgeInsets.zero,
              ),
              icon: const Icon(Icons.call_end_rounded, color: Colors.white, size: 22),
              onPressed: call.hangUp,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopControlBar(BuildContext context, Color accent, double maxWidth) {
    final canShare = call.isVideo || call.phase == CallPhase.connected;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xD9161B22),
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
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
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
              ],
              if (canShare) ...[
                _CallControlButton(
                  icon: call.screenSharing ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
                  label: call.screenSharing ? 'Stop sharing' : 'Share screen',
                  active: true,
                  activeColor: call.screenSharing ? accent : null,
                  onTap: () => _onScreenShareTap(context, call),
                ),
                const SizedBox(width: 12),
              ],
              if (call.isVideo && call.videoDevices.length > 1) ...[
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
              _CallControlButton(
                icon: Icons.add_reaction_rounded,
                label: 'Send reaction',
                active: !reactionPickerOpen,
                activeColor: reactionPickerOpen ? accent : null,
                onTap: onToggleReactionPicker,
              ),
              const SizedBox(width: 12),
              _CallControlButton(
                icon: Icons.draw_rounded,
                label: drawingBoardOpen ? 'Close drawing board' : 'Drawing board',
                active: true,
                activeColor: drawingBoardOpen ? accent : null,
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
    );
  }

  bool get _hasLocalCamera => call.isVideo && call.cameraEnabled;
  bool get _hasRemoteVideo => call.hasRemoteStream && (call.isVideo || call.remoteIsScreenSharing);
  bool get _isAnyScreenSharing => call.screenSharing || call.remoteIsScreenSharing;

  RTCVideoViewObjectFit _smartFit({
    required double videoAspect,
    required double tileAspect,
    bool forceContain = false,
  }) {
    if (forceContain) return RTCVideoViewObjectFit.RTCVideoViewObjectFitContain;
    if (!_isValidAspect(videoAspect) || !_isValidAspect(tileAspect)) {
      return RTCVideoViewObjectFit.RTCVideoViewObjectFitContain;
    }
    final videoPortrait = videoAspect < 0.85;
    final tilePortrait = tileAspect < 0.9;
    return videoPortrait == tilePortrait
        ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
        : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain;
  }

  Widget _stageTransitionBuilder(Widget child, Animation<double> animation) {
    final scale = Tween<double>(begin: 0.985, end: 1.0).animate(animation);
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: scale,
        child: child,
      ),
    );
  }

  Offset _cornerOffset({
    required _PipCorner corner,
    required double stageW,
    required double stageH,
    required double pipW,
    required double pipH,
    required double margin,
  }) {
    final maxLeft = math.max(margin, stageW - pipW - margin);
    final maxTop = math.max(margin, stageH - pipH - margin);
    return switch (corner) {
      _PipCorner.topLeft => Offset(margin, margin),
      _PipCorner.topRight => Offset(maxLeft, margin),
      _PipCorner.bottomLeft => Offset(margin, maxTop),
      _PipCorner.bottomRight => Offset(maxLeft, maxTop),
    };
  }

  Widget _buildStage({
    required BuildContext context,
    required Color accent,
    required _CallStrings cs,
    required RTCVideoValue remoteVal,
    required RTCVideoValue localVal,
    required RTCVideoValue remoteScreenVal,
    required RTCVideoValue localScreenVal,
  }) {
    final motionEnabled = BriskMotion.isEnabled(context);
    final stageDuration = motionEnabled ? BriskDurations.panel : Duration.zero;
    final swapDuration = motionEnabled ? BriskDurations.normal : Duration.zero;
    final remotePortrait = _isPortraitAspect(remoteVal.aspectRatio);
    final localPortrait = _isPortraitAspect(localVal.aspectRatio);
    final connected = call.phase == CallPhase.connected;
    final peerLabel = identity.peerDisplayName;
    final localLabel = identity.localDisplayName;
    final remoteSpeaking = connected && !call.remoteMuted;
    final localSpeaking = connected && !call.micMuted;
    final remoteLiveVideo = _hasRemoteVideo &&
        _hasLiveVideoFrame(
          call.remoteRenderer,
          remoteVal,
          remoteVideoMuted: call.remoteVideoMuted,
        );
    final localLiveVideo =
        _hasLocalCamera && _hasLiveVideoFrame(call.localRenderer, localVal);

    Widget buildRemoteTile({required bool compact, Key? key}) {
      final fallbackAvatar = _AvatarTile(
        key: compact ? null : const ValueKey('call_remote_avatar_tile'),
        avatarKey: compact
            ? const ValueKey('call_remote_pip_avatar')
            : const ValueKey('call_remote_stage_avatar'),
        nameKey: compact ? null : const ValueKey('call_remote_stage_name'),
        mxidKey: compact ? null : const ValueKey('call_remote_stage_mxid'),
        peerName: peerLabel,
        secondaryUserId: identity.secondaryPeerUserId,
        avatarSeed: identity.peerAvatarSeed,
        avatarBytes: identity.peerAvatarBytes,
        avatarKeyStr: identity.peerAvatarKey,
        avatarLoader: identity.peerAvatarLoader,
        subtitle: connected && call.isVideo ? cs.remoteVideoOff : _phaseSubtitle(cs),
        accent: accent,
        isMuted: call.remoteMuted,
        compact: compact,
        activeHalo: remoteSpeaking,
        showCameraOffPill: call.isVideo,
        isRtl: cs.isRtl,
      );
      if (_hasRemoteVideo) {
        return KeyedSubtree(
          key: key,
          child: _ResponsiveVideoTile(
            renderer: call.remoteRenderer,
            videoAspect: remoteVal.aspectRatio,
            mirror: false,
            label: peerLabel,
            isMuted: call.remoteMuted,
            activeHalo: remoteSpeaking,
            accent: accent,
            fitBuilder: _smartFit,
            compact: compact,
            hasLiveVideoFrame: remoteLiveVideo,
            videoOffFallback: fallbackAvatar,
          ),
        );
      }
      return KeyedSubtree(
        key: key,
        child: fallbackAvatar,
      );
    }

    Widget buildLocalTile({required bool compact, Key? key}) {
      final fallbackAvatar = _AvatarTile(
        key: compact
            ? const ValueKey('call_local_pip_avatar_tile')
            : const ValueKey('call_local_stage_avatar_tile'),
        avatarKey: compact
            ? const ValueKey('call_local_pip_avatar')
            : const ValueKey('call_local_stage_avatar'),
        peerName: localLabel,
        secondaryUserId: identity.secondaryLocalUserId,
        avatarSeed: identity.localAvatarSeed,
        avatarBytes: identity.localAvatarBytes,
        avatarKeyStr: identity.localAvatarKey,
        avatarLoader: identity.localAvatarLoader,
        subtitle: call.micMuted ? cs.muted : cs.cameraOff,
        accent: accent,
        isMuted: call.micMuted,
        compact: compact,
        activeHalo: localSpeaking,
        showCameraOffPill: !call.cameraEnabled || !localLiveVideo,
        isRtl: cs.isRtl,
      );
      if (_hasLocalCamera) {
        return KeyedSubtree(
          key: key,
          child: _ResponsiveVideoTile(
            renderer: call.localRenderer,
            videoAspect: localVal.aspectRatio,
            mirror: false,
            label: cs.you,
            isMuted: call.micMuted,
            activeHalo: localSpeaking,
            accent: accent,
            fitBuilder: _smartFit,
            compact: compact,
            hasLiveVideoFrame: localLiveVideo,
            videoOffFallback: fallbackAvatar,
          ),
        );
      }
      return KeyedSubtree(
        key: key,
        child: fallbackAvatar,
      );
    }

    late final Widget stageContent;

    // 1. Presenting mode (local OR remote): auto-focus screen share as primary
    // stage + participants in compact side rail (>= 720) or bottom filmstrip.
    if (_isAnyScreenSharing) {
      final isLocalPresenting = call.screenSharing;
      final presenterRenderer = isLocalPresenting
          ? call.screenRenderer
          : (call.remoteHasSeparateScreenTrack
              ? call.remoteScreenRenderer
              : call.remoteRenderer);
      final presenterVal = isLocalPresenting
          ? localScreenVal
          : (call.remoteHasSeparateScreenTrack ? remoteScreenVal : remoteVal);

      Widget buildPresenterTile({required bool compact}) {
        return Container(
          key: compact
              ? const ValueKey('call_presenter_thumb')
              : const ValueKey('call_presenter_primary'),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1117),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: connected ? accent : Colors.white12,
              width: connected ? 1.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RTCVideoView(
                presenterRenderer,
                mirror: false,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              ),
              PositionedDirectional(
                start: compact ? 8 : 12,
                top: compact ? 8 : 12,
                end: compact ? 8 : null,
                child: _PresenterPill(
                  label: isLocalPresenting
                      ? (compact ? cs.yourScreen : cs.youArePresenting)
                      : (compact
                          ? cs.peerScreenCompact(peerLabel)
                          : cs.peerPresenting(peerLabel)),
                  stopLabel: cs.stop,
                  accent: accent,
                  compact: compact,
                  showStop: isLocalPresenting && !compact,
                  onStop: call.toggleScreenShare,
                ),
              ),
            ],
          ),
        );
      }

      final remoteHasWebcam = call.remoteHasSeparateScreenTrack || !call.remoteIsScreenSharing;
      Widget buildPresentingRemoteTile({required bool compact}) {
        if (remoteHasWebcam && _hasRemoteVideo) {
          return buildRemoteTile(compact: compact);
        }
        return _AvatarTile(
          peerName: peerLabel,
          secondaryUserId: identity.secondaryPeerUserId,
          avatarSeed: identity.peerAvatarSeed,
          avatarBytes: identity.peerAvatarBytes,
          avatarKeyStr: identity.peerAvatarKey,
          avatarLoader: identity.peerAvatarLoader,
          subtitle: call.remoteIsScreenSharing && !call.remoteHasSeparateScreenTrack
              ? cs.peerPresentingFallback(peerLabel)
              : _phaseSubtitle(cs),
          accent: accent,
          isMuted: call.remoteMuted,
          compact: compact,
          activeHalo: remoteSpeaking,
          isRtl: cs.isRtl,
        );
      }

      final activePin = pinnedTile == _PinnedTile.none ? _PinnedTile.screen : pinnedTile;
      final Widget primaryStage = AnimatedSwitcher(
        duration: swapDuration,
        switchInCurve: BriskCurves.emphasized,
        switchOutCurve: BriskCurves.easeOut,
        transitionBuilder: _stageTransitionBuilder,
        child: switch (activePin) {
          _PinnedTile.remote => GestureDetector(
              key: const ValueKey('presenting_pin_remote'),
              onTap: () => onPinTile(_PinnedTile.screen),
              child: buildPresentingRemoteTile(compact: false),
            ),
          _PinnedTile.local => GestureDetector(
              key: const ValueKey('presenting_pin_local'),
              onTap: () => onPinTile(_PinnedTile.screen),
              child: buildLocalTile(compact: false),
            ),
          _ => KeyedSubtree(
              key: const ValueKey('presenting_pin_screen'),
              child: buildPresenterTile(compact: false),
            ),
        },
      );

      final stripEntries = <({Widget child, double aspect, _PinnedTile id})>[
        if (activePin != _PinnedTile.screen)
          (
            child: buildPresenterTile(compact: true),
            aspect: _isPortraitAspect(presenterVal.aspectRatio) ? 3 / 4 : 16 / 10,
            id: _PinnedTile.screen,
          ),
        if (activePin != _PinnedTile.remote)
          (
            child: buildPresentingRemoteTile(compact: true),
            aspect: (remoteHasWebcam && remotePortrait) ? 3 / 4 : 16 / 10,
            id: _PinnedTile.remote,
          ),
        if (activePin != _PinnedTile.local)
          (
            child: buildLocalTile(compact: true),
            aspect: (_hasLocalCamera && localPortrait) ? 3 / 4 : 16 / 10,
            id: _PinnedTile.local,
          ),
      ];

      stageContent = KeyedSubtree(
        key: const ValueKey('call_stage_screen_share'),
        child: LayoutBuilder(
          builder: (_, constraints) {
            final wide = constraints.maxWidth >= 720;
            if (wide) {
              return Row(
                children: [
                  Expanded(child: primaryStage),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 228,
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0; i < stripEntries.length; i++) ...[
                              if (i > 0) const SizedBox(height: 12),
                              GestureDetector(
                                onTap: () => onPinTile(stripEntries[i].id),
                                child: AspectRatio(
                                  aspectRatio: stripEntries[i].aspect,
                                  child: stripEntries[i].child,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                Expanded(child: primaryStage),
                const SizedBox(height: 12),
                SizedBox(
                  height: 112,
                  child: Center(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int i = 0; i < stripEntries.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            GestureDetector(
                              onTap: () => onPinTile(stripEntries[i].id),
                              child: AspectRatio(
                                aspectRatio: stripEntries[i].aspect,
                                child: stripEntries[i].child,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    } else if (!call.isGroupCall && (call.isVideo || _hasRemoteVideo || _hasLocalCamera)) {
      // 2. 1:1 Video call: Spotlight/PiP (default) OR Equal Split (50/50).
      if (oneToOneLayout == _OneToOneLayout.equalSplit) {
        final remoteSplitTile = buildRemoteTile(
          compact: false,
          key: const ValueKey('call_split_remote'),
        );
        final localSplitTile = buildLocalTile(
          compact: false,
          key: const ValueKey('call_split_local'),
        );
        stageContent = KeyedSubtree(
          key: const ValueKey('call_stage_equal_split'),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final landscape = constraints.maxWidth >= constraints.maxHeight;
              if (landscape) {
                return Row(
                  children: [
                    Expanded(child: remoteSplitTile),
                    const SizedBox(width: 14),
                    Expanded(child: localSplitTile),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: remoteSplitTile),
                  const SizedBox(height: 12),
                  Expanded(child: localSplitTile),
                ],
              );
            },
          ),
        );
      } else {
        // Default 1:1 Spotlight + draggable/tappable bottom-right PiP.
        stageContent = KeyedSubtree(
          key: const ValueKey('call_stage_pip'),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final stageW = constraints.maxWidth;
              final stageH = constraints.maxHeight;
              const pipMargin = 12.0;

              final pipIsLocal = !localIsPrimary;
              final pipPortrait = pipIsLocal
                  ? (_hasLocalCamera && localPortrait)
                  : (_hasRemoteVideo && remotePortrait);

              final double maxPipW = math.max(96.0, stageW * 0.36);
              final double maxPipH = math.max(72.0, stageH * 0.36);
              final double pipW = pipPortrait
                  ? (stageW < 520 ? 104.0 : 128.0).clamp(96.0, maxPipW)
                  : (stageW < 520 ? 128.0 : 204.0).clamp(96.0, maxPipW);
              final double pipH = pipPortrait
                  ? (stageH < 520 ? 148.0 : 186.0).clamp(72.0, maxPipH)
                  : (stageH < 520 ? 90.0 : 126.0).clamp(72.0, maxPipH);

              final maxLeft = math.max(pipMargin, stageW - pipW - pipMargin);
              final maxTop = math.max(pipMargin, stageH - pipH - pipMargin);

              final rawPos = pipDragPosition ??
                  _cornerOffset(
                    corner: pipCorner,
                    stageW: stageW,
                    stageH: stageH,
                    pipW: pipW,
                    pipH: pipH,
                    margin: pipMargin,
                  );
              final clampedLeft = rawPos.dx.clamp(pipMargin, maxLeft);
              final clampedTop = rawPos.dy.clamp(pipMargin, maxTop);
              final isDragging = pipDragPosition != null;

              final primaryTile = AnimatedSwitcher(
                duration: swapDuration,
                switchInCurve: BriskCurves.emphasized,
                switchOutCurve: BriskCurves.easeOut,
                transitionBuilder: _stageTransitionBuilder,
                child: localIsPrimary
                    ? buildLocalTile(
                        compact: false,
                        key: const ValueKey('call_primary_local'),
                      )
                    : buildRemoteTile(
                        compact: false,
                        key: const ValueKey('call_primary_remote'),
                      ),
              );

              final pipChild = AnimatedSwitcher(
                duration: swapDuration,
                switchInCurve: BriskCurves.emphasized,
                switchOutCurve: BriskCurves.easeOut,
                transitionBuilder: _stageTransitionBuilder,
                child: pipIsLocal
                    ? buildLocalTile(
                        compact: true,
                        key: const ValueKey('call_pip_local'),
                      )
                    : buildRemoteTile(
                        compact: true,
                        key: const ValueKey('call_pip_remote'),
                      ),
              );

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(child: primaryTile),
                  AnimatedPositioned(
                    key: const ValueKey('call_pip_positioned'),
                    duration: (!motionEnabled || isDragging)
                        ? Duration.zero
                        : BriskDurations.panel,
                    curve: BriskCurves.emphasized,
                    left: clampedLeft,
                    top: clampedTop,
                    width: pipW,
                    height: pipH,
                    child: Semantics(
                      button: true,
                      label: cs.tapToSwap,
                      child: Tooltip(
                        message: cs.tapToSwap,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const ValueKey('call_pip_tile'),
                            onTap: onSwapPrimaryPip,
                            onPanStart: (_) {
                              onPipDragStart(Offset(clampedLeft, clampedTop));
                            },
                            onPanUpdate: (details) {
                              onPipDragDelta(
                                details.delta,
                                pipMargin,
                                maxLeft,
                                pipMargin,
                                maxTop,
                                Offset(clampedLeft, clampedTop),
                              );
                            },
                            onPanEnd: (_) {
                              onPipDragFinish(
                                stageW,
                                stageH,
                                pipW,
                                pipH,
                                Offset(clampedLeft, clampedTop),
                              );
                            },
                            onPanCancel: () {
                              onPipDragFinish(
                                stageW,
                                stageH,
                                pipW,
                                pipH,
                                Offset(clampedLeft, clampedTop),
                              );
                            },
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.28),
                                  width: 1.2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x66000000),
                                    blurRadius: 16,
                                    offset: Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(15),
                                child: pipChild,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      }
    } else if (call.isGroupCall && (call.gridMode == CallGridMode.spotlight || call.gridMode == CallGridMode.grid)) {
      // 3. Group call fallback stage.
      if (call.gridMode == CallGridMode.spotlight) {
        stageContent = KeyedSubtree(
          key: const ValueKey('call_stage_group_spotlight'),
          child: _hasRemoteVideo
              ? buildRemoteTile(compact: false)
              : _buildVoicePlaceholder(accent, cs),
        );
      } else {
        final remoteTile = buildRemoteTile(compact: false);
        final localTile = buildLocalTile(compact: false);
        stageContent = KeyedSubtree(
          key: const ValueKey('call_stage_group_grid'),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final landscape = constraints.maxWidth >= constraints.maxHeight;
              if (landscape) {
                return Row(
                  children: [
                    Expanded(child: remoteTile),
                    const SizedBox(width: 14),
                    Expanded(child: localTile),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: remoteTile),
                  const SizedBox(height: 12),
                  Expanded(child: localTile),
                ],
              );
            },
          ),
        );
      }
    } else {
      // 4. Pure voice call.
      stageContent = KeyedSubtree(
        key: const ValueKey('call_stage_voice'),
        child: _buildVoicePlaceholder(accent, cs),
      );
    }

    return AnimatedSwitcher(
      key: const ValueKey('call_stage_switcher'),
      duration: stageDuration,
      switchInCurve: BriskCurves.emphasized,
      switchOutCurve: BriskCurves.easeOut,
      transitionBuilder: _stageTransitionBuilder,
      child: stageContent,
    );
  }

  String _phaseSubtitle(_CallStrings cs) => switch (call.phase) {
        CallPhase.outgoingRinging => cs.calling,
        CallPhase.connecting => cs.connecting,
        CallPhase.reconnecting => cs.reconnecting,
        CallPhase.connected => BriskDigits.localize(
            call.formattedDuration,
            isPersian: cs.isRtl,
          ),
        _ => '',
      };

  Widget _buildVoicePlaceholder(Color accent, _CallStrings cs) {
    final connected = call.phase == CallPhase.connected;
    final displayName = identity.peerDisplayName;
    final secondaryMxid = identity.secondaryPeerUserId;
    final subtitle = _phaseSubtitle(cs);

    return Container(
      key: const ValueKey('call_voice_stage_surface'),
      decoration: BoxDecoration(
        color: const Color(0xFF101724),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: connected && !call.remoteMuted
              ? accent.withValues(alpha: 0.45)
              : Colors.white12,
          width: connected && !call.remoteMuted ? 1.5 : 1,
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: connected
                        ? accent.withValues(alpha: 0.5)
                        : Colors.white.withValues(alpha: 0.16),
                    width: 2,
                  ),
                ),
                child: BriskAvatar(
                  key: const ValueKey('call_voice_stage_avatar'),
                  initials: BriskAvatarHelper.initialsFor(displayName),
                  color: BriskAvatarHelper.toneFor(
                    identity.peerAvatarSeed,
                    BriskColors.dark,
                  ),
                  size: 104,
                  fontSize: 36,
                  borderColor: Colors.white.withValues(alpha: 0.14),
                  imageBytes: identity.peerAvatarBytes,
                  imageKey: identity.peerAvatarKey,
                  imageLoader: identity.peerAvatarLoader,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                displayName,
                key: const ValueKey('call_voice_stage_peer_name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                textDirection:
                    _looksLikeMatrixId(displayName) ? TextDirection.ltr : null,
                style: TextStyle(
                  fontFamily: BriskType.fontFamily,
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: cs.isRtl && !_looksLikeMatrixId(displayName) ? 0.0 : -0.3,
                ),
              ),
              if (secondaryMxid != null) ...[
                const SizedBox(height: 4),
                Text(
                  secondaryMxid,
                  key: const ValueKey('call_voice_stage_peer_mxid'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: BriskType.fontFamily,
                    color: Color(0xFF94A3B8),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A2436),
                    borderRadius: BriskRadius.full,
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        connected ? LucideIcons.phone : LucideIcons.phoneOutgoing,
                        size: 13,
                        color: connected ? const Color(0xFF3CCB7F) : Colors.white70,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontFamily: BriskType.fontFamily,
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (call.remoteMuted || call.micMuted) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    if (call.remoteMuted)
                      _MutedBadge(label: '$displayName · ${cs.muted}'),
                    if (call.micMuted)
                      _MutedBadge(label: '${cs.you} · ${cs.muted}'),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CallHeaderIdentity extends StatelessWidget {
  const _CallHeaderIdentity({
    required this.identity,
    required this.isRtl,
    required this.compact,
  });

  final _CallParticipantIdentity identity;
  final bool isRtl;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final displayName = identity.peerDisplayName;
    final secondaryMxid = identity.secondaryPeerUserId;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ...[
          BriskAvatar(
            initials: BriskAvatarHelper.initialsFor(displayName),
            color: BriskAvatarHelper.toneFor(
              identity.peerAvatarSeed,
              BriskColors.dark,
            ),
            size: 30,
            borderColor: Colors.white.withValues(alpha: 0.16),
            imageBytes: identity.peerAvatarBytes,
            imageKey: identity.peerAvatarKey,
            imageLoader: identity.peerAvatarLoader,
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                displayName,
                key: const ValueKey('call_header_peer_name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection:
                    _looksLikeMatrixId(displayName) ? TextDirection.ltr : null,
                style: TextStyle(
                  fontFamily: BriskType.fontFamily,
                  color: Colors.white,
                  fontSize: compact ? 13.5 : 14.5,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  letterSpacing: isRtl && !_looksLikeMatrixId(displayName) ? 0.0 : -0.1,
                ),
              ),
              if (secondaryMxid != null)
                Text(
                  secondaryMxid,
                  key: const ValueKey('call_header_peer_mxid'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: BriskType.fontFamily,
                    color: Color(0xFF94A3B8),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w400,
                    height: 1.25,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SignalIndicatorButton extends StatelessWidget {
  const _SignalIndicatorButton({
    super.key,
    required this.quality,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  final NetworkQuality quality;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  int get _activeBars => switch (quality) {
        NetworkQuality.excellent => 4,
        NetworkQuality.good => 3,
        NetworkQuality.fair => 2,
        NetworkQuality.poor => 1,
        NetworkQuality.unknown => 2,
      };

  @override
  Widget build(BuildContext context) {
    final activeBars = _activeBars;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: const Color(0xFF161F2E),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (int i = 0; i < 4; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    Container(
                      width: 3,
                      height: 5.0 + i * 3.0,
                      margin: const EdgeInsets.only(bottom: 7),
                      decoration: BoxDecoration(
                        color: i < activeBars
                            ? color
                            : Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(1.5),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _openCallDiagnosticsPopover({
  required BuildContext context,
  required CallController call,
  required _CallStrings strings,
  required Color Function(NetworkQuality) qualityColor,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black26,
    builder: (dialogCtx) => _CallDiagnosticsPopover(
      call: call,
      strings: strings,
      qualityColor: qualityColor,
    ),
  );
}

class _CallDiagnosticsPopover extends StatelessWidget {
  const _CallDiagnosticsPopover({
    required this.call,
    required this.strings,
    required this.qualityColor,
  });

  final CallController call;
  final _CallStrings strings;
  final Color Function(NetworkQuality) qualityColor;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final isRtl = strings.isRtl;
    final media = MediaQuery.sizeOf(context);
    final maxPanelW = math.min(340.0, math.max(240.0, media.width - 24.0));

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: SafeArea(
        child: Align(
          alignment: AlignmentDirectional.topEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              top: 56,
              end: 16,
              start: 16,
              bottom: 16,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxPanelW,
                maxHeight: math.max(240.0, media.height - 96.0),
              ),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  key: const ValueKey('call_diagnostics_popover'),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                    boxShadow: BriskElevation.floating(brightness),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListenableBuilder(
                    listenable: call,
                    builder: (_, _) {
                      final qColor = qualityColor(call.networkQuality);
                      final diag = call.audioDiagnostics;
                      final hasAudioNumbers = diag.txKbps > 0 ||
                          diag.rxKbps > 0 ||
                          diag.jitterMs > 0 ||
                          diag.packetsLost > 0;
                      final mediaLine = call.mediaStats.trim();
                      final detailLine = call.statusDetail.trim();

                      return SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
                              child: Row(
                                children: [
                                  Icon(LucideIcons.activity, size: 16, color: qColor),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      strings.connectionDiagnostics,
                                      style: BriskType.labelStrong(
                                        isPersian: isRtl,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: strings.close,
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(LucideIcons.x, size: 16, color: c.textSecondary),
                                    onPressed: () => Navigator.of(context).pop(),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 1, color: c.borderSubtle),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _DiagMetricRow(
                                    label: strings.networkQuality,
                                    value: strings.qualityName(call.networkQuality),
                                    valueColor: qColor,
                                    isRtl: isRtl,
                                  ),
                                  const SizedBox(height: 8),
                                  _DiagMetricRow(
                                    label: strings.callStatus,
                                    value: strings.phaseLabel(call.phase),
                                    isRtl: isRtl,
                                  ),
                                  if (call.phase == CallPhase.connected) ...[
                                    const SizedBox(height: 8),
                                    _DiagMetricRow(
                                      label: strings.duration,
                                      value: BriskDigits.localize(
                                        call.formattedDuration,
                                        isPersian: isRtl,
                                      ),
                                      isRtl: isRtl,
                                      tabular: true,
                                    ),
                                  ],
                                  if (hasAudioNumbers) ...[
                                    const SizedBox(height: 8),
                                    _DiagMetricRow(
                                      label: strings.txRate,
                                      value: BriskDigits.localize(
                                        '${diag.txKbps.toStringAsFixed(1)} kbps',
                                        isPersian: isRtl,
                                      ),
                                      isRtl: isRtl,
                                      tabular: true,
                                      ltrValue: true,
                                    ),
                                    const SizedBox(height: 6),
                                    _DiagMetricRow(
                                      label: strings.rxRate,
                                      value: BriskDigits.localize(
                                        '${diag.rxKbps.toStringAsFixed(1)} kbps',
                                        isPersian: isRtl,
                                      ),
                                      isRtl: isRtl,
                                      tabular: true,
                                      ltrValue: true,
                                    ),
                                    const SizedBox(height: 6),
                                    _DiagMetricRow(
                                      label: strings.jitter,
                                      value: BriskDigits.localize(
                                        '${diag.jitterMs.toStringAsFixed(1)} ms',
                                        isPersian: isRtl,
                                      ),
                                      isRtl: isRtl,
                                      tabular: true,
                                      ltrValue: true,
                                    ),
                                    const SizedBox(height: 6),
                                    _DiagMetricRow(
                                      label: strings.packetLoss,
                                      value: BriskDigits.localize(
                                        '${diag.packetsLost}',
                                        isPersian: isRtl,
                                      ),
                                      isRtl: isRtl,
                                      tabular: true,
                                    ),
                                  ],
                                  if (mediaLine.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: c.surface2,
                                        borderRadius: BriskRadius.sm,
                                        border: Border.all(color: c.borderSubtle),
                                      ),
                                      child: Text(
                                        mediaLine,
                                        key: const ValueKey('call_diagnostics_media_stats'),
                                        textDirection: TextDirection.ltr,
                                        style: BriskType.mono(color: c.textPrimary)
                                            .copyWith(fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                  if (detailLine.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      detailLine,
                                      key: const ValueKey('call_diagnostics_status_detail'),
                                      style: BriskType.caption(
                                        isPersian: isRtl,
                                        color: c.textMuted,
                                      ),
                                    ),
                                  ],
                                  if (!hasAudioNumbers &&
                                      mediaLine.isEmpty &&
                                      detailLine.isEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      strings.noLiveStatsYet,
                                      style: BriskType.caption(
                                        isPersian: isRtl,
                                        color: c.textMuted,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Divider(height: 1, color: c.borderSubtle),
                            _ExportDiagnosticsActionRow(
                              recorder: call.diagnosticsRecorder,
                              buttonKey: const ValueKey(
                                'call-diagnostics-popover-export-btn',
                              ),
                              isRtl: isRtl,
                              useThemeColors: true,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiagMetricRow extends StatelessWidget {
  const _DiagMetricRow({
    required this.label,
    required this.value,
    required this.isRtl,
    this.valueColor,
    this.tabular = false,
    this.ltrValue = false,
  });

  final String label;
  final String value;
  final bool isRtl;
  final Color? valueColor;
  final bool tabular;
  final bool ltrValue;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value,
          textDirection: ltrValue ? TextDirection.ltr : null,
          style: BriskType.caption(
            isPersian: isRtl && !ltrValue,
            color: valueColor ?? c.textPrimary,
            weight: FontWeight.w600,
            tabular: tabular,
          ),
        ),
      ],
    );
  }
}

class _OneToOneLayoutToggle extends StatelessWidget {
  const _OneToOneLayoutToggle({
    required this.layout,
    required this.accent,
    required this.compact,
    required this.strings,
    required this.onToggle,
  });

  final _OneToOneLayout layout;
  final Color accent;
  final bool compact;
  final _CallStrings strings;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final motionEnabled = BriskMotion.isEnabled(context);
    final duration = motionEnabled ? BriskDurations.normal : Duration.zero;
    final isSplit = layout == _OneToOneLayout.equalSplit;
    final icon = isSplit ? LucideIcons.pictureInPicture2 : LucideIcons.columns2;
    final label = isSplit ? strings.spotlightPip : strings.equalSplit;
    final tooltip = isSplit ? strings.switchToSpotlight : strings.switchToEqualSplit;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: isSplit,
        label: tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: const ValueKey('call_layout_split_toggle'),
            borderRadius: BorderRadius.circular(18),
            onTap: onToggle,
            child: AnimatedContainer(
              duration: duration,
              curve: BriskCurves.easeOut,
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 12,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: isSplit ? accent : const Color(0x990F172A),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isSplit
                      ? Colors.white.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.16),
                ),
              ),
              child: AnimatedSwitcher(
                duration: duration,
                switchInCurve: BriskCurves.easeOut,
                switchOutCurve: BriskCurves.easeOut,
                child: Row(
                  key: ValueKey(isSplit),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: Colors.white, size: 15),
                    if (!compact) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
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

class _PresenterPill extends StatelessWidget {
  const _PresenterPill({
    required this.label,
    required this.stopLabel,
    required this.accent,
    required this.compact,
    required this.showStop,
    required this.onStop,
  });

  final String label;
  final String stopLabel;
  final Color accent;
  final bool compact;
  final bool showStop;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: const Color(0xCC111923),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.present_to_all_rounded, color: accent, size: compact ? 12 : 15),
          SizedBox(width: compact ? 5 : 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 10.5 : 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (showStop) ...[
            const SizedBox(width: 10),
            Material(
              color: Colors.redAccent.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onStop,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Text(
                    stopLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ResponsiveVideoTile extends StatelessWidget {
  const _ResponsiveVideoTile({
    required this.renderer,
    required this.videoAspect,
    required this.mirror,
    required this.label,
    required this.accent,
    required this.fitBuilder,
    this.isMuted = false,
    this.activeHalo = false,
    this.compact = false,
    this.hasLiveVideoFrame = true,
    this.videoOffFallback,
  });

  final RTCVideoRenderer renderer;
  final double videoAspect;
  final bool mirror;
  final String label;
  final Color accent;
  final RTCVideoViewObjectFit Function({
    required double videoAspect,
    required double tileAspect,
    bool forceContain,
  }) fitBuilder;
  final bool isMuted;
  final bool activeHalo;
  final bool compact;
  final bool hasLiveVideoFrame;
  final Widget? videoOffFallback;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final tileAspect =
            constraints.maxHeight > 0 ? constraints.maxWidth / constraints.maxHeight : 16 / 9;
        return _VideoFrameTile(
          renderer: renderer,
          mirror: mirror,
          objectFit: fitBuilder(videoAspect: videoAspect, tileAspect: tileAspect),
          label: label,
          accent: accent,
          isMuted: isMuted,
          activeHalo: activeHalo,
          compact: compact,
          hasLiveVideoFrame: hasLiveVideoFrame,
          videoOffFallback: videoOffFallback,
        );
      },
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
    this.isMuted = false,
    this.activeHalo = false,
    this.compact = false,
    this.hasLiveVideoFrame = true,
    this.videoOffFallback,
  });

  final RTCVideoRenderer renderer;
  final bool mirror;
  final RTCVideoViewObjectFit objectFit;
  final String label;
  final Color accent;
  final bool isMuted;
  final bool activeHalo;
  final bool compact;
  final bool hasLiveVideoFrame;
  final Widget? videoOffFallback;

  @override
  Widget build(BuildContext context) {
    final showFallback = !hasLiveVideoFrame && videoOffFallback != null;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101724),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: activeHalo ? context.briskColors.glacierAccent : Colors.white12,
          width: activeHalo ? 2.0 : 1,
        ),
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
          if (showFallback)
            Positioned.fill(child: videoOffFallback!)
          else ...[
            if (isMuted)
              Positioned(
                right: compact ? 8 : 12,
                top: compact ? 8 : 12,
                child: _MutedBadge(compact: compact),
              ),
            Positioned(
              left: compact ? 8 : 12,
              bottom: compact ? 8 : 12,
              child: _TileBadge(label: label),
            ),
          ],
        ],
      ),
    );
  }
}

class _AvatarTile extends StatelessWidget {
  const _AvatarTile({
    super.key,
    required this.peerName,
    required this.subtitle,
    required this.accent,
    this.secondaryUserId,
    this.avatarSeed = '',
    this.avatarBytes,
    this.avatarKeyStr,
    this.avatarLoader,
    this.avatarKey,
    this.nameKey,
    this.mxidKey,
    this.isMuted = false,
    this.compact = false,
    this.activeHalo = false,
    this.showCameraOffPill = false,
    this.isRtl = false,
  });

  final String peerName;
  final String? secondaryUserId;
  final String avatarSeed;
  final Uint8List? avatarBytes;
  final String? avatarKeyStr;
  final Future<Uint8List?> Function()? avatarLoader;
  final Key? avatarKey;
  final Key? nameKey;
  final Key? mxidKey;
  final String subtitle;
  final Color accent;
  final bool isMuted;
  final bool compact;
  final bool activeHalo;
  final bool showCameraOffPill;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final seed = avatarSeed.isNotEmpty ? avatarSeed : peerName;
    final mxid = secondaryUserId?.trim();
    final hasMxid = mxid != null &&
        mxid.isNotEmpty &&
        mxid.toLowerCase() != peerName.trim().toLowerCase();

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101724),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: activeHalo ? accent.withValues(alpha: 0.48) : Colors.white12,
          width: activeHalo ? 1.5 : 1,
        ),
      ),
      child: LayoutBuilder(
        builder: (_, box) {
          final isTight = compact || box.maxHeight < 170 || box.maxWidth < 210;
          final avatarSize = isTight
              ? (math.min(box.maxWidth, box.maxHeight) * 0.44).clamp(28.0, 50.0)
              : (math.min(box.maxWidth, box.maxHeight) * 0.24).clamp(68.0, 96.0);
          final maxContentW = math.max(72.0, box.maxWidth - (isTight ? 16.0 : 32.0));

          return Stack(
            children: [
              Center(
                child: Padding(
                  padding: EdgeInsets.all(isTight ? 8 : 18),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxContentW),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: EdgeInsets.all(isTight ? 2.5 : 4.5),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: activeHalo
                                    ? accent.withValues(alpha: 0.5)
                                    : Colors.white.withValues(alpha: 0.16),
                                width: isTight ? 1.5 : 2.0,
                              ),
                            ),
                            child: BriskAvatar(
                              key: avatarKey,
                              initials: BriskAvatarHelper.initialsFor(peerName),
                              color: BriskAvatarHelper.toneFor(
                                seed,
                                BriskColors.dark,
                              ),
                              size: avatarSize,
                              fontSize: (avatarSize * 0.36).clamp(12.0, 34.0),
                              borderColor: Colors.white.withValues(alpha: 0.14),
                              imageBytes: avatarBytes,
                              imageKey: avatarKeyStr,
                              imageLoader: avatarLoader,
                            ),
                          ),
                          SizedBox(height: isTight ? 6 : 14),
                          Text(
                            peerName,
                            key: nameKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            textDirection:
                                _looksLikeMatrixId(peerName) ? TextDirection.ltr : null,
                            style: TextStyle(
                              fontFamily: BriskType.fontFamily,
                              color: Colors.white,
                              fontSize: isTight ? 12 : 20,
                              fontWeight: isTight ? FontWeight.w600 : FontWeight.w700,
                              letterSpacing: isRtl && !_looksLikeMatrixId(peerName)
                                  ? 0.0
                                  : -0.2,
                            ),
                          ),
                          if (!isTight && hasMxid) ...[
                            const SizedBox(height: 3),
                            Text(
                              mxid,
                              key: mxidKey,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                fontFamily: BriskType.fontFamily,
                                color: Color(0xFF94A3B8),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w400,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                          if (!isTight && subtitle.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 4.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1A2436),
                                borderRadius: BriskRadius.full,
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (showCameraOffPill) ...[
                                    const Icon(
                                      LucideIcons.videoOff,
                                      size: 12.5,
                                      color: Colors.white70,
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  Flexible(
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: BriskType.fontFamily,
                                        color: Colors.white70,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (isTight && showCameraOffPill) ...[
                            const SizedBox(height: 2),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  LucideIcons.videoOff,
                                  size: 10.5,
                                  color: Colors.white60,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: BriskType.fontFamily,
                                      color: Colors.white60,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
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
          );
        },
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
  const _TileBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xA6000000),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500),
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
    final motionEnabled = BriskMotion.isEnabled(context);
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
            motionEnabled: motionEnabled,
          ),
          _buildOption(
            value: CallGridMode.grid,
            label: 'Grid',
            icon: Icons.grid_view_rounded,
            motionEnabled: motionEnabled,
          ),
          _buildOption(
            value: CallGridMode.spotlight,
            label: 'Spotlight',
            icon: Icons.center_focus_strong_rounded,
            motionEnabled: motionEnabled,
          ),
        ],
      ),
    );
  }

  Widget _buildOption({
    required CallGridMode value,
    required String label,
    required IconData icon,
    required bool motionEnabled,
  }) {
    final selected = mode == value;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => onChanged(value),
      child: AnimatedContainer(
        duration: motionEnabled ? BriskDurations.normal : Duration.zero,
        curve: BriskCurves.easeOut,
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
          color: const Color(0xF2161B22),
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
                            const Divider(height: 1, color: Colors.white10),
                            _ExportDiagnosticsActionRow(
                              recorder: call.diagnosticsRecorder,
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

class _ExportDiagnosticsActionRow extends StatefulWidget {
  const _ExportDiagnosticsActionRow({
    required this.recorder,
    this.buttonKey = const ValueKey('call-popover-export-diagnostics-btn'),
    this.isRtl = false,
    this.useThemeColors = false,
  });

  final CallDiagnosticsRecorder recorder;
  final Key buttonKey;
  final bool isRtl;
  final bool useThemeColors;

  @override
  State<_ExportDiagnosticsActionRow> createState() =>
      _ExportDiagnosticsActionRowState();
}

class _ExportDiagnosticsActionRowState
    extends State<_ExportDiagnosticsActionRow> {
  bool _exporting = false;
  String? _status;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _status = null;
    });
    final res = await CallDiagnosticsService.exportToFile(
      recorder: widget.recorder,
    );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      if (res.cancelled) {
        _status = null;
      } else if (res.saved) {
        final name = res.path == null
            ? 'diagnostics.json'
            : res.path!.split(RegExp(r'[/\\]')).last;
        _status = widget.isRtl ? 'ذخیره شد: $name' : 'Saved $name';
      } else {
        _status = widget.isRtl ? 'خروجی ناموفق بود' : 'Export failed';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final titleColor = widget.useThemeColors ? c.textPrimary : Colors.white;
    final subColor = widget.useThemeColors ? c.textMuted : Colors.white54;
    final iconColor = widget.useThemeColors ? c.textSecondary : Colors.white70;
    final titleLabel =
        widget.isRtl ? 'خروجی عیب‌یابی تماس' : 'Export call diagnostics';
    final defaultSub = widget.isRtl
        ? 'فقط آمار صوت و شبکه (بدون IP یا توکن)'
        : 'Audio & network stats only (no IPs or tokens)';
    final btnLabel = _exporting
        ? (widget.isRtl ? 'در حال ذخیره…' : 'Saving…')
        : (widget.isRtl ? 'خروجی' : 'Export');

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      child: Row(
        children: [
          Icon(LucideIcons.fileDown, color: iconColor, size: 17),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  titleLabel,
                  style: TextStyle(
                    fontFamily: BriskType.fontFamily,
                    color: titleColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _status ?? defaultSub,
                  style: TextStyle(
                    fontFamily: BriskType.fontFamily,
                    color: _status == null ? subColor : c.statusOnline,
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TextButton(
            key: widget.buttonKey,
            onPressed: _exporting ? null : _export,
            child: Text(btnLabel),
          ),
        ],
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
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? activeColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final bg = activeColor ??
        (active ? Colors.white24 : Colors.orangeAccent.withValues(alpha: 0.85));
    final button = IconButton.filled(
      style: IconButton.styleFrom(
        backgroundColor: bg,
        padding: compact ? EdgeInsets.zero : const EdgeInsets.all(12),
      ),
      icon: Icon(icon, color: Colors.white, size: compact ? 20 : 20),
      onPressed: onTap,
    );
    return Tooltip(
      message: label,
      child: compact
          ? SizedBox(width: 44, height: 44, child: button)
          : button,
    );
  }
}

Future<void> _openCompactMoreSheet({
  required BuildContext context,
  required CallController call,
  required Color accent,
  required bool drawingBoardOpen,
  required ValueChanged<String> onPickReaction,
  required VoidCallback onToggleDrawingBoard,
}) async {
  unawaited(call.refreshDevices());
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetCtx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Material(
            color: const Color(0xF5141D27),
            borderRadius: BorderRadius.circular(24),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white12),
              ),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: ListenableBuilder(
                listenable: call,
                builder: (_, _) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Quick reaction row
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            for (final emoji in _callReactionEmojis)
                              InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () {
                                  Navigator.of(sheetCtx).pop();
                                  onPickReaction(emoji);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                  child: Text(emoji, style: const TextStyle(fontSize: 22)),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (call.isVideo && call.videoDevices.length > 1)
                        _MoreSheetRow(
                          icon: Icons.cameraswitch_rounded,
                          label: 'Switch camera',
                          onTap: () {
                            final devices = call.videoDevices;
                            final curIdx = devices.indexWhere(
                              (d) => d.deviceId == call.selectedVideoInputId,
                            );
                            final next = devices[(curIdx + 1) % devices.length];
                            Navigator.of(sheetCtx).pop();
                            unawaited(call.switchVideoDevice(next.deviceId));
                          },
                        ),
                      _MoreSheetRow(
                        icon: Icons.volume_up_rounded,
                        label: 'Speaker / Audio output',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          unawaited(_openDevicePickerPopover(context, call));
                        },
                      ),
                      _MoreSheetRow(
                        icon: Icons.draw_rounded,
                        label: drawingBoardOpen ? 'Close drawing board' : 'Drawing board',
                        accent: drawingBoardOpen ? accent : null,
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          onToggleDrawingBoard();
                        },
                      ),
                      _MoreSheetRow(
                        icon: Icons.tune_rounded,
                        label: 'Call info & settings',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          unawaited(_openDevicePickerPopover(context, call));
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MoreSheetRow extends StatelessWidget {
  const _MoreSheetRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.accent,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: (accent ?? Colors.white).withValues(alpha: accent != null ? 0.22 : 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          ],
        ),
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
      color: const Color(0xEB161B22),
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
  if (call.screenSharing || !(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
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
      backgroundColor: const Color(0xFF161B22),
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
                      color: const Color(0xFF0D1117),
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
