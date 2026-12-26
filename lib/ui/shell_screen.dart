import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../core/theme.dart';
import '../services/call_controller.dart';
import '../services/call_history_store.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'call_overlay.dart';
import 'chat_list_pane.dart';
import 'mobile/mobile_shell.dart';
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
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      return MobileShell(
        controller: widget.controller,
        callController: widget.callController,
      );
    }

    final isMacOS = !kIsWeb && Platform.isMacOS;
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

                    final navPill = RepaintBoundary(
                      child: Builder(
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
                      reserveTrafficLightSpace: isMacOS && isRtl && tier == _LayoutTier.wide,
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

                    void startVoiceCall(RoomSummary r) {
                      widget.callController?.startCall(
                        targetRoomId: r.id,
                        targetPeerName: r.displayName,
                        video: false,
                        isGroupCall: !r.isDirect,
                      );
                    }

                    void startVideoCall(RoomSummary r) {
                      widget.callController?.startCall(
                        targetRoomId: r.id,
                        targetPeerName: r.displayName,
                        video: true,
                        isGroupCall: !r.isDirect,
                      );
                    }

                    final centerChatOrProfile = c.showingSavedMessages
                        ? KeyedSubtree(
                            key: const ValueKey('saved-messages-view'),
                            child: RepaintBoundary(
                              child: SavedMessagesView(
                                store: c.savedMessagesStore,
                                isRtl: isRtl,
                                wallpaper: c.wallpaper,
                                fontSize: c.messageFontSize,
                                bubbleRadius: c.bubbleRadius,
                                animationsEnabled: animate,
                                showBackButton: tier == _LayoutTier.compact,
                                reserveTrafficLightSpace: isMacOS &&
                                    (tier == _LayoutTier.compact ||
                                        (isRtl && (tier != _LayoutTier.wide || !_showExpressionPanel))),
                                onMentionTap: _openUserProfileById,
                                mentionResolver: c.resolveMentionPreview,
                                onClose: tier == _LayoutTier.compact
                                    ? () {
                                        setState(() => _compactShowTimeline = false);
                                        c.setShowingSavedMessages(false);
                                      }
                                    : null,
                              ),
                            ),
                          )
                        : room == null
                        ? RepaintBoundary(
                            child: EmptyChatTipsPanel(
                              controller: c,
                              onOpenAppearanceSettings: () =>
                                  _openSettings(category: SettingsCategory.appearance),
                            ),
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
                                    child: RepaintBoundary(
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
                                        reserveTrafficLightSpace: isMacOS &&
                                            (tier == _LayoutTier.compact ||
                                                (isRtl &&
                                                    (tier != _LayoutTier.wide ||
                                                        !_showExpressionPanel ||
                                                        isAdminConsoleVisible))),
                                        onMemberTap: _openUserProfileById,
                                      ),
                                    ),
                                  )
                                : KeyedSubtree(
                                    key: const ValueKey('timeline-active'),
                                    child: RepaintBoundary(
                                      child: TimelinePane(
                                        controller: c,
                                        callController: widget.callController,
                                        showBackButton: tier == _LayoutTier.compact,
                                        reserveTrafficLightSpace: isMacOS &&
                                            isRtl &&
                                            (tier != _LayoutTier.wide ||
                                                !_showExpressionPanel ||
                                                isAdminConsoleVisible),
                                        onBack: () => setState(() => _compactShowTimeline = false),
                                        onToggleInfo: _openProfile,
                                        onOpenUserProfile: _openUserProfileById,
                                        onToggleExpressions: () => _toggleExpressionsForTier(tier),
                                        onRegisterEmojiInserter: (fn) => _emojiInserter = fn,
                                        onOpenPrivacySettings: () =>
                                            _openSettings(category: SettingsCategory.privacy),
                                        onStartVoiceCall: widget.callController != null
                                            ? startVoiceCall
                                            : null,
                                        onStartVideoCall: widget.callController != null
                                            ? startVideoCall
                                            : null,
                                      ),
                                    ),
                                  ),
                          );

                    final dropOverlay = RepaintBoundary(
                      child: ValueListenableBuilder<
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
                                    child: RepaintBoundary(
                                      child: InlineSettingsWorkspace(
                                        controller: c,
                                        initialCategory: _settingsCategory,
                                        onClose: () => c.setSidebarSection(AppSidebarSection.chats),
                                        bottomOverlay: navPill,
                                      ),
                                    ),
                                  )
                                : KeyedSubtree(
                                    key: ValueKey('sec-${c.sidebarSection.name}-c'),
                                    child: _CompactShellStack(
                                      showTimeline: _compactShowTimeline &&
                                          (room != null || c.showingSavedMessages),
                                      animate: animate,
                                      chatList: c.sidebarSection == AppSidebarSection.calls
                                          ? RepaintBoundary(
                                              child: _CallsListPane(
                                                controller: c,
                                                callController: widget.callController,
                                                width: width,
                                                bottomOverlay: navPill,
                                              ),
                                            )
                                          : RepaintBoundary(
                                              child: ChatListPane(
                                                controller: c,
                                                widthOverride: width,
                                                showTopSafeArea: isMacOS,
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
                                            ),
                                      timeline: centerChatWithDropOverlay,
                                    ),
                                  ),
                          )
                        else
                          Row(
                            children: [
                              RepaintBoundary(
                                child: FolderRail(
                                  controller: c,
                                  hasAdminRoom: c.hasAdminRoom,
                                  showTopSafeArea: isMacOS,
                                  onSelectFolder: _selectFolder,
                                  onOpenSettings: () =>
                                      _openSettings(category: SettingsCategory.folders),
                                ),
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
                                          child: RepaintBoundary(
                                            child: InlineSettingsWorkspace(
                                              controller: c,
                                              initialCategory: _settingsCategory,
                                              sidebarWidth: effectiveSidebarWidth,
                                              onClose: () =>
                                                  c.setSidebarSection(AppSidebarSection.chats),
                                              bottomOverlay: navPill,
                                            ),
                                          ),
                                        )
                                      : KeyedSubtree(
                                          key: ValueKey('ws-${c.sidebarSection.name}'),
                                          child: Stack(
                                            children: [
                                              Row(
                                                children: [
                                                  c.sidebarSection == AppSidebarSection.calls
                                                      ? RepaintBoundary(
                                                          child: _CallsListPane(
                                                            controller: c,
                                                            callController: widget.callController,
                                                            width: effectiveSidebarWidth,
                                                            bottomOverlay: navPill,
                                                          ),
                                                        )
                                                      : RepaintBoundary(
                                                          child: ChatListPane(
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
                                                        ),
                                                  Container(width: 1, color: p.divider),
                                                  Expanded(
                                                    child: c.sidebarSection ==
                                                            AppSidebarSection.calls
                                                        ? RepaintBoundary(
                                                            child: EmptyChatTipsPanel(
                                                              controller: c,
                                                              onOpenAppearanceSettings: () =>
                                                                  _openSettings(
                                                                category: SettingsCategory.calls,
                                                              ),
                                                              onClose: () => c.setSidebarSection(
                                                                AppSidebarSection.chats,
                                                              ),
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
                                                      child: RepaintBoundary(
                                                        child: TickerMode(
                                                          enabled: _showExpressionPanel,
                                                          child: expressionWidget,
                                                        ),
                                                      ),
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
    final isRtl = controller.strings.isRtl;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final roomIsGroup = <String, bool>{
      for (final r in controller.allRooms) r.id: !r.isDirect,
    };
    final dmRooms = controller.allRooms.where((r) => !r.isAdminRoom && !r.isInvite).toList();

    return Container(
      width: width,
      color: p.sidebarBg,
      child: Stack(
        children: [
          Column(
            children: [
              SizedBox(
                height: 48,
                child: Center(
                  child: Text(
                    isRtl ? 'تماس‌ها' : 'Calls',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              Divider(height: 1, color: p.divider),
              Expanded(
                child: RepaintBoundary(
                  child: ListenableBuilder(
                  listenable: controller.callHistoryStore,
                  builder: (context, _) {
                    final recentCalls = controller.callHistoryStore.entries;
                    if (recentCalls.isEmpty && dmRooms.isEmpty) {
                      return Center(
                        child: Text(
                          isRtl
                              ? 'مخاطبی برای تماس موجود نیست'
                              : 'No contacts available to call',
                          style: TextStyle(fontSize: 12.5, color: p.mutedText),
                        ),
                      );
                    }
                    return CustomScrollView(
                      slivers: [
                        if (recentCalls.isNotEmpty) ...[
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                            sliver: SliverToBoxAdapter(
                              child: Text(
                                isRtl ? 'تماس‌های اخیر' : 'RECENT CALLS',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: isRtl ? 0 : 0.65,
                                  color: p.mutedText,
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              8,
                              0,
                              8,
                              dmRooms.isEmpty ? 86 : 10,
                            ),
                            sliver: SliverList.separated(
                              addRepaintBoundaries: false,
                              itemCount: recentCalls.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                indent: 56,
                                endIndent: 8,
                                color: p.divider.withValues(alpha: 0.6),
                              ),
                              itemBuilder: (_, i) {
                                final entry = recentCalls[i];
                                final isGroup = roomIsGroup[entry.roomId] ?? false;
                                return RepaintBoundary(
                                  child: _DesktopRecentCallRow(
                                    key: ValueKey('desktop-recent-call-${entry.id}'),
                                    entry: entry,
                                    isRtl: isRtl,
                                    isDark: isDark,
                                    onRedial: callController == null
                                        ? null
                                        : () => callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              video: entry.isVideo,
                                              isGroupCall: isGroup,
                                            ),
                                    onRedialVoice: callController == null
                                        ? null
                                        : () => callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
                                              video: false,
                                              isGroupCall: isGroup,
                                            ),
                                    onRedialVideo: callController == null
                                        ? null
                                        : () => callController!.startCall(
                                              targetRoomId: entry.roomId,
                                              targetPeerName: entry.peerName,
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
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                            sliver: SliverToBoxAdapter(
                              child: Text(
                                isRtl ? 'مخاطبین' : 'CONTACTS',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: isRtl ? 0 : 0.65,
                                  color: p.mutedText,
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 86),
                            sliver: SliverList.builder(
                              addRepaintBoundaries: false,
                              itemCount: dmRooms.length,
                              itemBuilder: (_, i) {
                                final r = dmRooms[i];
                                return RepaintBoundary(
                                  child: ListTile(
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
                                      r.isDirect
                                          ? (isRtl ? 'تماس مستقیم' : 'Direct call')
                                          : (isRtl ? 'تماس گروهی' : 'Group room'),
                                      style: TextStyle(fontSize: 11, color: p.mutedText),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: isRtl ? 'تماس صوتی' : 'Voice call',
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
                                          tooltip: isRtl ? 'تماس تصویری' : 'Video call',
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
          if (bottomOverlay != null)
            Positioned(
              bottom: 14,
              left: 0,
              right: 0,
              child: Center(
                child: RepaintBoundary(child: bottomOverlay!),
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
      borderRadius: BorderRadius.circular(10),
      hoverColor: p.hoverChat,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: arrowColor.withValues(alpha: isDark ? 0.16 : 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(arrowIcon, size: 18, color: arrowColor),
            ),
            const SizedBox(width: 10),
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
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isMissed ? arrowColor : fg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _formatTimestamp(entry.timestampMs, isRtl: isRtl),
                        style: TextStyle(
                          fontSize: 11,
                          color: p.mutedText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(
                        entry.isVideo
                            ? Icons.videocam_rounded
                            : Icons.call_rounded,
                        size: 12.5,
                        color: isMissed ? arrowColor : p.mutedText,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '$typeLabel · $outcomeLabel$durationLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isMissed
                                ? arrowColor.withValues(alpha: 0.9)
                                : p.mutedText,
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
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: isRtl ? 'تماس صوتی' : 'Voice call',
              icon: Icon(
                Icons.call_outlined,
                size: 17,
                color: onRedialVoice != null ? p.accent : p.mutedText,
              ),
              onPressed: onRedialVoice,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: isRtl ? 'تماس تصویری' : 'Video call',
              icon: Icon(
                Icons.videocam_outlined,
                size: 18,
                color: onRedialVideo != null ? p.accent : p.mutedText,
              ),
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
    _controller.duration = widget.animate ? BriskDurations.panel : Duration.zero;
    if (oldWidget.showTimeline != widget.showTimeline) {
      if (!widget.animate) {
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
              child: RepaintBoundary(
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
