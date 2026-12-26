import 'dart:ui';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../core/theme.dart';
import '../../services/call_controller.dart';
import '../../services/call_history_store.dart';
import '../../services/call_models.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import '../../state/app_controller.dart';
import '../new_chat_dialog.dart';
import '../widgets/brisk_icons.dart';
import 'mobile_motion.dart';

/// Clean mobile Calls tab matching Brisk's frosted aesthetic.
class MobileCallsView extends StatelessWidget {
  const MobileCallsView({
    super.key,
    required this.controller,
    this.callController,
  });

  final AppController controller;
  final CallController? callController;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = controller.strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mediaPadding = MediaQuery.paddingOf(context);
    final contacts = controller.allRooms
        .where((r) => r.isDirect && !r.isInvite && !r.isAdminRoom)
        .toList();

    final useBlur = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final headerHeight = 60.0 + mediaPadding.top;
    final headerTint = useBlur
        ? (isDark
            ? p.sidebarBg.withValues(alpha: 0.78)
            : Colors.white.withValues(alpha: 0.84))
        : p.headerBg.withValues(alpha: 0.94);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    final headerBar = Container(
      height: headerHeight,
      padding: EdgeInsets.fromLTRB(
        20,
        mediaPadding.top,
        12,
        0,
      ),
      decoration: BoxDecoration(
        color: headerTint,
        border: Border(
          bottom: BorderSide(color: dividerColor, width: 0.7),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              isRtl ? 'تماس‌ها' : 'Calls',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: isRtl ? 0 : -0.6,
                color: isDark ? Colors.white : const Color(0xFF141B22),
              ),
            ),
          ),
          MobileScaleTap(
            onTap: () => showNewChatDialog(context, controller),
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.18 : 0.12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: p.accent.withValues(alpha: 0.25),
                  width: 0.75,
                ),
              ),
              child: Icon(
                Icons.add_call,
                size: 20,
                color: p.accent,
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

                  return CustomScrollView(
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
                                  listenable: callController!,
                                  builder: (context, _) {
                                    final call = callController!;
                                    if (!call.isInCall) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                                      child: _ActiveCallBanner(
                                        call: call,
                                        isRtl: isRtl,
                                        onReturn: () {
                                          MobileHaptics.tap();
                                          if (!call.stageExpanded) {
                                            call.toggleStageExpanded();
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
                            sliver: SliverList.separated(
                              addRepaintBoundaries: false,
                              itemCount: recentCalls.length,
                              separatorBuilder: (_, _) => Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 66,
                                  end: 12,
                                ),
                                child: Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  color: dividerColor,
                                ),
                              ),
                              itemBuilder: (context, index) {
                                final entry = recentCalls[index];
                                return RepaintBoundary(
                                  key: ValueKey('recent-call-${entry.id}'),
                                  child: _RecentCallRow(
                                    entry: entry,
                                    isRtl: isRtl,
                                    isDark: isDark,
                                    onRedial: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              video: entry.isVideo,
                                            );
                                          },
                                    onRedialVoice: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              video: false,
                                            );
                                          },
                                    onRedialVideo: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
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
                            sliver: SliverList.separated(
                              addRepaintBoundaries: false,
                              itemCount: contacts.length,
                              separatorBuilder: (_, _) => Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 70,
                                  end: 12,
                                ),
                                child: Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  color: dividerColor,
                                ),
                              ),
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
                                    presence: presence,
                                    isRtl: isRtl,
                                    isDark: isDark,
                                    onVoiceCall: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController!.startCall(
                                              targetRoomId: room.id,
                                              targetPeerName: room.displayName,
                                              video: false,
                                            );
                                          },
                                    onVideoCall: callController == null
                                        ? null
                                        : () {
                                            MobileHaptics.tap();
                                            callController!.startCall(
                                              targetRoomId: room.id,
                                              targetPeerName: room.displayName,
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

            // Large translucent header.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: RepaintBoundary(
                child: useBlur
                    ? ClipRect(
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                          child: headerBar,
                        ),
                      )
                    : headerBar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveCallBanner extends StatelessWidget {
  const _ActiveCallBanner({
    required this.call,
    required this.isRtl,
    required this.onReturn,
  });

  final CallController call;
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
    final activeGreen = const Color(0xFF2EA67D);
    return MobileScaleTap(
      onTap: onReturn,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              activeGreen,
              const Color(0xFF238A68),
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: activeGreen.withValues(alpha: 0.30),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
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
                call.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    call.peerName ?? (isRtl ? 'تماس فعال' : 'Active call'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    isRtl
                        ? '${_phaseLabel()} · لمس برای بازگشت به تماس'
                        : '${_phaseLabel()} · Tap to return to call',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.88),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
              color: Colors.white,
              size: 22,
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
    required this.isRtl,
    required this.isDark,
    this.onRedial,
    this.onRedialVoice,
    this.onRedialVideo,
  });

  final CallHistoryEntry entry;
  final bool isRtl;
  final bool isDark;
  final VoidCallback? onRedial;
  final VoidCallback? onRedialVoice;
  final VoidCallback? onRedialVideo;

  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static final DateFormat _weekdayFmt = DateFormat('EEE');
  static final DateFormat _monthDayFmt = DateFormat('MMM d');
  static final DateFormat _fullDateFmt = DateFormat('y/M/d');

  static String _formatDuration(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _formatTimestamp(int timestampMs, {required bool isRtl}) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(day).inDays;

    if (diffDays <= 0) return _timeFmt.format(dt);
    if (diffDays == 1) return isRtl ? 'دیروز' : 'Yesterday';
    if (diffDays < 7) return _weekdayFmt.format(dt);
    if (dt.year == now.year) return _monthDayFmt.format(dt);
    return _fullDateFmt.format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    final isMissed = entry.outcome == CallOutcome.missed;
    final isDeclined = entry.outcome == CallOutcome.declined;

    final Color arrowColor;
    final IconData arrowIcon;
    final String outcomeLabel;

    if (isMissed) {
      arrowColor = const Color(0xFFFF453A);
      arrowIcon = Icons.call_missed_rounded;
      outcomeLabel = isRtl ? 'بی‌پاسخ' : 'Missed';
    } else if (isDeclined) {
      arrowColor = const Color(0xFFFF453A);
      arrowIcon = entry.direction == CallDirection.incoming
          ? Icons.call_missed_rounded
          : Icons.call_missed_outgoing_rounded;
      outcomeLabel = isRtl ? 'رد شده' : 'Declined';
    } else if (entry.outcome == CallOutcome.cancelled) {
      arrowColor = const Color(0xFF4F8FF7);
      arrowIcon = Icons.call_made_rounded;
      outcomeLabel = isRtl ? 'لغو شده' : 'Cancelled';
    } else if (entry.direction == CallDirection.incoming) {
      arrowColor = const Color(0xFF34C759);
      arrowIcon = Icons.call_received_rounded;
      outcomeLabel = isRtl ? 'ورودی' : 'Incoming';
    } else {
      arrowColor = const Color(0xFF4F8FF7);
      arrowIcon = Icons.call_made_rounded;
      outcomeLabel = isRtl ? 'خروجی' : 'Outgoing';
    }

    final typeLabel = entry.isVideo
        ? (isRtl ? 'تصویری' : 'Video')
        : (isRtl ? 'صوتی' : 'Voice');
    final durationLabel =
        (entry.outcome == CallOutcome.answered && entry.durationSeconds > 0)
            ? ' · ${_formatDuration(entry.durationSeconds)}'
            : '';
    final peerLabel = entry.peerName.trim().isNotEmpty
        ? entry.peerName.trim()
        : entry.peerUserId;

    return InkWell(
      onTap: onRedial,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: arrowColor.withValues(alpha: isDark ? 0.16 : 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(arrowIcon, size: 21, color: arrowColor),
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
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: isMissed ? arrowColor : fg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatTimestamp(entry.timestampMs, isRtl: isRtl),
                        style: TextStyle(
                          fontSize: 12,
                          color: p.mutedText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2.5),
                  Row(
                    children: [
                      Icon(
                        entry.isVideo
                            ? Icons.videocam_rounded
                            : Icons.call_rounded,
                        size: 13.5,
                        color: p.mutedText,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '$typeLabel · $outcomeLabel$durationLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isMissed ? arrowColor.withValues(alpha: 0.9) : p.mutedText,
                            fontWeight: isMissed ? FontWeight.w500 : FontWeight.w400,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            MobileScaleTap(
              onTap: onRedialVoice,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.call_outlined,
                  size: 18,
                  color: onRedialVoice != null ? p.accent : p.mutedText,
                ),
              ),
            ),
            const SizedBox(width: 6),
            MobileScaleTap(
              onTap: onRedialVideo,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.videocam_outlined,
                  size: 19,
                  color: onRedialVideo != null ? p.accent : p.mutedText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallContactRow extends StatelessWidget {
  const _CallContactRow({
    required this.room,
    required this.controller,
    required this.presence,
    required this.isRtl,
    required this.isDark,
    this.onVoiceCall,
    this.onVideoCall,
  });

  final RoomSummary room;
  final AppController controller;
  final UserPresenceInfo? presence;
  final bool isRtl;
  final bool isDark;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    final isOnline = presence?.isOnline ?? false;
    final subtitle = presence != null
        ? formatLastSeen(
            presence!,
            isRtl: isRtl,
            privacy: controller.presenceStore.lastSeenPrivacy,
          )
        : (isRtl ? 'تماس مستقیم' : 'Direct call');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Row(
        children: [
          BriskAvatar(
            initials: room.initials,
            color: p.accent,
            size: 46,
            showStatusDot: isOnline,
            statusDotColor: const Color(0xFF2ECC71),
            statusRingColor: p.chatBg,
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
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isOnline ? const Color(0xFF2EA67D) : p.mutedText,
                    fontWeight: isOnline ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          MobileScaleTap(
            onTap: onVoiceCall,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.call_outlined,
                size: 19,
                color: onVoiceCall != null ? p.accent : p.mutedText,
              ),
            ),
          ),
          const SizedBox(width: 8),
          MobileScaleTap(
            onTap: onVideoCall,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.videocam_outlined,
                size: 20,
                color: onVideoCall != null ? p.accent : p.mutedText,
              ),
            ),
          ),
        ],
      ),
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
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.call_outlined, size: 32, color: accent),
          ),
          const SizedBox(height: 16),
          Text(
            isRtl ? 'هنوز مخاطبی برای تماس نیست' : 'No contacts to call yet',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isRtl
                ? 'گفتگوی جدیدی آغاز کنید تا تماس صوتی یا تصویری برقرار کنید.'
                : 'Start a direct chat to make crisp voice or video calls.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: muted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          MobileScaleTap(
            onTap: onStartNew,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                isRtl ? 'شروع گفتگو' : 'New Chat',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
