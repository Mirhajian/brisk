import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../services/call_controller.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'call_overlay.dart';
import 'chat_list_pane.dart';
import 'new_chat_dialog.dart';
import 'saved_messages_view.dart';
import 'settings_view.dart';
import 'timeline_pane.dart';
import 'widgets/account_switcher_popover.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/empty_chat_tips_panel.dart';
import 'widgets/expression_panel.dart';
import 'widgets/floating_nav_pill.dart';
import 'widgets/folder_rail.dart';
import 'widgets/media_send_dialog.dart';
import 'widgets/motion.dart';
import 'widgets/peer_profile_view.dart';
import 'widgets/user_not_found_dialog.dart';
import 'widgets/user_profile_modal.dart';

enum _LayoutTier { compact, medium, wide }

class ShellScreen extends StatefulWidget {
  const ShellScreen({
    super.key,
    required this.controller,
    this.callController,
  });

  final AppController controller;
  final CallController? callController;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  bool _compactShowTimeline = false;
  bool _showPeerProfile = false;
  bool _showExpressionPanel = true;
  bool _drawerExprOpen = false;
  SettingsCategory _settingsCategory = SettingsCategory.appearance;
  String? _lastProfileRoomId;
  ValueChanged<String>? _emojiInserter;

  @override
  void initState() {
    super.initState();
    widget.controller.onNativeFilesDropped = _handleFilesDropped;
  }

  @override
  void dispose() {
    if (widget.controller.onNativeFilesDropped == _handleFilesDropped) {
      widget.controller.onNativeFilesDropped = null;
    }
    super.dispose();
  }

