import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/call_controller.dart';
import '../services/call_history_store.dart';
import '../services/call_models.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'call_overlay.dart';
import 'chat_list_pane.dart';
import 'design/design_system.dart';
import 'mobile/mobile_bottom_tab_bar.dart';
import 'mobile/mobile_shell.dart';
import 'new_chat_dialog.dart';
import 'settings_view.dart';
import 'timeline_pane.dart';
import 'widgets/account_switcher_popover.dart';
import 'widgets/empty_chat_tips_panel.dart';
import 'widgets/expression_panel.dart';
import 'widgets/folder_rail.dart';
import 'widgets/media_send_dialog.dart';
import 'widgets/motion.dart';
import 'widgets/moderation_and_account_dialogs.dart';
import 'widgets/peer_profile_view.dart';
import 'widgets/saved_messages_panel.dart';
import 'widgets/update_banner.dart';
import 'widgets/user_not_found_dialog.dart';
import 'widgets/user_profile_modal.dart';

enum _LayoutTier { compact, medium, wide }

class ShellScreen extends StatefulWidget {
  const ShellScreen({
    super.key,
    required this.controller,
    this.callController,
    this.forceMacTitlebarForTest = false,
  });

  final AppController controller;
  final CallController? callController;
  final bool forceMacTitlebarForTest;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  bool _compactShowTimeline = false;
  bool _showPeerProfile = false;
  bool _showExpressionPanel = false;
  bool _drawerExprOpen = false;
  SettingsCategory _settingsCategory = SettingsCategory.appearance;
  String? _lastProfileRoomId;
  ValueChanged<String>? _emojiInserter;
  bool _desiredTimelineVisible = false;
  bool _timelineVisibilitySyncScheduled = false;
  bool _callStageCovering = false;

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool _isFullCallStageCovering(CallController? call) {
    if (call == null) return false;
    return call.phase != CallPhase.idle &&
        call.phase != CallPhase.incomingRinging &&
        call.phase != CallPhase.error &&
        call.stageExpanded;
  }

  void _onCallControllerChanged() {
    final nextCovering = _isFullCallStageCovering(widget.callController);
    if (nextCovering == _callStageCovering) return;
    _callStageCovering = nextCovering;
    if (mounted) {
      setState(() {});
    }
  }

  void _scheduleTimelineVisibilitySync(bool visible) {
    _desiredTimelineVisible = visible;
    if (widget.controller.isTimelineVisible == visible &&
        !_timelineVisibilitySyncScheduled) {
      return;
    }
    if (_timelineVisibilitySyncScheduled) return;
    _timelineVisibilitySyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _timelineVisibilitySyncScheduled = false;
      if (!mounted || _isMobilePlatform) return;
      widget.controller.setTimelineVisible(_desiredTimelineVisible);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.controller.onNativeFilesDropped = _handleFilesDropped;
    _callStageCovering = _isFullCallStageCovering(widget.callController);
    widget.callController?.addListener(_onCallControllerChanged);
    if (!_isMobilePlatform) {
      widget.controller.setTimelineVisible(false);
    }
  }

