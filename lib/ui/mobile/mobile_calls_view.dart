import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import '../../services/call_controller.dart';
import '../../services/call_history_store.dart';
import '../../services/call_models.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';
import '../new_chat_dialog.dart';
import 'mobile_motion.dart';

/// Clean mobile Calls tab matching Brisk's frosted aesthetic.
class MobileCallsView extends StatefulWidget {
  const MobileCallsView({
    super.key,
    required this.controller,
    this.callController,
  });

  final AppController controller;
  final CallController? callController;

  @override
  State<MobileCallsView> createState() => _MobileCallsViewState();
}

class _MobileCallsViewState extends State<MobileCallsView> {
  static const double _kRowHeight = 76.0;
  static const double _kCollapseDistance = 36.0;
  static const double _kMaxScrollEffectOffset = _kCollapseDistance + 24.0;

  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _scrollCtrl
      ..removeListener(_handleScroll)
      ..dispose();
    _scrollOffset.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollCtrl.hasClients) return;
    final offset = _scrollCtrl.offset;
    final prev = _scrollOffset.value;
    if (offset > _kMaxScrollEffectOffset && prev >= _kMaxScrollEffectOffset) {
      return;
    }
    if (offset <= 0.0 && prev <= 0.0) {
      return;
    }
    final clamped = offset.clamp(0.0, _kMaxScrollEffectOffset);
    if ((clamped - prev).abs() < 0.25 &&
        clamped > 0.0 &&
        clamped < _kMaxScrollEffectOffset) {
      return;
    }
    _scrollOffset.value = clamped;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller.roomsNotifier,
      builder: (context, _) {
        final controller = widget.controller;
    final callController = widget.callController;
    final p = context.palette;
    final s = controller.strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    final mediaPadding = MediaQuery.paddingOf(context);
    final contacts = controller.allRooms
        .where((r) => r.isDirect && !r.isInvite && !r.isAdminRoom)
        .toList();

    final c = context.briskColors;
    final headerHeight = 60.0 + mediaPadding.top;
    final dividerColor = c.borderSubtle;

    final headerRow = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        20,
        mediaPadding.top,
        12,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              isRtl ? 'تماس‌ها' : 'Calls',
              style: BriskType.displayTitle(
                isPersian: isRtl,
                color: c.textPrimary,
              ),
            ),
          ),
          MobileScaleTap(
            onTap: () => showNewChatDialog(context, controller),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.brandPrimary,
                borderRadius: BriskRadius.md,
              ),
              child: Icon(
                LucideIcons.plus,
                size: 19,
                color: c.brandOnPrimary,
              ),
            ),
          ),
        ],
      ),
    );

    return Directionality(
      textDirection: s.direction,
      child: ColoredBox(
        color: p.chatBg,
        child: Stack(
          children: [
            // Scrollable calls content.
            Positioned.fill(
              child: ListenableBuilder(
                listenable: controller.callHistoryStore,
                builder: (context, _) {
                  final recentCalls = controller.callHistoryStore.entries;
                  final hasNothing = recentCalls.isEmpty && contacts.isEmpty;
                  _RecentCallRow._syncDayCache(isRtl: isRtl);

                  return CustomScrollView(
                    controller: _scrollCtrl,
                    cacheExtent: 600,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.only(top: headerHeight + 8),
                        sliver: callController != null
                            ? SliverToBoxAdapter(
                                child: ListenableBuilder(
                                  listenable: callController,
                                  builder: (context, _) {
                                    if (!callController.isInCall) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                                      child: _ActiveCallBanner(
                                        call: callController,
                                        controller: controller,
                                        isRtl: isRtl,
                                        onReturn: () {
                                          MobileHaptics.tap();
                                          if (!callController.stageExpanded) {
                                            callController.toggleStageExpanded();
                                          }
                                        },
                                      ),
                                    );
                                  },
                                ),
                              )
                            : const SliverToBoxAdapter(child: SizedBox.shrink()),
                      ),
                      if (hasNothing)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              32,
                              24,
                              32,
                              104 + mediaPadding.bottom,
                            ),
                            child: _EmptyCallsState(
                              isRtl: isRtl,
                              accent: p.accent,
                              muted: p.mutedText,
                              isDark: isDark,
                              onStartNew: () => showNewChatDialog(context, controller),
                            ),
                          ),
                        )
                      else ...[
                        if (recentCalls.isNotEmpty) ...[
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                            sliver: SliverToBoxAdapter(
                              child: Text(
                                isRtl ? 'تماس‌های اخیر' : 'RECENT CALLS',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: isRtl ? 0 : 0.7,
                                  color: p.mutedText,
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              contacts.isEmpty ? 104 + mediaPadding.bottom : 14,
                            ),
                            sliver: SliverFixedExtentList.builder(
                              itemExtent: _kRowHeight,
                              addRepaintBoundaries: false,
                              itemCount: recentCalls.length,
                              itemBuilder: (context, index) {
                                final entry = recentCalls[index];
                                final room = controller.roomById(entry.roomId);
                                final resolvedPeerId = _resolveHistoryPeerUserId(
                                  entry,
                                  room,
                                  controller,
                                );
                                return RepaintBoundary(
                                  key: ValueKey('recent-call-${entry.id}'),
                                  child: _RecentCallRow(
                                    entry: entry,
                                    room: room,
                                    resolvedPeerUserId: resolvedPeerId,
                                    palette: p,
                                    fgColor: fg,
                                    dividerColor: dividerColor,
                                    showDivider: index < recentCalls.length - 1,
                                    isRtl: isRtl,
                                    isDark: isDark,
                                    onRedial: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              targetPeerUserId: resolvedPeerId,
                                              video: entry.isVideo,
                                            );
                                          },
                                    onRedialVoice: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              targetPeerUserId: resolvedPeerId,
                                              video: false,
                                            );
                                          },
                                    onRedialVideo: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              targetPeerUserId: resolvedPeerId,
                                              video: true,
                                            );
                                          },
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        if (contacts.isNotEmpty) ...[
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                            sliver: SliverToBoxAdapter(
                              child: Text(
                                isRtl ? 'مخاطبین' : 'CONTACTS',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: isRtl ? 0 : 0.7,
                                  color: p.mutedText,
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              104 + mediaPadding.bottom,
                            ),
                            sliver: SliverFixedExtentList.builder(
                              itemExtent: _kRowHeight,
                              addRepaintBoundaries: false,
                              itemCount: contacts.length,
                              itemBuilder: (context, index) {
                                final room = contacts[index];
                                final peerId = controller.directPeerUserId(room);
                                final presence = peerId != null
                                    ? controller.presenceStore.profileFor(peerId)
                                    : null;
                                return RepaintBoundary(
                                  key: ValueKey('call-contact-${room.id}'),
                                  child: _CallContactRow(
                                    room: room,
                                    controller: controller,
                                    palette: p,
                                    fgColor: fg,
                                    dividerColor: dividerColor,
                                    showDivider: index < contacts.length - 1,
                                    presence: presence,
                                    isRtl: isRtl,
                                    isDark: isDark,
                                    onVoiceCall: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController.startCall(
                                              targetRoomId: room.id,
                                              targetPeerName: room.displayName,
                                              targetPeerUserId: peerId,
                                              video: false,
                                            );
                                          },
                                    onVideoCall: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController.startCall(
                                              targetRoomId: room.id,
                                              targetPeerName: room.displayName,
                                              targetPeerUserId: peerId,
                                              video: true,
                                            );
                                          },
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ],
                  );
                },
              ),
            ),

            // Large translucent header isolated in its own RepaintBoundary.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: RepaintBoundary(
                child: ValueListenableBuilder<double>(
                  valueListenable: _scrollOffset,
                  builder: (context, offset, child) {
                    final progress = (offset / _kCollapseDistance).clamp(0.0, 1.0);
                    final headerColor = context.briskColors.surface1;
                    return Container(
                      height: headerHeight,
                      decoration: BoxDecoration(
                        color: headerColor,
                        border: Border(
                          bottom: BorderSide(
                            color: dividerColor.withValues(
                              alpha: progress > 0.05 ? 1.0 : 0.65,
                            ),
                            width: 1.0,
                          ),
                        ),
                      ),
                      child: child,
                    );
                  },
                  child: headerRow,
                ),
              ),
            ),
          ],
        ),
      ),
    );
      },
    );
  }
}