  Future<void> _handleFilesDropped(List<String> paths, double? dropYFraction) async {
    final c = widget.controller;
    if (paths.isEmpty) return;
    final inSaved = c.showingSavedMessages;
    final room = c.selectedRoom;
    if (!inSaved && (room == null || room.isInvite)) return;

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
    if (inSaved) {
      String mediaKindFor(MediaDraftItem it) {
        if (!result.compress) return 'file';
        if (it.isImage) return 'image';
        if (it.isVideo) return 'video';
        return 'file';
      }

      if (result.items.length == 1) {
        final it = result.items.first;
        await c.savedMessagesStore.addMedia(
          path: it.path,
          filename: it.filename,
          mimeType: result.compress ? it.mimeType : 'application/octet-stream',
          mediaKind: mediaKindFor(it),
          caption: caption,
          compressed: result.compress,
        );
      } else {
        await c.savedMessagesStore.addMediaAlbum(
          items: [
            for (final it in result.items)
              (
                path: it.path,
                filename: it.filename,
                mimeType: result.compress ? it.mimeType : 'application/octet-stream',
                mediaKind: mediaKindFor(it),
              ),
          ],
          caption: caption,
          compressed: result.compress,
        );
      }
      return;
    }

    if (result.items.length > 1) {
      await c.sendMediaBatch(
        items: [
          for (final it in result.items)
            (
              filePath: it.path,
              filename: it.filename,
              mimeType: result.compress ? it.mimeType : 'application/octet-stream',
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
        if (lookup.displayName != null && lookup.displayName!.trim().isNotEmpty) {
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

  void _openProfile() {
    if (widget.controller.selectedRoom == null) return;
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

  void _toggleExpressionsForTier(_LayoutTier tier) {
    if (tier == _LayoutTier.wide) {
      setState(() => _showExpressionPanel = !_showExpressionPanel);
    } else {
      setState(() => _drawerExprOpen = !_drawerExprOpen);
    }
  }

  void _openSettings({SettingsCategory category = SettingsCategory.appearance}) {
    setState(() {
      _settingsCategory = category;
      _drawerExprOpen = false;
      _showPeerProfile = false;
    });
    widget.controller.setSidebarSection(AppSidebarSection.settings);
  }

  void _openSavedMessages() {
    setState(() {
      _showPeerProfile = false;
      _drawerExprOpen = false;
      _compactShowTimeline = true;
    });
    widget.controller.setShowingSavedMessages(true);
    widget.controller.setSidebarSection(AppSidebarSection.chats);
  }

  void _selectFolder(ChatFolder folder) {
    widget.controller.setShowingSavedMessages(false);
    widget.controller.setFolder(folder);
    widget.controller.setSidebarSection(AppSidebarSection.chats);
  }

  Widget _sectionTransition(Widget child, Animation<double> anim, bool animate) {
    if (!animate) return child;
    return FadeTransition(
      opacity: CurvedAnimation(parent: anim, curve: BriskCurves.easeOut),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.03, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: BriskCurves.snappy)),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final room = c.selectedRoom;
    final s = c.strings;
    final isRtl = s.isRtl;
    final animate = c.animationsEnabled;

    if (_showPeerProfile && room?.id != _lastProfileRoomId) {
      _showPeerProfile = false;
      _lastProfileRoomId = null;
    }

    return Directionality(
      textDirection: s.direction,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final tier = width >= 1220
              ? _LayoutTier.wide
              : (width >= 860 ? _LayoutTier.medium : _LayoutTier.compact);

          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
                c.setSidebarSection(AppSidebarSection.chats);
                c.focusChatSearch();
              },
              const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
                c.setSidebarSection(AppSidebarSection.chats);
                c.focusChatSearch();
              },
              const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
                _closeProfile();
                c.toggleInChatSearch();
              },
              const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
                _closeProfile();
                c.toggleInChatSearch();
              },
              const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
                  showNewChatDialog(context, c),
              const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
                  showNewChatDialog(context, c),
              const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () {
                if (_showPeerProfile) {
                  _closeProfile();
                } else {
                  _openProfile();
                }
              },
              const SingleActivator(LogicalKeyboardKey.keyI, control: true): () {
                if (_showPeerProfile) {
                  _closeProfile();
                } else {
                  _openProfile();
                }
              },
              const SingleActivator(LogicalKeyboardKey.comma, meta: true): () =>
                  _openSettings(category: SettingsCategory.appearance),
              const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
                  _openSettings(category: SettingsCategory.appearance),
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (_showPeerProfile) {
                  _closeProfile();
                } else if (c.showInChatSearch) {
                  c.toggleInChatSearch();
                } else if (c.replyingTo != null || c.editingMessage != null) {
                  c.clearReplyOrEdit();
                } else if (c.sidebarSection != AppSidebarSection.chats) {
                  c.setSidebarSection(AppSidebarSection.chats);
                } else if (tier != _LayoutTier.wide && _drawerExprOpen) {
                  setState(() => _drawerExprOpen = false);
                } else {
                  FocusScope.of(context).unfocus();
                }
              },
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                body: Builder(
                  builder: (context) {
                    final p = context.palette;
                    final myAvatarUrl = c.myProfile?.avatarUrl;
                    final myDisplayName = c.myProfile?.displayName;
                    final myInitials = (myDisplayName != null && myDisplayName.trim().isNotEmpty)
                        ? String.fromCharCodes(myDisplayName.trim().runes.take(2)).toUpperCase()
                        : ((c.session?.userId ?? 'ME')
                            .replaceFirst('@', '')
                            .split(':')
                            .first
                            .trim()
                            .runes
                            .take(2)
                            .map(String.fromCharCode)
                            .join()
                            .toUpperCase());

                    final navPill = Builder(
                      builder: (pillCtx) => FloatingSidebarNavPill(
                        activeSection: c.sidebarSection,
                        animate: animate,
                        accountInitials: myInitials.isEmpty ? 'ME' : myInitials,
                        accountAvatarBytes: c.cachedAvatarBytes(myAvatarUrl),
                        accountAvatarKey: myAvatarUrl,
                        accountAvatarLoader: myAvatarUrl != null
                            ? () => c.getAvatarBytes(myAvatarUrl)
                            : null,
                        accountTooltip: c.session != null
                            ? (isRtl
                                ? '${c.session!.userId} · کلیک: تنظیمات · راست‌کلیک: تغییر حساب'
                                : '${c.session!.userId} · Click: Settings · Right-click: Switch account')
                            : 'Account & Settings',
                        onSelect: (section) {
                          if (section == AppSidebarSection.settings) {
                            _openSettings(category: SettingsCategory.account);
                          } else {
                            c.setSidebarSection(section);
                          }
                        },
                        onAccountSecondaryTap: (pos) => showAccountSwitcherPopover(
                          context: pillCtx,
                          anchor: pos,
                          controller: c,
                        ),
                      ),
                    );

                    final showRail = tier != _LayoutTier.compact;
                    final availableAfterRail = showRail ? (width - 74) : width;
                    final maxSidebarForTier = math.max(
                      AppController.minSidebarWidth,
                      math.min(
                        tier == _LayoutTier.wide ? AppController.maxSidebarWidth : 310.0,
                        availableAfterRail * 0.38,
                      ),
                    );
                    final effectiveSidebarWidth = c.sidebarWidth.clamp(
                      AppController.minSidebarWidth,
                      maxSidebarForTier,
                    );

                    final isAdminConsoleVisible =
                        !c.showingSavedMessages && room != null && room.isAdminRoom && !room.isInvite && c.adminConsoleMode && !_showPeerProfile;
                    final expressionWidget = ExpressionPanel(
                      animationsEnabled: animate,
                      reserveTrafficLightSpace: isRtl && tier == _LayoutTier.wide,
                      onSelectEmoji: (emoji) {
                        _closeProfile();
                        _emojiInserter?.call(emoji);
                      },
                      onSelectSticker: (sticker) {
                        if (room != null && !room.isInvite) {
                          _closeProfile();
                          c.sendMessage(sticker);
                        }
                      },
                      onSendStickerFile: (filePath, filename, mimeType) {
                        if (room != null && !room.isInvite) {
                          _closeProfile();
                          c.sendFile(
                            filePath: filePath,
                            filename: filename,
                            mimeType: mimeType,
                          );
                        }
                      },
                      onClose: tier == _LayoutTier.wide
                          ? () => setState(() => _showExpressionPanel = false)
                          : () => setState(() => _drawerExprOpen = false),
                    );

                    final centerChatOrProfile = c.showingSavedMessages
                        ? KeyedSubtree(
                            key: const ValueKey('saved-messages-view'),
                            child: SavedMessagesView(
                              store: c.savedMessagesStore,
                              isRtl: isRtl,
                              wallpaper: c.wallpaper,
                              fontSize: c.messageFontSize,
                              bubbleRadius: c.bubbleRadius,
                              animationsEnabled: animate,
                              showBackButton: tier == _LayoutTier.compact,
                              reserveTrafficLightSpace: tier == _LayoutTier.compact ||
                                  (isRtl && (tier != _LayoutTier.wide || !_showExpressionPanel)),
                              onMentionTap: _openUserProfileById,
                              mentionResolver: c.resolveMentionPreview,
                              onClose: tier == _LayoutTier.compact
                                  ? () {
                                      setState(() => _compactShowTimeline = false);
                                      c.setShowingSavedMessages(false);
                                    }
                                  : null,
                            ),
                          )
                        : room == null
                        ? EmptyChatTipsPanel(
                            controller: c,
                            onOpenAppearanceSettings: () =>
                                _openSettings(category: SettingsCategory.appearance),
                          )
                        : AnimatedSwitcher(
                            duration: animate ? BriskDurations.normal : Duration.zero,
                            switchInCurve: BriskCurves.snappy,
                            switchOutCurve: BriskCurves.easeOut,
                            transitionBuilder: (child, anim) =>
                                _sectionTransition(child, anim, animate),
                            child: _showPeerProfile
                                ? KeyedSubtree(
                                    key: ValueKey('profile-${room.id}'),
                                    child: PeerProfileView(
                                      room: room,
                                      members: c.currentMembers,
                                      messages: c.currentMessages,
                                      isMuted: c.isMuted(room.id),
                                      strings: s,
                                      onBack: _closeProfile,
                                      onToggleMute: () => c.toggleMute(room.id),
                                      onSearchTap: () {
                                        _closeProfile();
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
                                      reserveTrafficLightSpace: tier == _LayoutTier.compact ||
                                          (isRtl &&
                                              (tier != _LayoutTier.wide ||
                                                  !_showExpressionPanel ||
                                                  isAdminConsoleVisible)),
                                      onMemberTap: _openUserProfileById,
                                    ),
                                  )
                                : KeyedSubtree(
                                    key: const ValueKey('timeline-active'),
                                    child: TimelinePane(
                                      controller: c,
                                      callController: widget.callController,
                                      showBackButton: tier == _LayoutTier.compact,
                                      reserveTrafficLightSpace: isRtl &&
                                          (tier != _LayoutTier.wide ||
                                              !_showExpressionPanel ||
                                              isAdminConsoleVisible),
                                      onBack: () => setState(() => _compactShowTimeline = false),
                                      onToggleInfo: _openProfile,
                                      onOpenUserProfile: _openUserProfileById,
                                      onToggleExpressions: () => _toggleExpressionsForTier(tier),
                                      onRegisterEmojiInserter: (fn) => _emojiInserter = fn,
                                    ),
                                  ),
                          );

                    void startVoiceCall(RoomSummary r) {
                      widget.callController?.startCall(
                        targetRoomId: r.id,
                        targetPeerName: r.displayName,
                        video: false,
                      );
                    }

                    void startVideoCall(RoomSummary r) {
                      widget.callController?.startCall(
                        targetRoomId: r.id,
                        targetPeerName: r.displayName,
                        video: true,
                      );
                    }

                    final dropOverlay = ValueListenableBuilder<
                        ({bool visible, int count, bool hasMedia, double? dropYFraction})>(
                      valueListenable: c.dragOverlayState,
                      builder: (_, drag, _) => MediaDropOverlay(
                        visible: drag.visible,
                        fileCount: drag.count,
                        hasMedia: drag.hasMedia,
                        dropYFraction: drag.dropYFraction,
                        isRtl: isRtl,
                        animationsEnabled: animate,
                      ),
                    );

                    final centerChatWithDropOverlay = Stack(
                      children: [
                        centerChatOrProfile,
                        Positioned.fill(child: dropOverlay),
                      ],
                    );

                    return Stack(
                      children: [
                        if (tier == _LayoutTier.compact)
                          AnimatedSwitcher(
                            duration: animate ? BriskDurations.panel : Duration.zero,
                            transitionBuilder: (child, anim) =>
                                _sectionTransition(child, anim, animate),
                            child: c.sidebarSection == AppSidebarSection.settings
                                ? KeyedSubtree(
                                    key: const ValueKey('sec-settings-c'),
                                    child: InlineSettingsWorkspace(
                                      controller: c,
                                      initialCategory: _settingsCategory,
                                      onClose: () => c.setSidebarSection(AppSidebarSection.chats),
                                      bottomOverlay: navPill,
                                    ),
                                  )
                                : KeyedSubtree(
                                    key: ValueKey('sec-${c.sidebarSection.name}-c'),
                                    child: _CompactShellStack(
                                      showTimeline: _compactShowTimeline &&
                                          (room != null || c.showingSavedMessages),
                                      animate: animate,
                                      chatList: c.sidebarSection == AppSidebarSection.calls
                                          ? _CallsListPane(
                                              controller: c,
                                              callController: widget.callController,
                                              width: width,
                                              bottomOverlay: navPill,
                                            )
                                          : ChatListPane(
                                              controller: c,
                                              widthOverride: width,
                                              showTopSafeArea: true,
                                              bottomOverlay: navPill,
                                              onOpenSecuritySettings: () =>
                                                  _openSettings(category: SettingsCategory.privacy),
                                              onStartVoiceCall: widget.callController != null
                                                  ? startVoiceCall
                                                  : null,
                                              onStartVideoCall: widget.callController != null
                                                  ? startVideoCall
                                                  : null,
                                              onRoomTapped: () {
                                                c.setShowingSavedMessages(false);
                                                setState(() {
                                                  _showPeerProfile = false;
                                                  _compactShowTimeline = true;
                                                });
                                              },
                                              onOpenSavedMessages: _openSavedMessages,
                                              savedMessagesSelected: c.showingSavedMessages,
                                            ),
                                      timeline: centerChatWithDropOverlay,
                                    ),
                                  ),
                          )
                        else
                          Row(
                            children: [
                              FolderRail(
                                controller: c,
                                hasAdminRoom: c.hasAdminRoom,
                                onSelectFolder: _selectFolder,
                                onOpenSettings: () =>
                                    _openSettings(category: SettingsCategory.folders),
                              ),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: animate ? BriskDurations.panel : Duration.zero,
                                  switchInCurve: BriskCurves.snappy,
                                  switchOutCurve: BriskCurves.easeOut,
                                  transitionBuilder: (child, anim) =>
                                      _sectionTransition(child, anim, animate),
                                  child: c.sidebarSection == AppSidebarSection.settings
                                      ? KeyedSubtree(
                                          key: const ValueKey('ws-settings'),
                                          child: InlineSettingsWorkspace(
                                            controller: c,
                                            initialCategory: _settingsCategory,
                                            sidebarWidth: effectiveSidebarWidth,
                                            onClose: () =>
                                                c.setSidebarSection(AppSidebarSection.chats),
                                            bottomOverlay: navPill,
                                          ),
                                        )
                                      : KeyedSubtree(
                                          key: ValueKey('ws-${c.sidebarSection.name}'),
                                          child: Stack(
                                            children: [
                                              Row(
                                                children: [
                                                  c.sidebarSection == AppSidebarSection.calls
                                                      ? _CallsListPane(
                                                          controller: c,
                                                          callController: widget.callController,
                                                          width: effectiveSidebarWidth,
                                                          bottomOverlay: navPill,
                                                        )
                                                      : ChatListPane(
                                                          controller: c,
                                                          widthOverride: effectiveSidebarWidth,
                                                          bottomOverlay: navPill,
                                                          onOpenSecuritySettings: () =>
                                                              _openSettings(
                                                            category: SettingsCategory.privacy,
                                                          ),
                                                          onStartVoiceCall:
                                                              widget.callController != null
                                                                  ? startVoiceCall
                                                                  : null,
                                                          onStartVideoCall:
                                                              widget.callController != null
                                                                  ? startVideoCall
                                                                  : null,
                                                          onRoomTapped: () {
                                                            c.setShowingSavedMessages(false);
                                                            _closeProfile();
                                                          },
                                                          onOpenSavedMessages: _openSavedMessages,
                                                          savedMessagesSelected: c.showingSavedMessages,
                                                        ),
                                                  Container(width: 1, color: p.divider),
                                                  Expanded(
                                                    child: c.sidebarSection ==
                                                            AppSidebarSection.calls
                                                        ? EmptyChatTipsPanel(
                                                            controller: c,
                                                            onOpenAppearanceSettings: () =>
                                                                _openSettings(
                                                              category: SettingsCategory.calls,
                                                            ),
                                                            onClose: () => c.setSidebarSection(
                                                              AppSidebarSection.chats,
                                                            ),
                                                          )
                                                        : centerChatWithDropOverlay,
                                                  ),
                                                  if (tier == _LayoutTier.wide &&
                                                      c.sidebarSection == AppSidebarSection.chats &&
                                                      room != null &&
                                                      !room.isInvite &&
                                                      !c.showingSavedMessages &&
                                                      !isAdminConsoleVisible)
                                                    SmoothWidthPanel(
                                                      isOpen: _showExpressionPanel,
                                                      targetWidth: 288,
                                                      enabled: animate,
                                                      child: expressionWidget,
                                                    ),
                                                ],
                                              ),
                                              Positioned(
                                                top: 0,
                                                bottom: 0,
                                                left: isRtl ? null : effectiveSidebarWidth - 3,
                                                right: isRtl ? effectiveSidebarWidth - 3 : null,
                                                child: _SidebarResizeHandle(
                                                  onDragDelta: (dx) {
                                                    final delta = isRtl ? -dx : dx;
                                                    c.setSidebarWidth(
                                                      (effectiveSidebarWidth + delta).clamp(
                                                        AppController.minSidebarWidth,
                                                        maxSidebarForTier,
                                                      ),
                                                    );
                                                  },
                                                  onDragEnd: () => c.setSidebarWidth(
                                                    c.sidebarWidth,
                                                    persist: true,
                                                  ),
                                                  onReset: () => c.setSidebarWidth(
                                                    AppController.defaultSidebarWidth,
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
                        if (tier != _LayoutTier.wide &&
                            c.sidebarSection == AppSidebarSection.chats &&
                            _drawerExprOpen &&
                            room != null)
                          _RightOverlayDrawer(
                            animate: animate,
                            isRtl: isRtl,
                            onDismiss: () => setState(() => _drawerExprOpen = false),
                            child: expressionWidget,
                          ),
                        if (widget.callController != null)
                          CallOverlayLayer(callController: widget.callController!),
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
  }
}

class _CallsListPane extends StatelessWidget {
  const _CallsListPane({
    required this.controller,
    required this.callController,
    required this.width,
    this.bottomOverlay,
  });

  final AppController controller;
  final CallController? callController;
  final double width;
  final Widget? bottomOverlay;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dmRooms = controller.allRooms.where((r) => !r.isAdminRoom && !r.isInvite).toList();

    return Container(
      width: width,
      color: p.sidebarBg,
      child: Stack(
        children: [
          Column(
            children: [
              const SizedBox(
                height: 48,
                child: Center(
                  child: Text(
                    'Calls',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              Divider(height: 1, color: p.divider),
              Expanded(
                child: dmRooms.isEmpty
                    ? Center(
                        child: Text(
                          'No contacts available to call',
                          style: TextStyle(fontSize: 12.5, color: p.mutedText),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 86),
                        itemCount: dmRooms.length,
                        itemBuilder: (_, i) {
                          final r = dmRooms[i];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            leading: BriskAvatar(
                              initials: r.initials,
                              color: p.accent,
                              size: 38,
                              imageBytes: controller.cachedAvatarBytes(r.avatarUrl),
                              imageKey: r.avatarUrl,
                              imageLoader: r.avatarUrl != null
                                  ? () => controller.getAvatarBytes(r.avatarUrl!)
                                  : null,
                            ),
                            title: Text(
                              r.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              r.isDirect ? 'Direct call' : 'Group room',
                              style: TextStyle(fontSize: 11, color: p.mutedText),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Voice call',
                                  icon: Icon(Icons.call_outlined, size: 18, color: p.accent),
                                  onPressed: callController == null
                                      ? null
                                      : () => callController!.startCall(
                                            targetRoomId: r.id,
                                            targetPeerName: r.displayName,
                                            video: false,
                                            isGroupCall: !r.isDirect,
                                          ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Video call',
                                  icon: Icon(Icons.videocam_outlined, size: 19, color: p.accent),
                                  onPressed: callController == null
                                      ? null
                                      : () => callController!.startCall(
                                            targetRoomId: r.id,
                                            targetPeerName: r.displayName,
                                            video: true,
                                            isGroupCall: !r.isDirect,
                                          ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          if (bottomOverlay != null)
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(child: bottomOverlay!),
            ),
        ],
      ),
    );
  }
}

class _CompactShellStack extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final duration = animate ? BriskDurations.panel : Duration.zero;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: BriskCurves.snappy,
      switchOutCurve: BriskCurves.easeOut,
      transitionBuilder: (child, anim) {
        final isIncomingTimeline = child.key == const ValueKey('timeline');
        final offset = Tween<Offset>(
          begin: Offset(isIncomingTimeline ? 0.14 : -0.10, 0),
          end: Offset.zero,
        ).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: offset, child: child),
        );
      },
      child: showTimeline
          ? KeyedSubtree(key: const ValueKey('timeline'), child: timeline)
          : KeyedSubtree(key: const ValueKey('list'), child: chatList),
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
    return Positioned.fill(
      child: Stack(
        children: [
          GestureDetector(
            onTap: onDismiss,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: animate ? BriskDurations.normal : Duration.zero,
              builder: (_, v, _) => ColoredBox(
                color: Colors.black.withValues(alpha: 0.34 * v),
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
                offset: Offset((isRtl ? -1 : 1) * v * 288, 0),
                child: child,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 24,
                      offset: Offset(isRtl ? 6 : -6, 0),
                    ),
                  ],
                ),
                child: child,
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
    final p = context.palette;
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
            color: (_hovering || _dragging) ? p.accent : Colors.transparent,
          ),
        ),
      ),
    );
  }
}