  @override
  void didUpdateWidget(covariant ShellScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller.onNativeFilesDropped == _handleFilesDropped) {
        oldWidget.controller.onNativeFilesDropped = null;
      }
      if (!_isMobilePlatform) {
        oldWidget.controller.setTimelineVisible(false);
        widget.controller.setTimelineVisible(false);
      }
      widget.controller.onNativeFilesDropped = _handleFilesDropped;
    }
    if (oldWidget.callController != widget.callController) {
      oldWidget.callController?.removeListener(_onCallControllerChanged);
      _callStageCovering = _isFullCallStageCovering(widget.callController);
      widget.callController?.addListener(_onCallControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.callController?.removeListener(_onCallControllerChanged);
    if (widget.controller.onNativeFilesDropped == _handleFilesDropped) {
      widget.controller.onNativeFilesDropped = null;
    }
    if (!_isMobilePlatform) {
      widget.controller.setTimelineVisible(false);
    }
    super.dispose();
  }

  Future<void> _handleFilesDropped(
    List<String> paths,
    double? dropYFraction,
  ) async {
    final c = widget.controller;
    if (paths.isEmpty) return;
    final room = c.selectedRoom;
    if (room == null || room.isInvite) return;

    final items = paths.map(MediaDraftItem.fromPath).toList();
    final hasMedia = items.any((it) => it.isImage || it.isVideo);
    // TOP (< 0.5) = original file without compression; BOTTOM (>= 0.5) = quick compressed media.
    final result = await showMediaSendDialog(
      context,
      items: items,
      initialCompress: (dropYFraction ?? 1.0) >= 0.5 && hasMedia,
      isRtl: c.strings.isRtl,
      animationsEnabled: c.animationsEnabled,
    );
    if (result == null || result.items.isEmpty) return;

    final caption = result.caption.trim();
    try {
      if (result.items.length > 1) {
        await c.sendMediaBatch(
          items: [
            for (final it in result.items)
              (
                filePath: it.path,
                filename: it.filename,
                mimeType:
                    result.compress ? it.mimeType : 'application/octet-stream',
              ),
          ],
          caption: caption,
        );
      } else {
        final it = result.items.first;
        await c.sendFile(
          filePath: it.path,
          filename: it.filename,
          mimeType: result.compress ? it.mimeType : 'application/octet-stream',
          caption: caption,
        );
      }
    } finally {
      await cleanupBriskEditedTempFiles(result.tempFilesToCleanup);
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
              c.setSidebarSection(AppSidebarSection.chats);
              await c.selectRoom(dmId);
              if (mounted) {
                setState(() {
                  _showPeerProfile = false;
                  _compactShowTimeline = true;
                });
              }
            },
      onVoiceCall: (!isOwn && widget.callController != null)
          ? () async {
              final dmId = await c.matrixService.createDm(userId);
              await c.selectRoom(dmId);
              await widget.callController!.startCall(
                targetRoomId: dmId,
                targetPeerName: displayName,
                targetPeerUserId: userId,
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
                targetPeerUserId: userId,
                video: true,
              );
            }
          : null,
      onBioSaved: isOwn ? c.updateMyBio : null,
      onStatusSaved: isOwn ? c.updateMyStatus : null,
      onActivitySaved: isOwn ? c.updateMyActivity : null,
    );
  }

  void _openProfile() {
    if (widget.controller.selectedRoom == null) return;
    widget.controller.setTimelineVisible(false);
    setState(() {
      _showPeerProfile = true;
      _lastProfileRoomId = widget.controller.selectedRoomId;
      _compactShowTimeline = true;
    });
  }

  void _closeProfile() {
    if (!_showPeerProfile) return;
    setState(() => _showPeerProfile = false);
  }

  void _toggleExpressionsForWidth(bool inlineExpressionAllowed) {
    if (inlineExpressionAllowed) {
      setState(() => _showExpressionPanel = !_showExpressionPanel);
    } else {
      setState(() => _drawerExprOpen = !_drawerExprOpen);
    }
  }

  void _openSettings({
    SettingsCategory category = SettingsCategory.appearance,
  }) {
    widget.controller.setTimelineVisible(false);
    setState(() {
      _settingsCategory = category;
      _drawerExprOpen = false;
      _showPeerProfile = false;
    });
    widget.controller.setSidebarSection(AppSidebarSection.settings);
  }

  Future<void> _openSavedMessages() async {
    setState(() {
      _showPeerProfile = false;
      _drawerExprOpen = false;
      _compactShowTimeline = true;
    });
    widget.controller.setSidebarSection(AppSidebarSection.chats);
    await widget.controller.openSavedMessages();
    final roomId = widget.controller.selectedRoomId;
    if (roomId != null) {
      widget.controller.setTimelineScrolledUp(roomId, false);
    }
  }

  void _selectFolder(ChatFolder folder) {
    widget.controller.setFolder(folder);
    widget.controller.setSidebarSection(AppSidebarSection.chats);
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
    c.setAdminConsoleMode(true);
    c.setFolder(ChatFolder.admin);
    c.setSidebarSection(AppSidebarSection.chats);
    if (adminRoom != null) {
      unawaited(c.selectRoom(adminRoom.id));
      setState(() => _compactShowTimeline = true);
    }
  }

  Widget _sectionTransition(Widget child, Animation<double> anim, bool animate) {
    if (!animate) return child;
    return FadeTransition(
      opacity: anim.drive(CurveTween(curve: BriskCurves.easeOut)),
      child: SlideTransition(
        position: anim.drive(
          Tween<Offset>(
            begin: const Offset(0.03, 0),
            end: Offset.zero,
          ).chain(CurveTween(curve: BriskCurves.snappy)),
        ),
        child: child,
      ),
    );
  }

  MobileTab _mobileTabForSection(AppSidebarSection section) => switch (section) {
        AppSidebarSection.chats => MobileTab.chats,
        AppSidebarSection.calls => MobileTab.calls,
        AppSidebarSection.settings => MobileTab.settings,
      };

  @override
  Widget build(BuildContext context) {
    if (_isMobilePlatform) {
      return MobileShell(
        controller: widget.controller,
        callController: widget.callController,
      );
    }

    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isMacOS = !kIsWeb && Platform.isMacOS;
        final showMacTitlebar = isMacOS || widget.forceMacTitlebarForTest;
        final c = widget.controller;
        final room = c.selectedRoom;
        final s = c.strings;
        final isRtl = s.isRtl;
        final animate = BriskMotion.isEnabled(
          context,
          settingEnabled: c.animationsEnabled,
        );

        if (_showPeerProfile && room?.id != _lastProfileRoomId) {
          _showPeerProfile = false;
          _lastProfileRoomId = null;
        }

        return Directionality(
          textDirection: s.direction,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final tier = BriskBreakpoints.isExpanded(width)
                  ? _LayoutTier.wide
                  : (BriskBreakpoints.isMedium(width)
                      ? _LayoutTier.medium
                      : _LayoutTier.compact);
              final inlineExpressionAllowed = width >= 1220;

              return CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
                      () {
                    c.setSidebarSection(AppSidebarSection.chats);
                    c.focusChatSearch();
                  },
                  const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      () {
                    c.setSidebarSection(AppSidebarSection.chats);
                    c.focusChatSearch();
                  },
                  const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
                      () {
                    _closeProfile();
                    c.toggleInChatSearch();
                  },
                  const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                      () {
                    _closeProfile();
                    c.toggleInChatSearch();
                  },
                  const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
                      () => showNewChatDialog(context, c),
                  const SingleActivator(LogicalKeyboardKey.keyN, control: true):
                      () => showNewChatDialog(context, c),
                  const SingleActivator(LogicalKeyboardKey.keyI, meta: true):
                      () {
                    if (_showPeerProfile) {
                      _closeProfile();
                    } else {
                      _openProfile();
                    }
                  },
                  const SingleActivator(LogicalKeyboardKey.keyI, control: true):
                      () {
                    if (_showPeerProfile) {
                      _closeProfile();
                    } else {
                      _openProfile();
                    }
                  },
                  const SingleActivator(LogicalKeyboardKey.comma, meta: true):
                      () => _openSettings(category: SettingsCategory.appearance),
                  const SingleActivator(
                    LogicalKeyboardKey.comma,
                    control: true,
                  ): () => _openSettings(category: SettingsCategory.appearance),
                  const SingleActivator(LogicalKeyboardKey.escape): () {
                    if (_showPeerProfile) {
                      _closeProfile();
                    } else if (c.showInChatSearch) {
                      c.toggleInChatSearch();
                    } else if (c.replyingTo != null ||
                        c.editingMessage != null) {
                      c.clearReplyOrEdit();
                    } else if (c.sidebarSection != AppSidebarSection.chats) {
                      c.setSidebarSection(AppSidebarSection.chats);
                    } else if (!inlineExpressionAllowed && _drawerExprOpen) {
                      setState(() => _drawerExprOpen = false);
                    } else {
                      FocusScope.of(context).unfocus();
                    }
                  },
                },
                child: Focus(
                  autofocus: true,
                  child: Scaffold(
                    backgroundColor: context.briskColors.canvas,
                    body: Builder(
                      builder: (context) {
                        final colors = context.briskColors;
                        final myAvatarUrl = c.myProfile?.avatarUrl;
                        final myDisplayName = c.myProfile?.displayName;
                        final rawIdentity = (myDisplayName != null &&
                                myDisplayName.trim().isNotEmpty)
                            ? myDisplayName.trim()
                            : (c.session?.userId ?? (isRtl ? 'من' : 'ME'))
                                .replaceFirst('@', '')
                                .split(':')
                                .first
                                .trim();
                        final resolvedInitials =
                            BriskAvatarHelper.initialsFor(rawIdentity);
                        final accountTooltip = c.session != null
                            ? (isRtl
                                ? '${c.session!.userId} · کلیک: تنظیمات · راست‌کلیک: تغییر حساب'
                                : '${c.session!.userId} · Click: Settings · Right-click: Switch account')
                            : (isRtl ? 'حساب و تنظیمات' : 'Account & Settings');

                        final showRail = tier != _LayoutTier.compact;
                        final availableAfterRail =
                            showRail ? (width - BriskSpacing.navRailWidth) : width;
                        final preferredMaxForTier = width >= BriskBreakpoints.wideMin
                            ? AppController.maxSidebarWidth
                            : (tier == _LayoutTier.wide ? 328.0 : 296.0);
                        final maxSidebarForTier = math.max(
                          AppController.minSidebarWidth,
                          math.min(
                            preferredMaxForTier,
                            availableAfterRail * 0.42,
                          ),
                        );
                        final effectiveSidebarWidth = c.sidebarWidth.clamp(
                          AppController.minSidebarWidth,
                          maxSidebarForTier,
                        );

                        final compactBottomBar = Builder(
                          builder: (barCtx) => MobileGlassTabBar(
                            activeTab: _mobileTabForSection(c.sidebarSection),
                            unreadChats: c.totalUnreadCount,
                            accountInitials: resolvedInitials,
                            accountAvatarBytes:
                                c.cachedAvatarBytes(myAvatarUrl),
                            settingsTooltip: accountTooltip,
                            isRtl: isRtl,
                            animationsEnabled: animate,
                            onSelect: (tab) {
                              switch (tab) {
                                case MobileTab.chats:
                                  c.setSidebarSection(AppSidebarSection.chats);
                                case MobileTab.calls:
                                  c.setSidebarSection(AppSidebarSection.calls);
                                case MobileTab.settings:
                                  _openSettings(
                                    category: SettingsCategory.account,
                                  );
                              }
                            },
                            onAccountSecondaryTap: (pos) =>
                                showAccountSwitcherPopover(
                              context: barCtx,
                              anchor: pos,
                              controller: c,
                            ),
                          ),
                        );

                        final isAdminConsoleVisible = room != null &&
                            room.isAdminRoom &&
                            !room.isInvite &&
                            c.adminConsoleMode &&
                            !_showPeerProfile;
                        final isTimelineDisplayed = isCurrentRoute &&
                            !_callStageCovering &&
                            room != null &&
                            c.sidebarSection == AppSidebarSection.chats &&
                            !_showPeerProfile &&
                            !isAdminConsoleVisible &&
                            (tier != _LayoutTier.compact ||
                                _compactShowTimeline);
                        _scheduleTimelineVisibilitySync(isTimelineDisplayed);
                        final expressionWidget = ExpressionPanel(
                          animationsEnabled: animate,
                          reserveTrafficLightSpace: false,
                          panelWidth: 348,
                          onSelectEmoji: (emoji) {
                            _closeProfile();
                            _emojiInserter?.call(emoji);
                          },
                          onStickerSelected: (sticker) {
                            _closeProfile();
                            unawaited(
                              c.sendFile(
                                filePath: sticker.filePath,
                                filename: sticker.name,
                                mimeType: sticker.mimeType,
                              ),
                            );
                          },
                          onClose: inlineExpressionAllowed
                              ? () =>
                                  setState(() => _showExpressionPanel = false)
                              : () => setState(() => _drawerExprOpen = false),
                        );

                        void startVoiceCall(RoomSummary r) {
                          widget.callController?.startCall(
                            targetRoomId: r.id,
                            targetPeerName: r.displayName,
                            targetPeerUserId:
                                r.isDirect ? c.directPeerUserId(r) : null,
                            video: false,
                            isGroupCall: !r.isDirect,
                          );
                        }

                        void startVideoCall(RoomSummary r) {
                          widget.callController?.startCall(
                            targetRoomId: r.id,
                            targetPeerName: r.displayName,
                            targetPeerUserId:
                                r.isDirect ? c.directPeerUserId(r) : null,
                            video: true,
                            isGroupCall: !r.isDirect,
                          );
                        }

                        final centerChatOrProfile = room == null
                                ? RepaintBoundary(
                                    child: EmptyChatTipsPanel(
                                      controller: c,
                                      onOpenAppearanceSettings: () =>
                                          _openSettings(
                                        category: SettingsCategory.appearance,
                                      ),
                                    ),
                                  )
                                : AnimatedSwitcher(
                                    duration: animate
                                        ? BriskDurations.normal
                                        : Duration.zero,
                                    switchInCurve: BriskCurves.snappy,
                                    switchOutCurve: BriskCurves.easeOut,
                                    transitionBuilder: (child, anim) =>
                                        _sectionTransition(
                                      child,
                                      anim,
                                      animate,
                                    ),
                                    child: _showPeerProfile
                                        ? (c.isSavedMessagesRoom(room.id)
                                            ? KeyedSubtree(
                                                key: ValueKey('saved-panel-${room.id}'),
                                                child: RepaintBoundary(
                                                  child: SavedMessagesPanel(
                                                    room: room,
                                                    messages: c.currentMessages,
                                                    tagOverrides: c.savedTagsOverrides,
                                                    activeTagFilter: c.activeSavedTagFilter,
                                                    strings: s,
                                                    onBack: _closeProfile,
                                                    onSearchTap: () {
                                                      _closeProfile();
                                                      if (!c.showInChatSearch) {
                                                        c.toggleInChatSearch();
                                                      }
                                                    },
                                                    onJumpToEvent: (eventId) {
                                                      _closeProfile();
                                                      c.requestJumpToEvent(eventId);
                                                    },
                                                    onFilterByTag: (tag) {
                                                      _closeProfile();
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
                                                  ),
                                                ),
                                              )
                                            : KeyedSubtree(
                                                key: ValueKey('profile-${room.id}'),
                                                child: RepaintBoundary(
                                                  child: PeerProfileView(
                                                    room: room,
                                                    members: c.currentMembers,
                                                    messages: c.currentMessages,
                                                    isMuted: c.isMuted(room.id),
                                                    strings: s,
                                                    onBack: _closeProfile,
                                                    onToggleMute: () =>
                                                        c.toggleMute(room.id),
                                                    onSearchTap: () {
                                                      _closeProfile();
                                                      if (!c.showInChatSearch) {
                                                        c.toggleInChatSearch();
                                                      }
                                                    },
                                                    onVoiceCall:
                                                        widget.callController !=
                                                                    null &&
                                                                !room.isAdminRoom &&
                                                                !room.isInvite
                                                            ? () => widget
                                                                .callController!
                                                                .startCall(
                                                                  targetRoomId:
                                                                      room.id,
                                                                  targetPeerName:
                                                                      room
                                                                          .displayName,
                                                                  targetPeerUserId: room
                                                                          .isDirect
                                                                      ? c.directPeerUserId(
                                                                          room,
                                                                        )
                                                                      : null,
                                                                  video: false,
                                                                )
                                                            : null,
                                                    onVideoCall:
                                                        widget.callController !=
                                                                    null &&
                                                                !room.isAdminRoom &&
                                                                !room.isInvite
                                                            ? () => widget
                                                                .callController!
                                                                .startCall(
                                                                  targetRoomId:
                                                                      room.id,
                                                                  targetPeerName:
                                                                      room
                                                                          .displayName,
                                                                  targetPeerUserId: room
                                                                          .isDirect
                                                                      ? c.directPeerUserId(
                                                                          room,
                                                                        )
                                                                      : null,
                                                                  video: true,
                                                                )
                                                            : null,
                                                    mediaLoader: c.getMediaBytes,
                                                    avatarLoader: c.getAvatarBytes,
                                                    encryptionStatus:
                                                        c.encryptionStatus,
                                                    peerPresence: room.isDirect
                                                        ? (() {
                                                            final peerId =
                                                                c.directPeerUserId(
                                                              room,
                                                            );
                                                            return peerId != null
                                                                ? c.presenceStore
                                                                    .profileFor(
                                                                    peerId,
                                                                  )
                                                                : null;
                                                          })()
                                                        : null,
                                                    memberPresences:
                                                        c.presenceStore.profiles,
                                                    lastSeenPrivacy: c.presenceStore
                                                        .lastSeenPrivacy,
                                                    reserveTrafficLightSpace: false,
                                                    onMemberTap:
                                                        _openUserProfileById,
                                                    roomPermissions:
                                                        c.roomPermissionsFor(
                                                      room.id,
                                                    ),
                                                    onLoadRoomPermissions: () =>
                                                        c.loadRoomPermissions(
                                                      room.id,
                                                    ),
                                                    currentUserId:
                                                        c.session?.userId,
                                                    serverName:
                                                        c.session?.serverName,
                                                    isSavedMessages:
                                                        c.isSavedMessagesRoom(
                                                      room.id,
                                                    ),
                                                    onUpdateRoomName: (name) =>
                                                        c.updateRoomName(
                                                      room.id,
                                                      name,
                                                    ),
                                                    onUpdateRoomTopic:
                                                        (topic) =>
                                                            c.updateRoomTopic(
                                                      room.id,
                                                      topic,
                                                    ),
                                                    onUpdateRoomAvatar: (
                                                      bytes,
                                                      mimeType,
                                                    ) =>
                                                        c.updateRoomAvatar(
                                                      room.id,
                                                      bytes,
                                                      mimeType,
                                                    ),
                                                    onGetInviteLink: () =>
                                                        c.getRoomInviteLink(
                                                      room.id,
                                                    ),
                                                    onInviteUser: (uid) =>
                                                        c.inviteUserToRoom(
                                                      room.id,
                                                      uid,
                                                    ),
                                                    onSearchUsers:
                                                        c.searchUsersForInvite,
                                                    onReportUser: c
                                                            .serverCapabilities
                                                            .supportsReportUser
                                                        ? (uid, name) async {
                                                            final ok =
                                                                await showReportUserDialog(
                                                              context,
                                                              controller: c,
                                                              userId: uid,
                                                              displayName: name,
                                                            );
                                                            if (ok &&
                                                                context
                                                                    .mounted) {
                                                              ScaffoldMessenger.of(
                                                                context,
                                                              ).showSnackBar(
                                                                SnackBar(
                                                                  behavior:
                                                                      SnackBarBehavior
                                                                          .floating,
                                                                  content: Text(
                                                                    c.strings
                                                                            .isRtl
                                                                        ? 'گزارش کاربر ارسال شد'
                                                                        : 'User report sent to server administrators',
                                                                  ),
                                                                ),
                                                              );
                                                            }
                                                          }
                                                        : null,
                                                    onKickMember: (
                                                      uid, {
                                                      reason,
                                                    }) =>
                                                        c.kickUserFromRoom(
                                                      room.id,
                                                      uid,
                                                      reason: reason,
                                                    ),
                                                    onBanMember: (
                                                      uid, {
                                                      reason,
                                                    }) =>
                                                        c.banUserFromRoom(
                                                      room.id,
                                                      uid,
                                                      reason: reason,
                                                    ),
                                                    onSetMemberRole: (
                                                      uid,
                                                      powerLevel,
                                                    ) =>
                                                        c.setMemberRole(
                                                      room.id,
                                                      uid,
                                                      powerLevel,
                                                    ),
                                                  ),
                                                ),
                                              ))
                                        : KeyedSubtree(
                                            key: const ValueKey(
                                              'timeline-active',
                                            ),
                                            child: RepaintBoundary(
                                              child: TimelinePane(
                                                controller: c,
                                                callController:
                                                    widget.callController,
                                                showBackButton:
                                                    tier == _LayoutTier.compact,
                                                reserveTrafficLightSpace: false,
                                                onBack: () {
                                                  c.setTimelineVisible(false);
                                                  setState(
                                                    () => _compactShowTimeline =
                                                        false,
                                                  );
                                                },
                                                onToggleInfo: _openProfile,
                                                onOpenUserProfile:
                                                    _openUserProfileById,
                                                onToggleExpressions: () =>
                                                    _toggleExpressionsForWidth(
                                                  inlineExpressionAllowed,
                                                ),
                                                onRegisterEmojiInserter: (fn) =>
                                                    _emojiInserter = fn,
                                                onOpenPrivacySettings: () =>
                                                    _openSettings(
                                                  category:
                                                      SettingsCategory.privacy,
                                                ),
                                                onStartVoiceCall:
                                                    widget.callController !=
                                                            null
                                                        ? startVoiceCall
                                                        : null,
                                                onStartVideoCall:
                                                    widget.callController !=
                                                            null
                                                        ? startVideoCall
                                                        : null,
                                              ),
                                            ),
                                          ),
                                  );

                        final dropOverlay = RepaintBoundary(
                          child: ValueListenableBuilder<
                              ({
                                bool visible,
                                int count,
                                bool hasMedia,
                                double? dropYFraction,
                              })>(
                            valueListenable: c.dragOverlayState,
                            builder: (_, drag, _) => MediaDropOverlay(
                              visible: drag.visible,
                              fileCount: drag.count,
                              hasMedia: drag.hasMedia,
                              dropYFraction: drag.dropYFraction,
                              isRtl: isRtl,
                              animationsEnabled: animate,
                            ),
                          ),
                        );

                        final centerChatWithDropOverlay = Stack(
                          children: [
                            centerChatOrProfile,
                            Positioned.fill(child: dropOverlay),
                          ],
                        );

                        return Column(
                          children: [
                            if (showMacTitlebar)
                              _MacTitlebarStrip(
                                title: s.appName,
                                isPersian: s.isRtl,
                              ),
                            BriskUpdateBanner(
                              service: c.updateService,
                              isPersian: isRtl,
                              margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                            ),
                            Expanded(
                              child: Stack(
                          children: [
                            if (tier == _LayoutTier.compact)
                              AnimatedSwitcher(
                                duration: animate
                                    ? BriskDurations.panel
                                    : Duration.zero,
                                transitionBuilder: (child, anim) =>
                                    _sectionTransition(child, anim, animate),
                                child: c.sidebarSection ==
                                        AppSidebarSection.settings
                                    ? KeyedSubtree(
                                        key: const ValueKey('sec-settings-c'),
                                        child: Column(
                                          children: [
                                            Expanded(
                                              child: RepaintBoundary(
                                                child: InlineSettingsWorkspace(
                                                  controller: c,
                                                  initialCategory:
                                                      _settingsCategory,
                                                  onOpenAdmin:
                                                      _openAdminFromSettings,
                                                  onClose: () =>
                                                      c.setSidebarSection(
                                                    AppSidebarSection.chats,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            compactBottomBar,
                                          ],
                                        ),
                                      )
                                    : KeyedSubtree(
                                        key: ValueKey(
                                          'sec-${c.sidebarSection.name}-c',
                                        ),
                                        child: _CompactShellStack(
                                          showTimeline: _compactShowTimeline &&
                                              room != null,
                                          animate: animate,
                                          chatList: Column(
                                            children: [
                                              Expanded(
                                                child: c.sidebarSection ==
                                                        AppSidebarSection.calls
                                                    ? RepaintBoundary(
                                                        child: _CallsListPane(
                                                          controller: c,
                                                          callController: widget
                                                              .callController,
                                                          width: width,
                                                        ),
                                                      )
                                                    : RepaintBoundary(
                                                        child: ChatListPane(
                                                          controller: c,
                                                          widthOverride: width,
                                                          showTopSafeArea: false,
                                                          onOpenSecuritySettings:
                                                              () =>
                                                                  _openSettings(
                                                            category:
                                                                SettingsCategory
                                                                    .privacy,
                                                          ),
                                                          onStartVoiceCall: widget
                                                                      .callController !=
                                                                  null
                                                              ? startVoiceCall
                                                              : null,
                                                          onStartVideoCall: widget
                                                                      .callController !=
                                                                  null
                                                              ? startVideoCall
                                                              : null,
                                                          onRoomTapped: () {
                                                            final roomId =
                                                                c.selectedRoomId;
                                                            if (roomId != null) {
                                                              c.setTimelineScrolledUp(
                                                                roomId,
                                                                false,
                                                              );
                                                            }
                                                            setState(() {
                                                              _showPeerProfile =
                                                                  false;
                                                              _compactShowTimeline =
                                                                  true;
                                                            });
                                                          },
                                                          onOpenSavedMessages:
                                                              _openSavedMessages,
                                                          savedMessagesSelected:
                                                              c.showingSavedMessages,
                                                        ),
                                                      ),
                                              ),
                                              compactBottomBar,
                                            ],
                                          ),
                                          timeline: centerChatWithDropOverlay,
                                        ),
                                      ),
                              )
                            else
                              Row(
                                children: [
                                  RepaintBoundary(
                                    child: Builder(
                                      builder: (railCtx) => FolderRail(
                                        controller: c,
                                        hasAdminRoom: c.hasAdminRoom,
                                        showTopSafeArea: false,
                                        accountInitials: resolvedInitials,
                                        accountAvatarBytes:
                                            c.cachedAvatarBytes(myAvatarUrl),
                                        accountAvatarKey: myAvatarUrl,
                                        accountAvatarLoader: myAvatarUrl != null
                                            ? () =>
                                                c.getAvatarBytes(myAvatarUrl)
                                            : null,
                                        accountTooltip: accountTooltip,
                                        onSelectFolder: _selectFolder,
                                        onSelectCalls: () =>
                                            c.setSidebarSection(
                                          AppSidebarSection.calls,
                                        ),
                                        onOpenSettings: () => _openSettings(
                                          category: SettingsCategory.account,
                                        ),
                                        onAccountSecondaryTap: (pos) =>
                                            showAccountSwitcherPopover(
                                          context: railCtx,
                                          anchor: pos,
                                          controller: c,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: AnimatedSwitcher(
                                      duration: animate
                                          ? BriskDurations.panel
                                          : Duration.zero,
                                      switchInCurve: BriskCurves.snappy,
                                      switchOutCurve: BriskCurves.easeOut,
                                      transitionBuilder: (child, anim) =>
                                          _sectionTransition(
                                        child,
                                        anim,
                                        animate,
                                      ),
                                      child: c.sidebarSection ==
                                              AppSidebarSection.settings
                                          ? KeyedSubtree(
                                              key: const ValueKey(
                                                'ws-settings',
                                              ),
                                              child: RepaintBoundary(
                                                child: InlineSettingsWorkspace(
                                                  controller: c,
                                                  initialCategory:
                                                      _settingsCategory,
                                                  sidebarWidth:
                                                      effectiveSidebarWidth,
                                                  onOpenAdmin:
                                                      _openAdminFromSettings,
                                                  onClose: () =>
                                                      c.setSidebarSection(
                                                    AppSidebarSection.chats,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : KeyedSubtree(
                                              key: ValueKey(
                                                'ws-${c.sidebarSection.name}',
                                              ),
                                              child: Stack(
                                                children: [
                                                  Row(
                                                    children: [
                                                      c.sidebarSection ==
                                                              AppSidebarSection
                                                                  .calls
                                                          ? RepaintBoundary(
                                                              child:
                                                                  _CallsListPane(
                                                                controller: c,
                                                                callController:
                                                                    widget
                                                                        .callController,
                                                                width:
                                                                    effectiveSidebarWidth,
                                                              ),
                                                            )
                                                          : RepaintBoundary(
                                                              child:
                                                                  ChatListPane(
                                                                controller: c,
                                                                widthOverride:
                                                                    effectiveSidebarWidth,
                                                                onOpenSecuritySettings:
                                                                    () =>
                                                                        _openSettings(
                                                                  category:
                                                                      SettingsCategory
                                                                          .privacy,
                                                                ),
                                                                onStartVoiceCall: widget
                                                                            .callController !=
                                                                        null
                                                                    ? startVoiceCall
                                                                    : null,
                                                                onStartVideoCall: widget
                                                                            .callController !=
                                                                        null
                                                                    ? startVideoCall
                                                                    : null,
                                                                onRoomTapped:
                                                                    () {
                                                                  final roomId =
                                                                      c.selectedRoomId;
                                                                  if (roomId !=
                                                                      null) {
                                                                    c.setTimelineScrolledUp(
                                                                      roomId,
                                                                      false,
                                                                    );
                                                                  }
                                                                  setState(() {
                                                                    _showPeerProfile =
                                                                        false;
                                                                    _compactShowTimeline =
                                                                        true;
                                                                  });
                                                                },
                                                                onOpenSavedMessages:
                                                                    _openSavedMessages,
                                                                savedMessagesSelected:
                                                                    c.showingSavedMessages,
                                                              ),
                                                            ),
                                                      Container(
                                                        width: 1,
                                                        color:
                                                            colors.borderSubtle,
                                                      ),
                                                      Expanded(
                                                        child: c.sidebarSection ==
                                                                AppSidebarSection
                                                                    .calls
                                                            ? RepaintBoundary(
                                                                child:
                                                                    EmptyChatTipsPanel(
                                                                  controller: c,
                                                                  onOpenAppearanceSettings:
                                                                      () =>
                                                                          _openSettings(
                                                                    category:
                                                                        SettingsCategory
                                                                            .calls,
                                                                  ),
                                                                  onClose: () =>
                                                                      c.setSidebarSection(
                                                                    AppSidebarSection
                                                                        .chats,
                                                                  ),
                                                                ),
                                                              )
                                                            : centerChatWithDropOverlay,
                                                      ),
                                                      if (inlineExpressionAllowed &&
                                                          c.sidebarSection ==
                                                              AppSidebarSection
                                                                  .chats &&
                                                          room != null &&
                                                          !room.isInvite &&
                                                          !isAdminConsoleVisible)
                                                        SmoothWidthPanel(
                                                          isOpen:
                                                              _showExpressionPanel,
                                                          targetWidth: 348,
                                                          enabled: animate,
                                                          child:
                                                              RepaintBoundary(
                                                            child: TickerMode(
                                                              enabled:
                                                                  _showExpressionPanel,
                                                              child:
                                                                  expressionWidget,
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                  PositionedDirectional(
                                                    top: 0,
                                                    bottom: 0,
                                                    start:
                                                        effectiveSidebarWidth -
                                                            3,
                                                    child:
                                                        _SidebarResizeHandle(
                                                      onDragDelta: (dx) {
                                                        final delta =
                                                            isRtl ? -dx : dx;
                                                        c.setSidebarWidth(
                                                          (effectiveSidebarWidth +
                                                                  delta)
                                                              .clamp(
                                                            AppController
                                                                .minSidebarWidth,
                                                            maxSidebarForTier,
                                                          ),
                                                        );
                                                      },
                                                      onDragEnd: () =>
                                                          c.setSidebarWidth(
                                                        c.sidebarWidth,
                                                        persist: true,
                                                      ),
                                                      onReset: () =>
                                                          c.setSidebarWidth(
                                                        AppController
                                                            .defaultSidebarWidth,
                                                        persist: true,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            if (!inlineExpressionAllowed &&
                                c.sidebarSection == AppSidebarSection.chats &&
                                _drawerExprOpen &&
                                room != null)
                              _RightOverlayDrawer(
                                animate: animate,
                                isRtl: isRtl,
                                onDismiss: () =>
                                    setState(() => _drawerExprOpen = false),
                                child: expressionWidget,
                              ),
                            if (widget.callController != null)
                              CallOverlayLayer(
                                callController: widget.callController!,
                                appController: c,
                              ),
                          ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Dedicated full-width `36px` macOS titlebar strip (`DESIGN.md` Section 6).
///
/// Always physical LTR so the leading `78px` window-control safe zone strictly
/// clears macOS traffic lights across both English and Persian layouts.
class _MacTitlebarStrip extends StatelessWidget {
  const _MacTitlebarStrip({
    required this.title,
    this.isPersian = false,
  });

  final String title;
  final bool isPersian;

  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) {
          if (!kIsWeb && Platform.isMacOS) {
            _windowChannel.invokeMethod<void>('startDrag').catchError((_) {});
          }
        },
        child: Container(
          height: 36,
          width: double.infinity,
          decoration: BoxDecoration(
            color: colors.surface1,
            border: Border(
              bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              const SizedBox(width: 78),
              Expanded(
                child: Center(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: colors.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 78),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallsListPane extends StatelessWidget {
  const _CallsListPane({
    required this.controller,
    required this.callController,
    required this.width,
  });

  final AppController controller;
  final CallController? callController;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = controller.strings.isRtl;
    final roomIsGroup = <String, bool>{
      for (final r in controller.allRooms) r.id: !r.isDirect,
    };
    final dmRooms = controller.allRooms
        .where((r) => !r.isAdminRoom && !r.isInvite)
        .toList();

    return Container(
      width: width,
      color: c.surface1,
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp16,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  isRtl ? 'تماس‌ها' : 'Calls',
                  style: BriskType.pageTitle(
                    isPersian: isRtl,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.borderSubtle),
          Expanded(
            child: RepaintBoundary(
              child: ListenableBuilder(
                listenable: controller.callHistoryStore,
                builder: (context, _) {
                  final recentCalls = controller.callHistoryStore.entries;
                  if (recentCalls.isEmpty && dmRooms.isEmpty) {
                    return BriskEmptyState(
                      icon: LucideIcons.phone,
                      title: isRtl
                          ? 'مخاطبی برای تماس موجود نیست'
                          : 'No contacts available to call',
                      isPersian: isRtl,
                    );
                  }
                  return CustomScrollView(
                    slivers: [
                      if (recentCalls.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: BriskSectionHeader(
                            title: isRtl ? 'تماس‌های اخیر' : 'Recent calls',
                            count: recentCalls.length,
                            isPersian: isRtl,
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(
                            BriskSpacing.sp8,
                            0,
                            BriskSpacing.sp8,
                            BriskSpacing.sp8,
                          ),
                          sliver: SliverList.separated(
                            addRepaintBoundaries: false,
                            itemCount: recentCalls.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              indent: 56,
                              endIndent: 8,
                              color: c.borderSubtle,
                            ),
                            itemBuilder: (_, i) {
                              final entry = recentCalls[i];
                              final isGroup =
                                  roomIsGroup[entry.roomId] ?? false;
                              final room = controller.roomById(entry.roomId);
                              final rawPeerId = entry.peerUserId.trim();
                              final resolvedPeerId =
                                  (rawPeerId.startsWith('@') &&
                                          rawPeerId.contains(':'))
                                      ? rawPeerId
                                      : (room != null && room.isDirect
                                          ? (controller
                                                  .directPeerUserId(room)
                                                  ?.trim() ??
                                              room.directPeerUserId?.trim())
                                          : null);
                              return RepaintBoundary(
                                child: _DesktopRecentCallRow(
                                  key: ValueKey(
                                    'desktop-recent-call-${entry.id}',
                                  ),
                                  entry: entry,
                                  room: room,
                                  resolvedPeerUserId: resolvedPeerId,
                                  isRtl: isRtl,
                                  onRedial: callController == null
                                      ? null
                                      : () => callController!.startCall(
                                            targetRoomId: entry.roomId,
                                            targetPeerName: entry.peerName,
                                            targetPeerUserId: resolvedPeerId,
                                            video: entry.isVideo,
                                            isGroupCall: isGroup,
                                          ),
                                  onRedialVoice: callController == null
                                      ? null
                                      : () => callController!.startCall(
                                            targetRoomId: entry.roomId,
                                            targetPeerName: entry.peerName,
                                            targetPeerUserId: resolvedPeerId,
                                            video: false,
                                            isGroupCall: isGroup,
                                          ),
                                  onRedialVideo: callController == null
                                      ? null
                                      : () => callController!.startCall(
                                            targetRoomId: entry.roomId,
                                            targetPeerName: entry.peerName,
                                            targetPeerUserId: resolvedPeerId,
                                            video: true,
                                            isGroupCall: isGroup,
                                          ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                      if (dmRooms.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: BriskSectionHeader(
                            title: isRtl ? 'مخاطبین' : 'Contacts',
                            count: dmRooms.length,
                            isPersian: isRtl,
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(
                            BriskSpacing.sp8,
                            0,
                            BriskSpacing.sp8,
                            BriskSpacing.sp16,
                          ),
                          sliver: SliverList.builder(
                            addRepaintBoundaries: false,
                            itemCount: dmRooms.length,
                            itemBuilder: (_, i) {
                              final r = dmRooms[i];
                              final peerId = r.isDirect
                                  ? (controller.directPeerUserId(r)?.trim() ??
                                      r.directPeerUserId?.trim())
                                  : null;
                              final showPeerId = peerId != null &&
                                  peerId.isNotEmpty &&
                                  peerId.toLowerCase() !=
                                      r.displayName.trim().toLowerCase();
                              return RepaintBoundary(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: BriskSpacing.sp8,
                                    vertical: BriskSpacing.sp4,
                                  ),
                                  child: Row(
                                    children: [
                                      BriskAvatar(
                                        initials: BriskAvatarHelper.initialsFor(
                                          r.displayName,
                                        ),
                                        color: BriskAvatarHelper.toneFor(
                                          r.id,
                                          c,
                                        ),
                                        size: 38,
                                        statusRingColor: c.surface1,
                                        imageBytes: controller
                                            .cachedAvatarBytes(r.avatarUrl),
                                        imageKey: r.avatarUrl,
                                        imageLoader: r.avatarUrl != null
                                            ? () => controller
                                                .getAvatarBytes(r.avatarUrl!)
                                            : null,
                                      ),
                                      const SizedBox(width: BriskSpacing.sp12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              r.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: BriskType.sectionTitle(
                                                isPersian: isRtl,
                                                color: c.textPrimary,
                                              ),
                                            ),
                                            if (showPeerId)
                                              Text(
                                                peerId,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textDirection:
                                                    TextDirection.ltr,
                                                style: BriskType.micro(
                                                  isPersian: false,
                                                  color: c.textMuted,
                                                  tabular: true,
                                                ),
                                              )
                                            else
                                              Text(
                                                r.isDirect
                                                    ? (isRtl
                                                        ? 'تماس مستقیم'
                                                        : 'Direct call')
                                                    : (isRtl
                                                        ? 'تماس گروهی'
                                                        : 'Group room'),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: BriskType.caption(
                                                  isPersian: isRtl,
                                                  color: c.textMuted,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      BriskIconButton(
                                        tooltip: isRtl
                                            ? 'تماس صوتی'
                                            : 'Voice call',
                                        color: c.brandText,
                                        icon: const Icon(
                                          LucideIcons.phone,
                                          size: 17,
                                        ),
                                        onPressed: callController == null
                                            ? null
                                            : () => callController!.startCall(
                                                  targetRoomId: r.id,
                                                  targetPeerName: r.displayName,
                                                  targetPeerUserId: peerId,
                                                  video: false,
                                                  isGroupCall: !r.isDirect,
                                                ),
                                      ),
                                      const SizedBox(width: BriskSpacing.sp4),
                                      BriskIconButton(
                                        tooltip: isRtl
                                            ? 'تماس تصویری'
                                            : 'Video call',
                                        color: c.brandText,
                                        icon: const Icon(
                                          LucideIcons.video,
                                          size: 18,
                                        ),
                                        onPressed: callController == null
                                            ? null
                                            : () => callController!.startCall(
                                                  targetRoomId: r.id,
                                                  targetPeerName: r.displayName,
                                                  targetPeerUserId: peerId,
                                                  video: true,
                                                  isGroupCall: !r.isDirect,
                                                ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopRecentCallRow extends StatelessWidget {
  const _DesktopRecentCallRow({
    super.key,
    required this.entry,
    required this.isRtl,
    this.room,
    this.resolvedPeerUserId,
    this.onRedial,
    this.onRedialVoice,
    this.onRedialVideo,
  });

  final CallHistoryEntry entry;
  final RoomSummary? room;
  final String? resolvedPeerUserId;
  final bool isRtl;
  final VoidCallback? onRedial;
  final VoidCallback? onRedialVoice;
  final VoidCallback? onRedialVideo;

  static bool _looksLikeMxid(String v) {
    final t = v.trim();
    return t.startsWith('@') && t.contains(':');
  }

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
    final Color badgeBg;
    final IconData arrowIcon;
    final String outcomeLabel;

    if (isMissed) {
      arrowColor = c.statusDangerText;
      badgeBg = c.statusDangerSubtle;
      arrowIcon = LucideIcons.phoneMissed;
      outcomeLabel = isRtl ? 'بی‌پاسخ' : 'Missed';
    } else if (isDeclined) {
      arrowColor = c.statusDangerText;
      badgeBg = c.statusDangerSubtle;
      arrowIcon = entry.direction == CallDirection.incoming
          ? LucideIcons.phoneMissed
          : LucideIcons.phoneOff;
      outcomeLabel = isRtl ? 'رد شده' : 'Declined';
    } else if (entry.outcome == CallOutcome.cancelled) {
      arrowColor = c.brandText;
      badgeBg = c.brandSubtle;
      arrowIcon = LucideIcons.phoneOutgoing;
      outcomeLabel = isRtl ? 'لغو شده' : 'Cancelled';
    } else if (entry.direction == CallDirection.incoming) {
      arrowColor = c.statusOnline;
      badgeBg = c.surface2;
      arrowIcon = LucideIcons.phoneIncoming;
      outcomeLabel = isRtl ? 'ورودی' : 'Incoming';
    } else {
      arrowColor = c.brandText;
      badgeBg = c.brandSubtle;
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

    return InkWell(
      onTap: onRedial,
      borderRadius: BriskRadius.md,
      hoverColor: c.surfaceHover,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp8,
          vertical: BriskSpacing.sp8,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: badgeBg,
                shape: BoxShape.circle,
              ),
              child: Icon(arrowIcon, size: 18, color: arrowColor),
            ),
            const SizedBox(width: BriskSpacing.sp12),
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
                      const SizedBox(width: BriskSpacing.sp8),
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
                        entry.isVideo ? LucideIcons.video : LucideIcons.phone,
                        size: 13,
                        color: isMissed ? arrowColor : c.textMuted,
                      ),
                      const SizedBox(width: BriskSpacing.sp4),
                      Flexible(
                        child: Text(
                          '$typeLabel · $outcomeLabel$durationLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: isMissed ? arrowColor : c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: BriskSpacing.sp4),
            BriskIconButton(
              tooltip: isRtl ? 'تماس صوتی' : 'Voice call',
              color: onRedialVoice != null ? c.brandText : c.textMuted,
              icon: const Icon(LucideIcons.phone, size: 17),
              onPressed: onRedialVoice,
            ),
            const SizedBox(width: BriskSpacing.sp4),
            BriskIconButton(
              tooltip: isRtl ? 'تماس تصویری' : 'Video call',
              color: onRedialVideo != null ? c.brandText : c.textMuted,
              icon: const Icon(LucideIcons.video, size: 18),
              onPressed: onRedialVideo,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactShellStack extends StatefulWidget {
  const _CompactShellStack({
    required this.showTimeline,
    required this.animate,
    required this.chatList,
    required this.timeline,
  });

  final bool showTimeline;
  final bool animate;
  final Widget chatList;
  final Widget timeline;

  @override
  State<_CompactShellStack> createState() => _CompactShellStackState();
}

class _CompactShellStackState extends State<_CompactShellStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.showTimeline ? 1.0 : 0.0,
    duration: widget.animate ? BriskDurations.panel : Duration.zero,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: BriskCurves.snappy,
    reverseCurve: BriskCurves.easeOut,
  );
  late final Animation<Offset> _listOffset = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.10, 0),
  ).animate(_curved);
  late final Animation<Offset> _timelineOffset = Tween<Offset>(
    begin: const Offset(0.14, 0),
    end: Offset.zero,
  ).animate(_curved);
  late final Animation<double> _listOpacity = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).animate(_curved);

  AnimationStatus _lastStatus = AnimationStatus.dismissed;

  @override
  void initState() {
    super.initState();
    _lastStatus = _controller.status;
    _controller.addStatusListener(_handleStatus);
  }

  void _handleStatus(AnimationStatus status) {
    final prevSettled = _lastStatus == AnimationStatus.dismissed ||
        _lastStatus == AnimationStatus.completed;
    final nextSettled = status == AnimationStatus.dismissed ||
        status == AnimationStatus.completed;
    _lastStatus = status;
    if (prevSettled != nextSettled && mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant _CompactShellStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.animate,
    );
    _controller.duration = motionEnabled ? BriskDurations.panel : Duration.zero;
    if (oldWidget.showTimeline != widget.showTimeline) {
      if (!motionEnabled) {
        _controller.value = widget.showTimeline ? 1.0 : 0.0;
      } else if (widget.showTimeline) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final listHidden = _controller.status == AnimationStatus.completed;
    final timelineHidden = _controller.status == AnimationStatus.dismissed;

    final listChild = RepaintBoundary(
      child: TickerMode(
        enabled: !listHidden,
        child: widget.chatList,
      ),
    );
    final timelineChild = RepaintBoundary(
      child: TickerMode(
        enabled: !timelineHidden,
        child: widget.timeline,
      ),
    );

    return Stack(
      children: [
        Offstage(
          offstage: listHidden,
          child: IgnorePointer(
            ignoring: widget.showTimeline,
            child: ExcludeFocus(
              excluding: widget.showTimeline,
              child: FadeTransition(
                opacity: _listOpacity,
                child: SlideTransition(
                  position: _listOffset,
                  child: listChild,
                ),
              ),
            ),
          ),
        ),
        Offstage(
          offstage: timelineHidden,
          child: IgnorePointer(
            ignoring: !widget.showTimeline,
            child: ExcludeFocus(
              excluding: !widget.showTimeline,
              child: FadeTransition(
                opacity: _curved,
                child: SlideTransition(
                  position: _timelineOffset,
                  child: timelineChild,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RightOverlayDrawer extends StatelessWidget {
  const _RightOverlayDrawer({
    required this.animate,
    required this.isRtl,
    required this.onDismiss,
    required this.child,
  });

  final bool animate;
  final bool isRtl;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    return Positioned.fill(
      child: Stack(
        children: [
          GestureDetector(
            onTap: onDismiss,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: animate ? BriskDurations.normal : Duration.zero,
              builder: (_, v, _) => ColoredBox(
                color: c.scrim.withValues(alpha: c.scrim.a * v),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Align(
            alignment: isRtl ? Alignment.centerLeft : Alignment.centerRight,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: animate ? BriskDurations.panel : Duration.zero,
              curve: BriskCurves.snappy,
              builder: (_, v, child) => Transform.translate(
                offset: Offset((isRtl ? -1 : 1) * v * 348, 0),
                child: child,
              ),
              child: RepaintBoundary(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: BriskElevation.floating(brightness),
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarResizeHandle extends StatefulWidget {
  const _SidebarResizeHandle({
    required this.onDragDelta,
    required this.onDragEnd,
    required this.onReset,
  });

  final ValueChanged<double> onDragDelta;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<_SidebarResizeHandle> createState() => _SidebarResizeHandleState();
}

class _SidebarResizeHandleState extends State<_SidebarResizeHandle> {
  bool _hovering = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: widget.onReset,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (d) => widget.onDragDelta(d.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _dragging = false);
          widget.onDragEnd();
        },
        child: Container(
          width: 6,
          color: Colors.transparent,
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: (_hovering || _dragging) ? 2 : 0,
            color: (_hovering || _dragging)
                ? c.brandPrimary
                : Colors.transparent,
          ),
        ),
      ),
    );
  }
}
