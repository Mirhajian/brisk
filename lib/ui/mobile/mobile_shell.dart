import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import '../../services/call_controller.dart';
import '../../services/models.dart';
import '../../state/app_controller.dart';
import '../call_overlay.dart';
import '../design/design_system.dart';
import '../new_chat_dialog.dart';
import '../settings_view.dart';
import '../widgets/brisk_icons.dart';
import '../widgets/motion.dart';
import '../widgets/moderation_and_account_dialogs.dart';
import '../widgets/peer_profile_view.dart';
import '../widgets/qr_contact_dialog.dart';
import '../widgets/saved_messages_panel.dart';
import '../widgets/update_banner.dart';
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
  String? _lastObservedUserId;
  String? _lastObservedRoomId;

  static const BoxShadow _kLtrRouteShadow = BoxShadow(
    color: Color(0x30000000),
    blurRadius: 20,
    offset: Offset(-6, 0),
  );
  static const BoxShadow _kRtlRouteShadow = BoxShadow(
    color: Color(0x30000000),
    blurRadius: 20,
    offset: Offset(6, 0),
  );

  late final AnimationController _timelineAnim;
  late final AnimationController _profileAnim;
  late final Listenable _baseShiftListenable;
  late final Listenable _timelineShiftListenable;

  bool _baseTickersEnabled = true;
  bool _qrSheetOpen = false;

  @override
  void initState() {
    super.initState();
    _timelineAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _profileAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _baseShiftListenable = _timelineAnim;
    _timelineShiftListenable = Listenable.merge([_timelineAnim, _profileAnim]);
    _timelineAnim.addStatusListener(_onRouteAnimStatus);
    _lastObservedUserId = widget.controller.session?.userId;
    _lastObservedRoomId = widget.controller.selectedRoomId;
    widget.controller.setTimelineVisible(_showTimeline);
    widget.controller.addListener(_onControllerChanged);
    widget.controller.deviceShakeNotifier.addListener(_onDeviceShake);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.markChatListVisible();
      }
    });
  }

  Future<void> _openQrContactSheet() async {
    if (!mounted || _qrSheetOpen) return;
    _qrSheetOpen = true;
    try {
      await showQrContactDialog(
        context,
        widget.controller,
        onChatOpened: _openRoomById,
      );
    } finally {
      _qrSheetOpen = false;
    }
  }

  void _onDeviceShake() {
    if (!mounted) return;
    final c = widget.controller;
    if (!c.shakeToOpenQrEnabled) return;
    if (_activeTab != MobileTab.chats || _hasPushedRoute) return;
    if (c.appLockService.isLocked) return;
    if (widget.callController?.isCallActive == true) return;
    MobileHaptics.impact();
    unawaited(_openQrContactSheet());
  }

  void _onRouteAnimStatus(AnimationStatus _) {
    final covered = _timelineAnim.isCompleted;
    final nextEnabled = !covered;
    if (nextEnabled != _baseTickersEnabled && mounted) {
      setState(() => _baseTickersEnabled = nextEnabled);
    }
  }

  @override
  void dispose() {
    widget.controller.deviceShakeNotifier.removeListener(_onDeviceShake);
    widget.controller.removeListener(_onControllerChanged);
    _timelineAnim
      ..removeStatusListener(_onRouteAnimStatus)
      ..dispose();
    _profileAnim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final c = widget.controller;
    var routeChanged = false;
    final currentUserId = c.session?.userId;
    final currentRoomId = c.selectedRoomId;

    if (currentUserId != _lastObservedUserId) {
      _lastObservedUserId = currentUserId;
      _lastObservedRoomId = currentRoomId;
      if (_showPeerProfile) {
        _showPeerProfile = false;
        _lastProfileRoomId = null;
        _syncAnim(_profileAnim, false);
        routeChanged = true;
      }
      if (_showTimeline) {
        _showTimeline = false;
        _syncAnim(_timelineAnim, false);
        routeChanged = true;
      }
      c.setTimelineVisible(false);
      if (routeChanged && mounted) {
        setState(() {});
      }
      return;
    }

    if (_showPeerProfile && currentRoomId != _lastProfileRoomId) {
      _showPeerProfile = false;
      _lastProfileRoomId = null;
      _syncAnim(_profileAnim, false);
      routeChanged = true;
    }

    final hasSelectedRoom = c.selectedRoom != null;
    if (_showTimeline && !hasSelectedRoom) {
      _showTimeline = false;
      c.setTimelineVisible(false);
      _syncAnim(_timelineAnim, false);
      routeChanged = true;
    }

    final externalSectionSwitchToChats =
        c.sidebarSection == AppSidebarSection.chats &&
        _activeTab != MobileTab.chats;
    final externalRoomSwitch =
        c.sidebarSection == AppSidebarSection.chats &&
        hasSelectedRoom &&
        !_showTimeline &&
        !c.isSwitchingAccount &&
        _lastObservedRoomId != null &&
        currentRoomId != _lastObservedRoomId &&
        c.allRooms.any((r) => r.id == _lastObservedRoomId);

    if (externalSectionSwitchToChats) {
      _activeTab = MobileTab.chats;
      routeChanged = true;
    }

    if ((externalSectionSwitchToChats || externalRoomSwitch) &&
        c.sidebarSection == AppSidebarSection.chats &&
        hasSelectedRoom &&
        currentRoomId != null) {
      _showPeerProfile = false;
      _lastProfileRoomId = null;
      _showTimeline = true;
      c.setTimelineScrolledUp(currentRoomId, false);
      c.setTimelineVisible(true);
      c.markSelectedRoomReadIfVisible();
      _syncAnim(_profileAnim, false);
      _syncAnim(_timelineAnim, true);
      routeChanged = true;
    }

    _lastObservedRoomId = currentRoomId;

    if (routeChanged && mounted) {
      setState(() {});
    }
  }

  void _syncAnim(AnimationController ctrl, bool open) {
    if (!mounted) return;
    if (!BriskMotion.isEnabled(
      context,
      settingEnabled: widget.controller.animationsEnabled,
    )) {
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
      (_showTimeline && widget.controller.selectedRoom != null) ||
      _showPeerProfile;

  bool get _canPopRoot =>
      !_hasPushedRoute && _activeTab == MobileTab.chats;

  void _handleSystemBack() {
    final c = widget.controller;
    if (_showPeerProfile) {
      _closePeerProfile();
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
    widget.controller.setTimelineVisible(false);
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

  void _openAdminFromSettings() {
    final c = widget.controller;
    RoomSummary? adminRoom;
    for (final r in c.allRooms) {
      if (r.isAdminRoom) {
        adminRoom = r;
        break;
      }
    }
    if (adminRoom == null) return;
    c.setAdminConsoleMode(true);
    _openRoomById(adminRoom.id);
  }

  void _openRoomById(String roomId) {
    final c = widget.controller;
    FocusScope.of(context).unfocus();
    setState(() {
      _activeTab = MobileTab.chats;
      _showPeerProfile = false;
      _showTimeline = true;
      _lastObservedRoomId = roomId;
    });
    c.setSidebarSection(AppSidebarSection.chats);
    c.setTimelineScrolledUp(roomId, false);
    unawaited(c.selectRoom(roomId));
    c.setTimelineVisible(true);
    c.markSelectedRoomReadIfVisible();
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, true);
  }

  void _closeTimeline() {
    FocusScope.of(context).unfocus();
    widget.controller.setTimelineVisible(false);
    setState(() {
      _showPeerProfile = false;
      _showTimeline = false;
    });
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, false);
  }

  Future<void> _openSavedMessages() async {
    final c = widget.controller;
    FocusScope.of(context).unfocus();
    c.setSidebarSection(AppSidebarSection.chats);
    final opened = await c.openSavedMessages();
    if (!opened || !mounted) return;
    final roomId = c.selectedRoomId;
    setState(() {
      _activeTab = MobileTab.chats;
      _showPeerProfile = false;
      _showTimeline = true;
      _lastObservedRoomId = roomId;
    });
    if (roomId != null) {
      c.setTimelineScrolledUp(roomId, false);
    }
    c.setTimelineVisible(true);
    c.markSelectedRoomReadIfVisible();
    _syncAnim(_profileAnim, false);
    _syncAnim(_timelineAnim, true);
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
        widget.controller.setTimelineVisible(_showTimeline);
      case MobileTab.calls:
        widget.controller.setTimelineVisible(false);
        widget.controller.setSidebarSection(AppSidebarSection.calls);
      case MobileTab.settings:
        widget.controller.setTimelineVisible(false);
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
      presenceStore: c.presenceStore,
      lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
      isOwnProfile: isOwn,
      strings: c.strings,
      avatarLoader: c.getAvatarBytes,
      onMessage: isOwn
          ? null
          : () async {
              final dmId = await c.matrixService.createDm(userId);
              if (mounted) {
                setState(() {
                  _activeTab = MobileTab.chats;
                  _showPeerProfile = false;
                  _showTimeline = true;
                  _lastObservedRoomId = dmId;
                });
              }
              c.setSidebarSection(AppSidebarSection.chats);
              c.setTimelineScrolledUp(dmId, false);
              await c.selectRoom(dmId);
              c.setTimelineVisible(true);
              c.markSelectedRoomReadIfVisible();
              if (mounted) {
                _syncAnim(_profileAnim, false);
                _syncAnim(_timelineAnim, true);
              }
            },
      onVoiceCall: (!isOwn && widget.callController != null)
          ? () async {
              final dmId = await c.matrixService.createDm(userId);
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
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: context.briskColors.elevated,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: context.briskColors.borderSubtle,
                  width: 1.0,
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
        );
      },
    );
  }

  String _accountInitials() {
    final c = widget.controller;
    final isRtl = c.strings.isRtl;
    final myName = c.myProfile?.displayName?.trim() ?? '';
    if (myName.isNotEmpty) {
      return BriskAvatarHelper.initialsFor(myName);
    }
    final local = (c.session?.userId ?? (isRtl ? 'من' : 'ME'))
        .replaceFirst('@', '')
        .split(':')
        .first
        .trim();
    if (local.isEmpty) return isRtl ? 'م' : 'ME';
    return BriskAvatarHelper.initialsFor(local);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final animate = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );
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
                final routeShadow =
                    isRtl ? _kRtlRouteShadow : _kLtrRouteShadow;

                // Each tab gets its own TickerMode + RepaintBoundary so inactive
                // or occluded tabs burn 0% CPU on spinners, cursors, and typing dots.
                final baseTabs = RepaintBoundary(
                  child: IndexedStack(
                    index: _activeTab.index,
                    children: [
                      TickerMode(
                        enabled: _baseTickersEnabled &&
                            _activeTab == MobileTab.chats,
                        child: RepaintBoundary(
                          child: MobileChatListView(
                            controller: c,
                            onOpenNewChat: () => showNewChatDialog(context, c),
                            onOpenQr: _openQrContactSheet,
                            onSelectRoom: _openRoomById,
                            onOpenSavedMessages: _openSavedMessages,
                            onOpenAccountSwitcher: _showAccountSwitcherSheet,
                          ),
                        ),
                      ),
                      TickerMode(
                        enabled: _baseTickersEnabled &&
                            _activeTab == MobileTab.calls,
                        child: RepaintBoundary(
                          child: MobileCallsView(
                            controller: c,
                            callController: widget.callController,
                          ),
                        ),
                      ),
                      TickerMode(
                        enabled: _baseTickersEnabled &&
                            _activeTab == MobileTab.settings,
                        child: RepaintBoundary(
                          child: MediaQuery(
                            data: media.copyWith(
                              padding: media.padding.copyWith(
                                bottom: media.padding.bottom + 64,
                              ),
                            ),
                            child: InlineSettingsWorkspace(
                              controller: c,
                              initialCategory: _settingsInitialCategory,
                              onOpenAdmin: _openAdminFromSettings,
                              onRegisterBackHandler: (fn) =>
                                  _settingsBackHandler = fn,
                              onClose: () => _selectTab(MobileTab.chats),
                            ),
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
                    IgnorePointer(
                      ignoring: _hasPushedRoute,
                      child: AnimatedBuilder(
                        animation: _baseShiftListenable,
                        builder: (context, child) {
                          final t = _timelineAnim.value.clamp(0.0, 1.0);
                          if (t <= 0.001) return child!;
                          final curved = BriskCurves.emphasized.transform(t);
                          final shiftFrac = (isRtl ? 1.0 : -1.0) * 0.22 * curved;
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              FractionalTranslation(
                                translation: Offset(shiftFrac, 0),
                                child: child,
                              ),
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
                    ),

                    // Pushed Timeline route (fractional slide; cached shadow only while animating).
                    AnimatedBuilder(
                      animation: _timelineShiftListenable,
                      builder: (context, child) {
                        final t = _timelineAnim.value;
                        if (t <= 0.001 || room == null) {
                          return const SizedBox.shrink();
                        }
                        final curved = BriskCurves.emphasized.transform(t);
                        final pushFrac = (isRtl ? -1.0 : 1.0) * (1.0 - curved);
                        final profileT = _profileAnim.value;
                        final profileCurved =
                            BriskCurves.emphasized.transform(profileT);
                        final profileShiftFrac =
                            (isRtl ? 1.0 : -1.0) * 0.22 * profileCurved;
                        final translated = FractionalTranslation(
                          translation: Offset(pushFrac + profileShiftFrac, 0),
                          child: t < 0.999
                              ? DecoratedBox(
                                  decoration: BoxDecoration(
                                    boxShadow: [routeShadow],
                                  ),
                                  child: child,
                                )
                              : child,
                        );
                        if (profileT <= 0.001) return translated;
                        return TickerMode(
                          enabled: profileT < 0.999,
                          child: translated,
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

                    // Pushed Peer Profile route.
                    if (room != null && (_showPeerProfile || !_profileAnim.isDismissed))
                      AnimatedBuilder(
                        animation: _profileAnim,
                        builder: (context, child) {
                          final t = _profileAnim.value;
                          if (t <= 0.001) return const SizedBox.shrink();
                          final curved = BriskCurves.emphasized.transform(t);
                          final pushFrac = (isRtl ? -1.0 : 1.0) * (1.0 - curved);
                          return FractionalTranslation(
                            translation: Offset(pushFrac, 0),
                            child: t < 0.999
                                ? DecoratedBox(
                                    decoration: BoxDecoration(
                                      boxShadow: [routeShadow],
                                    ),
                                    child: child,
                                  )
                                : child,
                          );
                        },
                        child: RepaintBoundary(
                          child: MobileEdgeSwipeBack(
                            isRtl: isRtl,
                            onBack: _closePeerProfile,
                            child: c.isSavedMessagesRoom(room.id)
                                ? SavedMessagesPanel(
                                    room: room,
                                    messages: c.currentMessages,
                                    tagOverrides: c.savedTagsOverrides,
                                    activeTagFilter: c.activeSavedTagFilter,
                                    strings: s,
                                    onBack: _closePeerProfile,
                                    onSearchTap: () {
                                      _closePeerProfile();
                                      if (!c.showInChatSearch) {
                                        c.toggleInChatSearch();
                                      }
                                    },
                                    onJumpToEvent: (eventId) {
                                      _closePeerProfile();
                                      c.requestJumpToEvent(eventId);
                                    },
                                    onFilterByTag: (tag) {
                                      _closePeerProfile();
                                      c.setSavedTagFilter(tag);
                                    },
                                    onClearTagFilter: c.clearSavedTagFilter,
                                    onUnpinMessage: (msg) =>
                                        c.togglePin(room, msg),
                                    onEditTags: (msg) async {
                                      final updated =
                                          await showSavedTagsEditorDialog(
                                        context,
                                        initialTags:
                                            c.tagsForSavedMessage(msg),
                                        suggestions: c.allSavedTags,
                                        isRtl: s.isRtl,
                                        previewText: msg.body,
                                      );
                                      if (updated != null) {
                                        await c.updateSavedMessageTags(
                                          msg.id,
                                          updated,
                                        );
                                      }
                                    },
                                    mediaLoader: c.getMediaBytes,
                                  )
                                : PeerProfileView(
                                    room: room,
                                    members: c.currentMembers,
                                    messages: c.currentMessages,
                                    isMuted: c.isMuted(room.id),
                                    strings: s,
                                    onBack: _closePeerProfile,
                                    onToggleMute: () => c.toggleMute(room.id),
                                    onSearchTap: () {
                                      _closePeerProfile();
                                      if (!c.showInChatSearch) {
                                        c.toggleInChatSearch();
                                      }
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
                                            final peerId =
                                                c.directPeerUserId(room);
                                            return peerId != null
                                                ? c.presenceStore
                                                    .profileFor(peerId)
                                                : null;
                                          })()
                                        : null,
                                    memberPresences: c.presenceStore.profiles,
                                    lastSeenPrivacy:
                                        c.presenceStore.lastSeenPrivacy,
                                    reserveTrafficLightSpace: false,
                                    onMemberTap: _openUserProfileById,
                                    roomPermissions:
                                        c.roomPermissionsFor(room.id),
                                    onLoadRoomPermissions: () =>
                                        c.loadRoomPermissions(room.id),
                                    currentUserId: c.session?.userId,
                                    serverName: c.session?.serverName,
                                    isSavedMessages:
                                        c.isSavedMessagesRoom(room.id),
                                    onUpdateRoomName: (name) =>
                                        c.updateRoomName(room.id, name),
                                    onUpdateRoomTopic: (topic) =>
                                        c.updateRoomTopic(room.id, topic),
                                    onUpdateRoomAvatar: (bytes, mimeType) =>
                                        c.updateRoomAvatar(
                                      room.id,
                                      bytes,
                                      mimeType,
                                    ),
                                    onGetInviteLink: () =>
                                        c.getRoomInviteLink(room.id),
                                    onInviteUser: (uid) =>
                                        c.inviteUserToRoom(room.id, uid),
                                    onSearchUsers: c.searchUsersForInvite,
                                    onReportUser: c.serverCapabilities
                                            .supportsReportUser
                                        ? (uid, name) async {
                                            final ok =
                                                await showReportUserDialog(
                                              context,
                                              controller: c,
                                              userId: uid,
                                              displayName: name,
                                            );
                                            if (ok && context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  behavior:
                                                      SnackBarBehavior.floating,
                                                  content: Text(
                                                    c.strings.isRtl
                                                        ? 'گزارش کاربر ارسال شد'
                                                        : 'User report sent to server administrators',
                                                  ),
                                                ),
                                              );
                                            }
                                          }
                                        : null,
                                    onKickMember: (uid, {reason}) =>
                                        c.kickUserFromRoom(
                                      room.id,
                                      uid,
                                      reason: reason,
                                    ),
                                    onBanMember: (uid, {reason}) =>
                                        c.banUserFromRoom(
                                      room.id,
                                      uid,
                                      reason: reason,
                                    ),
                                    onSetMemberRole: (uid, powerLevel) =>
                                        c.setMemberRole(
                                      room.id,
                                      uid,
                                      powerLevel,
                                    ),
                                  ),
                          ),
                        ),
                      ),

                    // Floating frosted glass bottom tab bar (slides cleanly without
                    // an Opacity saveLayer over BackdropFilter).
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        ignoring: !showTabBar,
                        child: AnimatedSlide(
                          duration: animate ? MobileDurations.normal : Duration.zero,
                          curve: MobileCurves.springOut,
                          offset: showTabBar ? Offset.zero : const Offset(0, 1.8),
                          child: TickerMode(
                            enabled: showTabBar,
                            child: ListenableBuilder(
                              listenable: c.roomsNotifier,
                              builder: (context, _) {
                                final avatarUrl = c.myProfile?.avatarUrl;
                                return MobileGlassTabBar(
                                  activeTab: _activeTab,
                                  onSelect: _selectTab,
                                  unreadChats: c.totalUnreadCount,
                                  missedCalls: 0,
                                  accountInitials: _accountInitials(),
                                  accountAvatarBytes: c.cachedAvatarBytes(avatarUrl),
                                  onAccountLongPress: _showAccountSwitcherSheet,
                                  isRtl: isRtl,
                                  animationsEnabled: animate,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Floating auto-update banner (zero blur, clears status bar).
                    if (!_hasPushedRoute && showTabBar)
                      Positioned(
                        top: media.padding.top + 8,
                        left: 10,
                        right: 10,
                        child: BriskUpdateBanner(
                          service: c.updateService,
                          isPersian: isRtl,
                        ),
                      ),

                    // Global incoming / active call overlay.
                    if (widget.callController != null)
                      CallOverlayLayer(
                        callController: widget.callController!,
                        appController: c,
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
    final c = context.briskColors;
    final cleanLocal = userId.replaceFirst('@', '').split(':').first;
    final title = (displayName != null && displayName!.trim().isNotEmpty)
        ? displayName!.trim()
        : cleanLocal;
    final initials = BriskAvatarHelper.initialsFor(title);
    final tone = BriskAvatarHelper.toneFor(userId, c);

    return MobileScaleTap(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: active ? c.surfaceSelected : Colors.transparent,
          borderRadius: BriskRadius.md,
          border: active ? Border.all(color: c.borderSelected) : null,
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                BriskAvatar(
                  initials: initials,
                  color: tone,
                  size: 40,
                  fontSize: 13.5,
                  imageBytes: controller.cachedAvatarBytes(avatarUrl),
                  imageKey: avatarUrl,
                  imageLoader: (avatarUrl != null && avatarUrl!.isNotEmpty)
                      ? () => controller.getAvatarBytes(avatarUrl!)
                      : null,
                ),
                if (active)
                  PositionedDirectional(
                    end: -1,
                    bottom: -1,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        color: c.statusOnline,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.elevated, width: 2),
                      ),
                      child: const Icon(
                        LucideIcons.check,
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
                    style: BriskType.body(
                      isPersian: controller.strings.isRtl,
                      color: c.textPrimary,
                      weight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      userId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(color: c.textMuted),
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
