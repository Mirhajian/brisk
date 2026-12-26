import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../services/call_controller.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import '../call_overlay.dart';
import '../new_chat_dialog.dart';
import '../saved_messages_view.dart';
import '../settings_view.dart';
import '../widgets/brisk_icons.dart';
import '../widgets/peer_profile_view.dart';
import '../widgets/user_not_found_dialog.dart';
import '../widgets/user_profile_modal.dart';
import 'mobile_bottom_tab_bar.dart';
import 'mobile_calls_view.dart';
import 'mobile_chat_list_view.dart';
import 'mobile_motion.dart';
import 'mobile_timeline_view.dart';

/// Root mobile coordinator for Android and iOS.
///
/// Desktop/macOS layouts remain completely untouched in `ShellScreen`.
class MobileShell extends StatefulWidget {
  const MobileShell({
    super.key,
    required this.controller,
    this.callController,
  });

  final AppController controller;
  final CallController? callController;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> with TickerProviderStateMixin {
  MobileTab _activeTab = MobileTab.chats;
  SettingsCategory _settingsInitialCategory = SettingsCategory.appearance;
  bool Function()? _settingsBackHandler;
  bool _showTimeline = false;
  bool _showPeerProfile = false;
  String? _lastProfileRoomId;

  late final AnimationController _timelineAnim;
  late final AnimationController _savedAnim;
  late final AnimationController _profileAnim;

  bool _lastShowingSaved = false;

  @override
  void initState() {
    super.initState();
    _timelineAnim = AnimationController(
      vsync: this,
      duration: MobileDurations.normal,
    );
    _savedAnim = AnimationController(
      vsync: this,
      duration: MobileDurations.normal,
    );
    _profileAnim = AnimationController(
      vsync: this,
      duration: MobileDurations.normal,
    );
    _lastShowingSaved = widget.controller.showingSavedMessages;
    if (_lastShowingSaved) {
      _savedAnim.value = 1.0;
    }
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _timelineAnim.dispose();
    _savedAnim.dispose();
    _profileAnim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final c = widget.controller;
    final nowSaved = c.showingSavedMessages;
    if (nowSaved != _lastShowingSaved) {
      _lastShowingSaved = nowSaved;
      _syncAnim(_savedAnim, nowSaved);
    }

    if (_showPeerProfile && c.selectedRoomId != _lastProfileRoomId) {
      _showPeerProfile = false;
      _lastProfileRoomId = null;
      _syncAnim(_profileAnim, false);
    }

    if (_showTimeline && c.selectedRoom == null) {
      _showTimeline = false;
      _syncAnim(_timelineAnim, false);
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _syncAnim(AnimationController ctrl, bool open) {
    if (!mounted) return;
    if (!widget.controller.animationsEnabled) {
      ctrl.value = open ? 1.0 : 0.0;
      return;
    }
    if (open) {
      ctrl.forward();
    } else {
      ctrl.reverse();
    }
  }

  bool get _hasPushedRoute =>
      widget.controller.showingSavedMessages ||
      (_showTimeline && widget.controller.selectedRoom != null) ||
      _showPeerProfile;

  bool get _canPopRoot =>
      !_hasPushedRoute && _activeTab == MobileTab.chats;

  void _handleSystemBack() {
    final c = widget.controller;
    if (_showPeerProfile) {
      _closePeerProfile();
    } else if (c.showingSavedMessages) {
      _closeSavedMessages();
    } else if (_showTimeline && c.selectedRoom != null) {
      _closeTimeline();
    } else if (_activeTab == MobileTab.settings) {
      if (_settingsBackHandler?.call() == true) return;
      _selectTab(MobileTab.chats);
    } else if (_activeTab != MobileTab.chats) {
      _selectTab(MobileTab.chats);
    }
  }

  void _openPrivacySettings() {
    FocusScope.of(context).unfocus();
    setState(() {
      _showPeerProfile = false;
      _showTimeline = false;
      _settingsInitialCategory = SettingsCategory.privacy;
      _activeTab = MobileTab.settings;
    });
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, false);
    widget.controller.setSidebarSection(AppSidebarSection.settings);
    widget.controller.onOpenEncryptionSettings?.call();
  }

  void _openRoomById(String roomId) {
    final c = widget.controller;
    FocusScope.of(context).unfocus();
    c.setShowingSavedMessages(false);
    unawaited(c.selectRoom(roomId));
    setState(() {
      _activeTab = MobileTab.chats;
      _showPeerProfile = false;
      _showTimeline = true;
    });
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, true);
  }

  void _closeTimeline() {
    FocusScope.of(context).unfocus();
    setState(() {
      _showPeerProfile = false;
      _showTimeline = false;
    });
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, false);
  }