bool _looksLikeMxid(String value) {
  final trimmed = value.trim();
  return trimmed.startsWith('@') && trimmed.contains(':');
}

String? _resolveHistoryPeerUserId(
  CallHistoryEntry entry,
  RoomSummary? room,
  AppController controller,
) {
  final raw = entry.peerUserId.trim();
  if (_looksLikeMxid(raw)) return raw;
  if (room != null && room.isDirect) {
    final direct = controller.directPeerUserId(room)?.trim() ??
        room.directPeerUserId?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
  }
  return null;
}

class _ActiveCallBanner extends StatelessWidget {
  const _ActiveCallBanner({
    required this.call,
    required this.controller,
    required this.isRtl,
    required this.onReturn,
  });

  final CallController call;
  final AppController controller;
  final bool isRtl;
  final VoidCallback onReturn;

  String _phaseLabel() {
    return switch (call.phase) {
      CallPhase.connected => call.formattedDuration,
      CallPhase.outgoingRinging => isRtl ? 'در حال تماس…' : 'Calling…',
      CallPhase.incomingRinging => isRtl ? 'تماس ورودی…' : 'Incoming call…',
      CallPhase.reconnecting => isRtl ? 'در حال اتصال مجدد…' : 'Reconnecting…',
      _ => isRtl ? 'در حال اتصال…' : 'Connecting…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final room = call.roomId != null ? controller.roomById(call.roomId!) : null;
    final rawPeer = call.peerName?.trim() ?? '';
    final rawRoom = room?.displayName.trim() ?? '';
    final displayName = (rawRoom.isNotEmpty &&
            (rawPeer.isEmpty || (_looksLikeMxid(rawPeer) && !_looksLikeMxid(rawRoom))))
        ? rawRoom
        : (rawPeer.isNotEmpty
            ? rawPeer
            : (isRtl ? 'تماس فعال' : 'Active call'));
    final resolvedPeerId = room != null && room.isDirect
        ? (controller.directPeerUserId(room)?.trim() ?? room.directPeerUserId?.trim())
        : (_looksLikeMxid(rawPeer) ? rawPeer : null);
    final secondaryMxid = (resolvedPeerId != null &&
            resolvedPeerId.isNotEmpty &&
            resolvedPeerId.toLowerCase() != displayName.toLowerCase())
        ? resolvedPeerId
        : null;

    return MobileScaleTap(
      onTap: onReturn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: c.statusOnline,
          borderRadius: BriskRadius.md,
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.20),
                shape: BoxShape.circle,
              ),
              child: Icon(
                call.isVideo ? LucideIcons.video : LucideIcons.phone,
                color: Colors.white,
                size: 19,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.labelStrong(
                      isPersian: isRtl && !_looksLikeMxid(displayName),
                      color: Colors.white,
                    ),
                  ),
                  if (secondaryMxid != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      secondaryMxid,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: BriskType.micro(
                        isPersian: false,
                        color: Colors.white.withValues(alpha: 0.82),
                        tabular: true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 1),
                  Text(
                    isRtl
                        ? '${BriskDigits.localize(_phaseLabel(), isPersian: true)} · لمس برای بازگشت به تماس'
                        : '${_phaseLabel()} · Tap to return to call',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: Colors.white.withValues(alpha: 0.90),
                      tabular: true,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              isRtl ? LucideIcons.chevronLeft : LucideIcons.chevronRight,
              color: Colors.white,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentCallRow extends StatelessWidget {
  const _RecentCallRow({
    required this.entry,
    required this.palette,
    required this.fgColor,
    required this.dividerColor,
    required this.showDivider,
    required this.isRtl,
    required this.isDark,
    this.room,
    this.resolvedPeerUserId,
    this.onRedial,
    this.onRedialVoice,
    this.onRedialVideo,
  });

  final CallHistoryEntry entry;
  final RoomSummary? room;
  final String? resolvedPeerUserId;
  final BriskPalette palette;
  final Color fgColor;
  final Color dividerColor;
  final bool showDivider;
  final bool isRtl;
  final bool isDark;
  final VoidCallback? onRedial;
  final VoidCallback? onRedialVoice;
  final VoidCallback? onRedialVideo;

  static void _syncDayCache({required bool isRtl}) {}

  static String _formatDuration(int totalSeconds, {required bool isRtl}) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return BriskDigits.localize(
      '$m:${s.toString().padLeft(2, '0')}',
      isPersian: isRtl,
    );
  }

  static String _formatTimestamp(int timestampMs, {required bool isRtl}) =>
      BriskDateFormatter.formatChatListTime(timestampMs, isPersian: isRtl);

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isMissed = entry.outcome == CallOutcome.missed;
    final isDeclined = entry.outcome == CallOutcome.declined;

    final Color arrowColor;
    final IconData arrowIcon;
    final String outcomeLabel;

    if (isMissed) {
      arrowColor = c.statusDangerText;
      arrowIcon = LucideIcons.phoneMissed;
      outcomeLabel = isRtl ? 'بی‌پاسخ' : 'Missed';
    } else if (isDeclined) {
      arrowColor = c.statusDangerText;
      arrowIcon = entry.direction == CallDirection.incoming
          ? LucideIcons.phoneMissed
          : LucideIcons.phoneOff;
      outcomeLabel = isRtl ? 'رد شده' : 'Declined';
    } else if (entry.outcome == CallOutcome.cancelled) {
      arrowColor = c.brandText;
      arrowIcon = LucideIcons.phoneOutgoing;
      outcomeLabel = isRtl ? 'لغو شده' : 'Cancelled';
    } else if (entry.direction == CallDirection.incoming) {
      arrowColor = c.statusOnline;
      arrowIcon = LucideIcons.phoneIncoming;
      outcomeLabel = isRtl ? 'ورودی' : 'Incoming';
    } else {
      arrowColor = c.brandText;
      arrowIcon = LucideIcons.phoneOutgoing;
      outcomeLabel = isRtl ? 'خروجی' : 'Outgoing';
    }

    final typeLabel = entry.isVideo
        ? (isRtl ? 'تصویری' : 'Video')
        : (isRtl ? 'صوتی' : 'Voice');
    final durationLabel =
        (entry.outcome == CallOutcome.answered && entry.durationSeconds > 0)
            ? ' · ${_formatDuration(entry.durationSeconds, isRtl: isRtl)}'
            : '';
    final rawEntryName = entry.peerName.trim();
    final rawRoomName = room?.displayName.trim() ?? '';
    final peerLabel = (rawRoomName.isNotEmpty &&
            (rawEntryName.isEmpty ||
                (_looksLikeMxid(rawEntryName) && !_looksLikeMxid(rawRoomName))))
        ? rawRoomName
        : (rawEntryName.isNotEmpty
            ? rawEntryName
            : (resolvedPeerUserId ?? entry.peerUserId));
    final secondaryMxid = (resolvedPeerUserId != null &&
            resolvedPeerUserId!.isNotEmpty &&
            resolvedPeerUserId!.toLowerCase() != peerLabel.toLowerCase())
        ? resolvedPeerUserId
        : null;

    return Stack(
      children: [
        Positioned.fill(
          child: InkWell(
            onTap: onRedial,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isMissed || isDeclined
                          ? c.statusDangerSubtle
                          : c.surface2,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(arrowIcon, size: 19, color: arrowColor),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                peerLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: _looksLikeMxid(peerLabel)
                                    ? TextDirection.ltr
                                    : null,
                                style: BriskType.sectionTitle(
                                  isPersian: isRtl && !_looksLikeMxid(peerLabel),
                                  color: isMissed ? arrowColor : c.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _formatTimestamp(entry.timestampMs, isRtl: isRtl),
                              style: BriskType.micro(
                                isPersian: isRtl,
                                color: c.textMuted,
                                tabular: true,
                              ),
                            ),
                          ],
                        ),
                        if (secondaryMxid != null) ...[
                          const SizedBox(height: 1),
                          Text(
                            secondaryMxid,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: BriskType.micro(
                              isPersian: false,
                              color: c.textMuted,
                              tabular: true,
                            ),
                          ),
                        ],
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              entry.isVideo
                                  ? LucideIcons.video
                                  : LucideIcons.phone,
                              size: 13,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '$typeLabel · $outcomeLabel$durationLabel',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.caption(
                                  isPersian: isRtl,
                                  color: isMissed ? arrowColor : c.textSecondary,
                                  tabular: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  MobileScaleTap(
                    onTap: onRedialVoice,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: c.surface2,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        LucideIcons.phone,
                        size: 17,
                        color: onRedialVoice != null ? c.brandText : c.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  MobileScaleTap(
                    onTap: onRedialVideo,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: c.surface2,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        LucideIcons.video,
                        size: 18,
                        color: onRedialVideo != null ? c.brandText : c.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (showDivider)
          PositionedDirectional(
            bottom: 0,
            start: 66,
            end: 12,
            child: Divider(
              height: 1,
              thickness: 0.6,
              color: dividerColor,
            ),
          ),
      ],
    );
  }
}

class _CallContactRow extends StatelessWidget {
  const _CallContactRow({
    required this.room,
    required this.controller,
    required this.palette,
    required this.fgColor,
    required this.dividerColor,
    required this.showDivider,
    required this.presence,
    required this.isRtl,
    required this.isDark,
    this.onVoiceCall,
    this.onVideoCall,
  });

  final RoomSummary room;
  final AppController controller;
  final BriskPalette palette;
  final Color fgColor;
  final Color dividerColor;
  final bool showDivider;
  final UserPresenceInfo? presence;
  final bool isRtl;
  final bool isDark;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isOnline = presence?.isOnline ?? false;
    final peerId = controller.directPeerUserId(room)?.trim() ??
        room.directPeerUserId?.trim();
    final showPeerId = peerId != null &&
        peerId.isNotEmpty &&
        peerId.toLowerCase() != room.displayName.trim().toLowerCase();
    final subtitle = presence != null
        ? formatLastSeen(
            presence!,
            isRtl: isRtl,
            privacy: controller.presenceStore.lastSeenPrivacy,
          )
        : (isRtl ? 'تماس مستقیم' : 'Direct call');

    return Stack(
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                BriskAvatar(
                  initials: BriskAvatarHelper.initialsFor(room.displayName),
                  color: BriskAvatarHelper.toneFor(room.id, c),
                  size: 46,
                  showStatusDot: isOnline,
                  statusDotColor: c.statusOnline,
                  statusRingColor: c.canvas,
                  imageBytes: controller.cachedAvatarBytes(room.avatarUrl),
                  imageKey: room.avatarUrl,
                  imageLoader: room.avatarUrl != null
                      ? () => controller.getAvatarBytes(room.avatarUrl!)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        room.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.sectionTitle(
                          isPersian: isRtl,
                          color: c.textPrimary,
                        ),
                      ),
                      if (showPeerId) ...[
                        const SizedBox(height: 1),
                        Text(
                          peerId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: BriskType.micro(
                            isPersian: false,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                      const SizedBox(height: 1.5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.caption(
                          isPersian: isRtl,
                          color: isOnline ? c.statusOnline : c.textMuted,
                          weight: isOnline ? FontWeight.w500 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                MobileScaleTap(
                  onTap: onVoiceCall,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      LucideIcons.phone,
                      size: 18,
                      color: onVoiceCall != null ? c.brandText : c.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                MobileScaleTap(
                  onTap: onVideoCall,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      LucideIcons.video,
                      size: 19,
                      color: onVideoCall != null ? c.brandText : c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          PositionedDirectional(
            bottom: 0,
            start: 70,
            end: 12,
            child: Divider(
              height: 1,
              thickness: 0.6,
              color: dividerColor,
            ),
          ),
      ],
    );
  }
}

class _EmptyCallsState extends StatelessWidget {
  const _EmptyCallsState({
    required this.isRtl,
    required this.accent,
    required this.muted,
    required this.isDark,
    required this.onStartNew,
  });

  final bool isRtl;
  final Color accent;
  final Color muted;
  final bool isDark;
  final VoidCallback onStartNew;

  @override
  Widget build(BuildContext context) {
    return BriskEmptyState(
      icon: LucideIcons.phone,
      title: isRtl ? 'هنوز مخاطبی برای تماس نیست' : 'No contacts to call yet',
      subtitle: isRtl
          ? 'گفتگوی جدیدی آغاز کنید تا تماس صوتی یا تصویری برقرار کنید.'
          : 'Start a direct chat to make voice or video calls.',
      actionLabel: isRtl ? 'شروع گفتگو' : 'New chat',
      onAction: onStartNew,
      isPersian: isRtl,
    );
  }
}