  void _openSavedMessages() {
    FocusScope.of(context).unfocus();
    widget.controller.setShowingSavedMessages(true);
    setState(() {
      _activeTab = MobileTab.chats;
      _showPeerProfile = false;
    });
    _syncAnim(_profileAnim, false);
    _syncAnim(_savedAnim, true);
  }

  void _closeSavedMessages() {
    FocusScope.of(context).unfocus();
    widget.controller.setShowingSavedMessages(false);
    _syncAnim(_savedAnim, false);
  }

  void _openPeerProfile() {
    final room = widget.controller.selectedRoom;
    if (room == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _showPeerProfile = true;
      _lastProfileRoomId = room.id;
    });
    _syncAnim(_profileAnim, true);
  }

  void _closePeerProfile() {
    if (!_showPeerProfile) return;
    setState(() {
      _showPeerProfile = false;
      _lastProfileRoomId = null;
    });
    _syncAnim(_profileAnim, false);
  }

  void _selectTab(MobileTab tab) {
    if (_activeTab == tab) return;
    setState(() => _activeTab = tab);
    switch (tab) {
      case MobileTab.chats:
        widget.controller.setSidebarSection(AppSidebarSection.chats);
      case MobileTab.calls:
        widget.controller.setSidebarSection(AppSidebarSection.calls);
      case MobileTab.settings:
        widget.controller.setSidebarSection(AppSidebarSection.settings);
    }
  }

  Future<void> _openUserProfileById(String rawId) async {
    final c = widget.controller;
    final userId = c.normalizeMentionToUserId(rawId);
    if (userId.isEmpty) return;
    final isOwn = c.session?.userId.toLowerCase() == userId.toLowerCase();
    String displayName = userId.split(':').first.replaceFirst('@', '');
    String? avatarUrl;
    String? role;
    for (final m in c.currentMembers) {
      if (m.userId.toLowerCase() == userId.toLowerCase()) {
        displayName = m.displayName.isNotEmpty ? m.displayName : displayName;
        avatarUrl = m.avatarUrl;
        role = m.role;
        break;
      }
    }
    if (!isOwn && avatarUrl == null) {
      try {
        final lookup = await c.matrixService.getUserProfile(userId);
        if (!lookup.exists) {
          if (!mounted) return;
          await showUserNotFoundDialog(
            context,
            username: userId,
            isRtl: c.strings.isRtl,
            animate: c.animationsEnabled,
          );
          return;
        }
        if (lookup.displayName != null &&
            lookup.displayName!.trim().isNotEmpty) {
          displayName = lookup.displayName!.trim();
        }
        avatarUrl = lookup.avatarUrl;
      } catch (_) {}
    } else if (isOwn) {
      displayName = c.myProfile?.displayName ?? displayName;
      avatarUrl = c.myProfile?.avatarUrl ?? avatarUrl;
    }
    if (!mounted) return;
    unawaited(c.refreshUserPresence(userId));
    await showUserProfileModal(
      context: context,
      userId: userId,
      displayName: displayName,
      avatarUrl: avatarUrl,
      role: role,
      presence: c.presenceStore.profileFor(userId),
      lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
      isOwnProfile: isOwn,
      strings: c.strings,
      avatarLoader: c.getAvatarBytes,
      onMessage: isOwn
          ? null
          : () async {
              final dmId = await c.matrixService.createDm(userId);
              c.setShowingSavedMessages(false);
              c.setSidebarSection(AppSidebarSection.chats);
              await c.selectRoom(dmId);
              if (mounted) {
                setState(() {
                  _activeTab = MobileTab.chats;
                  _showPeerProfile = false;
                  _showTimeline = true;
                });
                _syncAnim(_profileAnim, false);
                _syncAnim(_timelineAnim, true);
              }
            },
      onVoiceCall: (!isOwn && widget.callController != null)
          ? () async {
              final dmId = await c.matrixService.createDm(userId);
              c.setShowingSavedMessages(false);
              await c.selectRoom(dmId);
              await widget.callController!.startCall(
                targetRoomId: dmId,
                targetPeerName: displayName,
                video: false,
              );
            }
          : null,
      onVideoCall: (!isOwn && widget.callController != null)
          ? () async {
              final dmId = await c.matrixService.createDm(userId);
              c.setShowingSavedMessages(false);
              await c.selectRoom(dmId);
              await widget.callController!.startCall(
                targetRoomId: dmId,
                targetPeerName: displayName,
                video: true,
              );
            }
          : null,
      onBioSaved: isOwn ? c.updateMyBio : null,
      onStatusSaved: isOwn ? c.updateMyStatus : null,
      onActivitySaved: isOwn ? c.updateMyActivity : null,
    );
  }

  Future<void> _showAccountSwitcherSheet() {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.palette;
    final fg = isDark ? Colors.white : const Color(0xFF141B22);
    final activeId = c.session?.userId;

    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final bottomInset = MediaQuery.paddingOf(sheetCtx).bottom;
        return Directionality(
          textDirection: s.direction,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? p.surfaceElevated.withValues(alpha: 0.88)
                        : Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : Colors.white.withValues(alpha: 0.85),
                      width: 0.85,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: p.mutedText.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Text(
                          isRtl ? 'حساب‌های کاربری' : 'Accounts',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final acc in c.accounts) ...[
                        _AccountSheetRow(
                          userId: acc.userId,
                          displayName: c.profileForAccount(acc.userId)?.displayName,
                          avatarUrl: c.profileForAccount(acc.userId)?.avatarUrl,
                          controller: c,
                          active: acc.userId == activeId,
                          textColor: fg,
                          onTap: () {
                            MobileHaptics.selection();
                            Navigator.of(sheetCtx).pop();
                            if (acc.userId != activeId) {
                              unawaited(c.switchAccount(acc.userId));
                            }
                          },
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Divider(height: 1, color: p.divider),
                      ),
                      MobileScaleTap(
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          c.startAddAccount();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.accent.withValues(alpha: 0.14),
                                ),
                                child: Icon(
                                  Icons.add_rounded,
                                  size: 20,
                                  color: p.accent,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                isRtl ? 'افزودن حساب کاربری' : 'Add Account',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: p.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _accountInitials() {
    final c = widget.controller;
    final myName = c.myProfile?.displayName?.trim() ?? '';
    if (myName.isNotEmpty) {
      return String.fromCharCodes(myName.runes.take(2)).toUpperCase();
    }
    final local = (c.session?.userId ?? 'ME')
        .replaceFirst('@', '')
        .split(':')
        .first
        .trim();
    if (local.isEmpty) return 'ME';
    return String.fromCharCodes(local.runes.take(2)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final animate = c.animationsEnabled;
    final media = MediaQuery.of(context);
    final keyboardOpen = media.viewInsets.bottom > 16;
    final showTabBar = !_hasPushedRoute && !keyboardOpen;

    final statusBarStyle = isDark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;

    return Directionality(
      textDirection: s.direction,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: statusBarStyle,
        child: PopScope(
          canPop: _canPopRoot,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _handleSystemBack();
          },
          child: Scaffold(
            resizeToAvoidBottomInset: true,
            body: Builder(
              builder: (context) {
                final room = c.selectedRoom;
                final myAvatarUrl = c.myProfile?.avatarUrl;

                final baseTabs = RepaintBoundary(
                  child: IndexedStack(
                    index: _activeTab.index,
                    children: [
                      RepaintBoundary(
                        child: MobileChatListView(
                          controller: c,
                          onOpenNewChat: () => showNewChatDialog(context, c),
                          onSelectRoom: _openRoomById,
                          onOpenSavedMessages: _openSavedMessages,
                          onOpenAccountSwitcher: _showAccountSwitcherSheet,
                        ),
                      ),
                      RepaintBoundary(
                        child: MobileCallsView(
                          controller: c,
                          callController: widget.callController,
                        ),
                      ),
                      RepaintBoundary(
                        child: MediaQuery(
                          data: media.copyWith(
                            padding: media.padding.copyWith(
                              bottom: media.padding.bottom + 92,
                            ),
                          ),
                          child: InlineSettingsWorkspace(
                            controller: c,
                            initialCategory: _settingsInitialCategory,
                            onRegisterBackHandler: (fn) =>
                                _settingsBackHandler = fn,
                            onClose: () => _selectTab(MobileTab.chats),
                          ),
                        ),
                      ),
                    ],
                  ),
                );

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Base tab stack with fractional parallax shift when a route pushes over it.
                    AnimatedBuilder(
                      animation: Listenable.merge([_timelineAnim, _savedAnim]),
                      builder: (context, child) {
                        final t = (_timelineAnim.value > _savedAnim.value
                                ? _timelineAnim.value
                                : _savedAnim.value)
                            .clamp(0.0, 1.0);
                        final curved = MobileCurves.springOut.transform(t);
                        final shiftFrac = (isRtl ? 1.0 : -1.0) * 0.22 * curved;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            FractionalTranslation(
                              translation: Offset(shiftFrac, 0),
                              child: child,
                            ),
                            if (t > 0.001)
                              IgnorePointer(
                                child: ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.20 * curved),
                                ),
                              ),
                          ],
                        );
                      },
                      child: baseTabs,
                    ),

                    // Pushed Timeline route (fractional slide so rotation never stretches/jumps).
                    AnimatedBuilder(
                      animation: Listenable.merge([_timelineAnim, _profileAnim]),
                      builder: (context, child) {
                        final t = _timelineAnim.value;
                        if (t <= 0.001 || room == null) {
                          return const SizedBox.shrink();
                        }
                        final curved = MobileCurves.springOut.transform(t);
                        final pushFrac = (isRtl ? -1.0 : 1.0) * (1.0 - curved);
                        final profileCurved =
                            MobileCurves.springOut.transform(_profileAnim.value);
                        final profileShiftFrac =
                            (isRtl ? 1.0 : -1.0) * 0.22 * profileCurved;
                        return FractionalTranslation(
                          translation: Offset(pushFrac + profileShiftFrac, 0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.22 * curved),
                                  blurRadius: 24,
                                  offset: Offset(isRtl ? 6 : -6, 0),
                                ),
                              ],
                            ),
                            child: child,
                          ),
                        );
                      },
                      child: room != null
                          ? RepaintBoundary(
                              child: MobileTimelineView(
                                controller: c,
                                callController: widget.callController,
                                onBack: _closeTimeline,
                                onOpenProfile: _openPeerProfile,
                                onOpenUserProfile: _openUserProfileById,
                                onOpenPrivacySettings: _openPrivacySettings,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),

                    // Pushed Saved Messages route.
                    if (c.showingSavedMessages || !_savedAnim.isDismissed)
                      AnimatedBuilder(
                        animation: _savedAnim,
                        builder: (context, child) {
                          final t = _savedAnim.value;
                          if (t <= 0.001) return const SizedBox.shrink();
                          final curved = MobileCurves.springOut.transform(t);
                          final pushFrac = (isRtl ? -1.0 : 1.0) * (1.0 - curved);
                          return FractionalTranslation(
                            translation: Offset(pushFrac, 0),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.22 * curved),
                                    blurRadius: 24,
                                    offset: Offset(isRtl ? 6 : -6, 0),
                                  ),
                                ],
                              ),
                              child: child,
                            ),
                          );
                        },
                        child: RepaintBoundary(
                          child: MobileEdgeSwipeBack(
                            isRtl: isRtl,
                            onBack: _closeSavedMessages,
                            child: SavedMessagesView(
                              store: c.savedMessagesStore,
                              isRtl: isRtl,
                              wallpaper: c.wallpaper,
                              fontSize: c.messageFontSize,
                              bubbleRadius: c.bubbleRadius,
                              animationsEnabled: animate,
                              showBackButton: true,
                              reserveTrafficLightSpace: false,
                              onMentionTap: _openUserProfileById,
                              mentionResolver: c.resolveMentionPreview,
                              onClose: _closeSavedMessages,
                            ),
                          ),
                        ),
                      ),

                    // Pushed Peer Profile route.
                    if (room != null && (_showPeerProfile || !_profileAnim.isDismissed))
                      AnimatedBuilder(
                        animation: _profileAnim,
                        builder: (context, child) {
                          final t = _profileAnim.value;
                          if (t <= 0.001) return const SizedBox.shrink();
                          final curved = MobileCurves.springOut.transform(t);
                          final pushFrac = (isRtl ? -1.0 : 1.0) * (1.0 - curved);
                          return FractionalTranslation(
                            translation: Offset(pushFrac, 0),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.22 * curved),
                                    blurRadius: 24,
                                    offset: Offset(isRtl ? 6 : -6, 0),
                                  ),
                                ],
                              ),
                              child: child,
                            ),
                          );
                        },
                        child: RepaintBoundary(
                          child: MobileEdgeSwipeBack(
                            isRtl: isRtl,
                            onBack: _closePeerProfile,
                            child: PeerProfileView(
                              room: room,
                              members: c.currentMembers,
                              messages: c.currentMessages,
                              isMuted: c.isMuted(room.id),
                              strings: s,
                              onBack: _closePeerProfile,
                              onToggleMute: () => c.toggleMute(room.id),
                              onSearchTap: () {
                                _closePeerProfile();
                                if (!c.showInChatSearch) c.toggleInChatSearch();
                              },
                              onVoiceCall: widget.callController != null &&
                                      !room.isAdminRoom &&
                                      !room.isInvite
                                  ? () => widget.callController!.startCall(
                                        targetRoomId: room.id,
                                        targetPeerName: room.displayName,
                                        video: false,
                                      )
                                  : null,
                              onVideoCall: widget.callController != null &&
                                      !room.isAdminRoom &&
                                      !room.isInvite
                                  ? () => widget.callController!.startCall(
                                        targetRoomId: room.id,
                                        targetPeerName: room.displayName,
                                        video: true,
                                      )
                                  : null,
                              mediaLoader: c.getMediaBytes,
                              avatarLoader: c.getAvatarBytes,
                              encryptionStatus: c.encryptionStatus,
                              peerPresence: room.isDirect
                                  ? (() {
                                      final peerId = c.directPeerUserId(room);
                                      return peerId != null
                                          ? c.presenceStore.profileFor(peerId)
                                          : null;
                                    })()
                                  : null,
                              memberPresences: c.presenceStore.profiles,
                              lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
                              reserveTrafficLightSpace: false,
                              onMemberTap: _openUserProfileById,
                            ),
                          ),
                        ),
                      ),

                    // Floating frosted glass bottom tab bar.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        ignoring: !showTabBar,
                        child: AnimatedSlide(
                          duration: animate ? MobileDurations.normal : Duration.zero,
                          curve: MobileCurves.springOut,
                          offset: showTabBar ? Offset.zero : const Offset(0, 1.35),
                          child: AnimatedOpacity(
                            duration: animate ? MobileDurations.fast : Duration.zero,
                            opacity: showTabBar ? 1.0 : 0.0,
                            child: MobileGlassTabBar(
                              activeTab: _activeTab,
                              onSelect: _selectTab,
                              unreadChats: c.totalUnreadCount,
                              missedCalls: 0,
                              accountInitials: _accountInitials(),
                              accountAvatarBytes: c.cachedAvatarBytes(myAvatarUrl),
                              onAccountLongPress: _showAccountSwitcherSheet,
                              isRtl: isRtl,
                              animationsEnabled: animate,
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Global incoming / active call overlay.
                    if (widget.callController != null)
                      CallOverlayLayer(callController: widget.callController!),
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

class _AccountSheetRow extends StatelessWidget {
  const _AccountSheetRow({
    required this.userId,
    required this.displayName,
    required this.avatarUrl,
    required this.controller,
    required this.active,
    required this.textColor,
    required this.onTap,
  });

  final String userId;
  final String? displayName;
  final String? avatarUrl;
  final AppController controller;
  final bool active;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cleanLocal = userId.replaceFirst('@', '').split(':').first;
    final title = (displayName != null && displayName!.trim().isNotEmpty)
        ? displayName!.trim()
        : cleanLocal;
    final initials = String.fromCharCodes(title.runes.take(2)).toUpperCase();

    return MobileScaleTap(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: active ? p.accent.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                BriskAvatar(
                  initials: initials.isEmpty ? '?' : initials,
                  color: active ? p.accent : const Color(0xFF5A728A),
                  size: 40,
                  fontSize: 13.5,
                  imageBytes: controller.cachedAvatarBytes(avatarUrl),
                  imageKey: avatarUrl,
                  imageLoader: (avatarUrl != null && avatarUrl!.isNotEmpty)
                      ? () => controller.getAvatarBytes(avatarUrl!)
                      : null,
                ),
                if (active)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2EA67D),
                        shape: BoxShape.circle,
                        border: Border.all(color: p.sidebarBg, width: 2),
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 9,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      userId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.mutedText),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
