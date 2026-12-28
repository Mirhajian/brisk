import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../platform/media_save_service.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import '../design/design_system.dart';
import 'media_lightbox.dart';
import 'user_profile_modal.dart';

enum _ProfileTab { members, media, files, links, security }

/// Full-width center-pane Profile / Room View for a contact, group, or admin room.
///
/// Built on the Phase 2C flat-tonal design system (`BriskColors`, `BriskType`,
/// `BriskAvatarHelper`, `LucideIcons`, zero blur/glow, honest `RoomEncryptionState`
/// warnings with zero decorative lock noise on hero avatars, and full RTL +
/// Jalali / Persian digits).
class PeerProfileView extends StatefulWidget {
  const PeerProfileView({
    super.key,
    required this.room,
    required this.members,
    required this.messages,
    required this.isMuted,
    required this.strings,
    required this.onBack,
    required this.onToggleMute,
    this.onVoiceCall,
    this.onVideoCall,
    this.onSearchTap,
    this.mediaLoader,
    this.avatarLoader,
    this.encryptionStatus,
    this.peerPresence,
    this.lastSeenPrivacy = LastSeenPrivacy.everybody,
    this.isOwnProfile = false,
    this.onMemberTap,
    this.onBioSaved,
    this.onStatusSaved,
    this.onActivitySaved,
    this.memberPresences = const {},
    this.reserveTrafficLightSpace = false,
  });

  final RoomSummary room;
  final List<RoomMember> members;
  final List<ChatMessage> messages;
  final bool isMuted;
  final AppStrings strings;
  final VoidCallback onBack;
  final VoidCallback onToggleMute;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final VoidCallback? onSearchTap;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;
  final EncryptionStatus? encryptionStatus;
  final UserPresenceInfo? peerPresence;
  final LastSeenPrivacy lastSeenPrivacy;
  final bool isOwnProfile;
  final void Function(String userId)? onMemberTap;
  final ValueChanged<String>? onBioSaved;
  final void Function(String emoji, String text)? onStatusSaved;
  final void Function(ActivityKind kind, String title, String detail)?
      onActivitySaved;
  final Map<String, UserPresenceInfo> memberPresences;
  final bool reserveTrafficLightSpace;

  @override
  State<PeerProfileView> createState() => _PeerProfileViewState();
}

class _PeerProfileViewState extends State<PeerProfileView> {
  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()\[\]]+');
  static const double _maxContentWidth = 720;

  late _ProfileTab _tab;
  bool _editingBio = false;
  bool _editingStatus = false;
  bool _editingActivity = false;

  late TextEditingController _bioController;
  late TextEditingController _statusEmojiController;
  late TextEditingController _statusTextController;
  late TextEditingController _activityTitleController;
  late TextEditingController _activityDetailController;
  ActivityKind _selectedActivityKind = ActivityKind.none;

  @override
  void initState() {
    super.initState();
    _tab = widget.room.isDirect ? _ProfileTab.media : _ProfileTab.members;
    _bioController = TextEditingController(text: widget.peerPresence?.bio ?? '');
    _statusEmojiController =
        TextEditingController(text: widget.peerPresence?.statusEmoji ?? '');
    _statusTextController =
        TextEditingController(text: widget.peerPresence?.statusText ?? '');
    _selectedActivityKind =
        widget.peerPresence?.activityKind ?? ActivityKind.none;
    _activityTitleController =
        TextEditingController(text: widget.peerPresence?.activityTitle ?? '');
    _activityDetailController =
        TextEditingController(text: widget.peerPresence?.activityDetail ?? '');
  }

  @override
  void didUpdateWidget(covariant PeerProfileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id) {
      _editingBio = false;
      _editingStatus = false;
      _editingActivity = false;
      if (widget.room.isDirect && _tab == _ProfileTab.members) {
        _tab = _ProfileTab.media;
      }
      _syncPresenceControllers();
    } else {
      if (widget.room.isDirect && _tab == _ProfileTab.members) {
        _tab = _ProfileTab.media;
      }
      if (oldWidget.peerPresence != widget.peerPresence) {
        if (!_editingBio) {
          _bioController.text = widget.peerPresence?.bio ?? '';
        }
        if (!_editingStatus) {
          _statusEmojiController.text = widget.peerPresence?.statusEmoji ?? '';
          _statusTextController.text = widget.peerPresence?.statusText ?? '';
        }
        if (!_editingActivity) {
          _selectedActivityKind =
              widget.peerPresence?.activityKind ?? ActivityKind.none;
          _activityTitleController.text =
              widget.peerPresence?.activityTitle ?? '';
          _activityDetailController.text =
              widget.peerPresence?.activityDetail ?? '';
        }
      }
    }
  }

  void _syncPresenceControllers() {
    _bioController.text = widget.peerPresence?.bio ?? '';
    _statusEmojiController.text = widget.peerPresence?.statusEmoji ?? '';
    _statusTextController.text = widget.peerPresence?.statusText ?? '';
    _selectedActivityKind =
        widget.peerPresence?.activityKind ?? ActivityKind.none;
    _activityTitleController.text = widget.peerPresence?.activityTitle ?? '';
    _activityDetailController.text = widget.peerPresence?.activityDetail ?? '';
  }

  @override
  void dispose() {
    _bioController.dispose();
    _statusEmojiController.dispose();
    _statusTextController.dispose();
    _activityTitleController.dispose();
    _activityDetailController.dispose();
    super.dispose();
  }

  String _subtitleText(RoomSummary room, AppStrings s) {
    if (room.isDirect) {
      return s.isRtl ? 'گفتگوی خصوصی' : 'Private chat';
    }
    final countLabel = BriskDigits.localize(
      '${room.memberCount}',
      isPersian: s.isRtl,
    );
    return '$countLabel ${s.members}';
  }

  String _localizeCryptoState(String raw, bool isRtl) {
    final normalized = raw.trim().toLowerCase();
    return switch (normalized) {
      'enabled' || 'active' => isRtl ? 'فعال' : 'Enabled',
      'disabled' || 'inactive' || 'none' => isRtl ? 'غیرفعال' : 'Disabled',
      'incomplete' => isRtl ? 'ناقص' : 'Incomplete',
      'enabling' => isRtl ? 'در حال فعال‌سازی' : 'Enabling',
      'disabling' => isRtl ? 'در حال غیرفعال‌سازی' : 'Disabling',
      'unknown' || '' => isRtl ? 'نامشخص' : 'Unknown',
      _ => raw,
    };
  }

  List<_ExtractedLink> _extractLinks(List<ChatMessage> messages) {
    final seen = <String>{};
    final results = <_ExtractedLink>[];
    for (final m in messages.reversed) {
      for (final match in _urlRegex.allMatches(m.body)) {
        var raw = match.group(0);
        if (raw == null) continue;
        while (raw!.isNotEmpty &&
            _isTrailingPunctuation(raw.codeUnitAt(raw.length - 1))) {
          raw = raw.substring(0, raw.length - 1);
        }
        if (raw.isEmpty || !seen.add(raw)) continue;
        results.add(
          _ExtractedLink(
            url: raw,
            host: Uri.tryParse(raw)?.host.replaceFirst(RegExp(r'^www\.'), '') ??
                raw,
            senderName: m.senderName,
            timestamp: m.timestamp,
          ),
        );
      }
    }
    return results;
  }

  static bool _isTrailingPunctuation(int codeUnit) =>
      codeUnit == 0x2E || // .
      codeUnit == 0x2C || // ,
      codeUnit == 0x3B || // ;
      codeUnit == 0x3A || // :
      codeUnit == 0x21 || // !
      codeUnit == 0x3F; // ?

  void _copyToClipboard(String text, {String? feedback}) {
    Clipboard.setData(ClipboardData(text: text));
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(feedback ?? widget.strings.copied),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final s = widget.strings;
    final room = widget.room;
    final avatarColor = BriskAvatarHelper.toneFor(room.avatarColorSeed, c);

    final mediaMsgs = widget.messages
        .where((m) => m.mediaKind == 'image' && m.mediaSourceJson != null)
        .toList()
        .reversed
        .toList();
    final fileMsgs = widget.messages
        .where((m) => m.mediaKind != null && m.mediaKind != 'image')
        .toList()
        .reversed
        .toList();
    final links = _extractLinks(widget.messages);

    final tabs = <_TabSpec>[
      if (!room.isDirect)
        _TabSpec(
          tab: _ProfileTab.members,
          label: s.members,
          count: widget.members.isNotEmpty ? widget.members.length : null,
        ),
      _TabSpec(
        tab: _ProfileTab.media,
        label: s.mediaTab,
        count: mediaMsgs.isNotEmpty ? mediaMsgs.length : null,
      ),
      _TabSpec(
        tab: _ProfileTab.files,
        label: s.filesTab,
        count: fileMsgs.isNotEmpty ? fileMsgs.length : null,
      ),
      _TabSpec(
        tab: _ProfileTab.links,
        label: s.linksTab,
        count: links.isNotEmpty ? links.length : null,
      ),
      _TabSpec(
        tab: _ProfileTab.security,
        label: s.securityTab,
      ),
    ];

    return Directionality(
      textDirection: s.direction,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): widget.onBack,
        },
        child: Focus(
          autofocus: true,
          child: ColoredBox(
            color: c.canvas,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(c, s, room),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final sidePad = math.max(
                        20.0,
                        (constraints.maxWidth - _maxContentWidth) / 2,
                      );
                      return CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding:
                                EdgeInsets.fromLTRB(sidePad, 20, sidePad, 0),
                            sliver: SliverToBoxAdapter(
                              child: _buildHero(c, s, room, avatarColor),
                            ),
                          ),
                          SliverPadding(
                            padding:
                                EdgeInsets.fromLTRB(sidePad, 18, sidePad, 0),
                            sliver: SliverToBoxAdapter(
                              child: _buildTabBar(c, s, tabs),
                            ),
                          ),
                          ..._buildActiveTabSlivers(
                            c: c,
                            s: s,
                            room: room,
                            sidePad: sidePad,
                            mediaMsgs: mediaMsgs,
                            fileMsgs: fileMsgs,
                            links: links,
                          ),
                          const SliverToBoxAdapter(child: SizedBox(height: 36)),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BriskColors c, AppStrings s, RoomSummary room) {
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final topSafe = isMobile ? MediaQuery.paddingOf(context).top : 0.0;
    final extraTop = widget.reserveTrafficLightSpace ? 28.0 : 0.0;
    return Container(
      height: 58 + extraTop + topSafe,
      padding: EdgeInsets.fromLTRB(12, extraTop + topSafe, 12, 0),
      decoration: BoxDecoration(
        color: c.surface1,
        border: Border(bottom: BorderSide(color: c.borderSubtle, width: 1.0)),
      ),
      child: Row(
        children: [
          _HeaderBackButton(
            label: s.back,
            isRtl: s.isRtl,
            onTap: widget.onBack,
          ),
          const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Text(
              room.displayName,
              textDirection: BidiDetector.detect(
                room.displayName,
                fallback: s.direction,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: BriskType.labelStrong(
                isPersian: BidiDetector.containsRtl(room.displayName),
                color: c.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: BriskSpacing.sp8),
          if (!isMobile)
            Tooltip(
              message: '${s.close} (Esc)',
              child: InkWell(
                borderRadius: BriskRadius.sm,
                onTap: widget.onBack,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BriskRadius.sm,
                    border: Border.all(color: c.borderSubtle, width: 1.0),
                  ),
                  child: Text(
                    'Esc',
                    style: BriskType.micro(
                      color: c.textMuted,
                      weight: FontWeight.w600,
                      tabular: false,
                    ),
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildHero(
    BriskColors c,
    AppStrings s,
    RoomSummary room,
    Color avatarColor,
  ) {
    final presence = widget.peerPresence;
    final showOnlineDot = presence?.isOnline == true &&
        (widget.isOwnProfile ||
            widget.lastSeenPrivacy != LastSeenPrivacy.nobody);
    final hasBioSection =
        (presence?.hasBio == true) || widget.isOwnProfile;
    final hasActivitySection =
        (presence?.hasActivity == true) || widget.isOwnProfile;
    final hasStatusSection =
        (presence?.hasStatus == true) || widget.isOwnProfile;
    final isRtl = s.isRtl;

    return Column(
      children: [
        BriskAvatar(
          initials: BriskAvatarHelper.initialsFor(room.displayName),
          color: avatarColor,
          size: 88,
          fontSize: 28,
          imageKey: room.avatarUrl,
          imageLoader: room.avatarUrl != null && widget.avatarLoader != null
              ? () => widget.avatarLoader!(room.avatarUrl!)
              : null,
          isOnline: showOnlineDot,
          statusDotColor: c.statusOnline,
          statusRingColor: c.canvas,
          child: room.isAdminRoom
              ? Icon(
                  LucideIcons.terminal,
                  color: BriskAvatarHelper.foregroundFor(avatarColor, c),
                  size: 36,
                )
              : null,
        ),
        const SizedBox(height: BriskSpacing.sp16),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: BriskEmojiText(
                room.displayName,
                textAlign: TextAlign.center,
                textDirection: BidiDetector.detect(
                  room.displayName,
                  fallback: s.direction,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: BriskType.displayTitle(
                  isPersian: BidiDetector.containsRtl(room.displayName),
                  color: c.textPrimary,
                ),
              ),
            ),
            if (room.isAdminRoom) ...[
              const SizedBox(width: BriskSpacing.sp8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: c.statusWarningSubtle,
                  borderRadius: BriskRadius.sm,
                  border: Border.all(color: c.statusWarningBorder, width: 1.0),
                ),
                child: Text(
                  s.adminBadge,
                  style: BriskType.micro(
                    isPersian: isRtl,
                    color: c.statusWarning,
                    weight: FontWeight.w600,
                    tabular: false,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        if (presence != null && (room.isDirect || widget.isOwnProfile)) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: BriskRadius.full,
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showOnlineDot) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: c.statusOnline,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  BriskDigits.localize(
                    formatLastSeen(
                      presence,
                      isRtl: isRtl,
                      privacy: widget.isOwnProfile
                          ? LastSeenPrivacy.everybody
                          : widget.lastSeenPrivacy,
                    ),
                    isPersian: isRtl,
                  ),
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: showOnlineDot ? c.statusOnline : c.textMuted,
                    weight: FontWeight.w600,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
        ] else
          Text(
            _subtitleText(room, s),
            textAlign: TextAlign.center,
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textMuted,
              tabular: true,
            ),
          ),
        if (room.encryptionState != RoomEncryptionState.encrypted) ...[
          const SizedBox(height: BriskSpacing.sp8),
          BriskUnencryptedWarning(
            state: room.encryptionState,
            compact: false,
            isPersian: isRtl,
          ),
        ],
        if (hasStatusSection) ...[
          const SizedBox(height: 10),
          if (_editingStatus && widget.isOwnProfile)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: _buildStatusEditor(c, s),
            )
          else
            ProfileStatusPill(
              emoji: presence?.statusEmoji ?? '',
              text: presence?.statusText ?? '',
              placeholder: isRtl ? 'تنظیم وضعیت…' : 'Set status…',
              onTap: widget.isOwnProfile
                  ? () {
                      _statusEmojiController.text = presence?.statusEmoji ?? '';
                      _statusTextController.text = presence?.statusText ?? '';
                      setState(() => _editingStatus = true);
                    }
                  : null,
            ),
        ],
        if (room.topic != null && room.topic!.trim().isNotEmpty) ...[
          const SizedBox(height: BriskSpacing.sp12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              room.topic!.trim(),
              textAlign: TextAlign.center,
              textDirection: BidiDetector.detect(
                room.topic!.trim(),
                fallback: s.direction,
              ),
              style: BriskType.bodyCompact(
                isPersian: BidiDetector.containsRtl(room.topic!),
                color: c.textSecondary,
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            if (widget.onVoiceCall != null)
              _ActionPill(
                icon: LucideIcons.phone,
                label: s.call,
                isPersian: isRtl,
                onTap: widget.onVoiceCall!,
              ),
            if (widget.onVideoCall != null)
              _ActionPill(
                icon: LucideIcons.video,
                label: s.videoCall,
                isPersian: isRtl,
                onTap: widget.onVideoCall!,
              ),
            _ActionPill(
              icon: widget.isMuted ? LucideIcons.bellOff : LucideIcons.bell,
              label: widget.isMuted ? s.unmute : s.mute,
              isPersian: isRtl,
              active: widget.isMuted,
              onTap: widget.onToggleMute,
            ),
            if (widget.onSearchTap != null)
              _ActionPill(
                icon: LucideIcons.search,
                label: s.search,
                isPersian: isRtl,
                onTap: widget.onSearchTap!,
              ),
          ],
        ),
        if (hasBioSection || hasActivitySection) ...[
          const SizedBox(height: 20),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasActivitySection) ...[
                  _buildActivitySection(c, s, presence),
                  if (hasBioSection) const SizedBox(height: 10),
                ],
                if (hasBioSection) _buildBioSection(c, s, presence),
              ],
            ),
          ),
        ],
      ],
    );
  }

  InputDecoration _editorFieldDecoration(
    BriskColors c,
    String hint,
    bool isRtl, {
    EdgeInsets? padding,
  }) =>
      InputDecoration(
        hintText: hint,
        hintStyle: BriskType.caption(isPersian: isRtl, color: c.textMuted),
        filled: true,
        fillColor: c.surface2,
        isDense: true,
        contentPadding:
            padding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BriskRadius.sm,
          borderSide: BorderSide(color: c.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BriskRadius.sm,
          borderSide: BorderSide(color: c.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BriskRadius.sm,
          borderSide: BorderSide(color: c.glacierAccent, width: 1.5),
        ),
      );

  Widget _buildStatusEditor(BriskColors c, AppStrings s) {
    final isRtl = s.isRtl;
    return Container(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final emoji in kBriskQuickStatusEmojis)
                InkWell(
                  borderRadius: BriskRadius.sm,
                  onTap: () =>
                      setState(() => _statusEmojiController.text = emoji),
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _statusEmojiController.text.trim() == emoji
                          ? c.surfaceSelected
                          : c.surface2,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(
                        color: _statusEmojiController.text.trim() == emoji
                            ? c.borderSelected
                            : c.borderSubtle,
                      ),
                    ),
                    child: Text(
                      emoji,
                      style: const TextStyle(
                        fontSize: 15,
                        fontFamilyFallback: BriskType.emojiFallback,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: BriskSpacing.sp8),
          Row(
            children: [
              SizedBox(
                width: 48,
                child: TextField(
                  controller: _statusEmojiController,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    fontFamilyFallback: BriskType.emojiFallback,
                  ),
                  decoration: _editorFieldDecoration(
                    c,
                    '🙂',
                    isRtl,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: TextField(
                  controller: _statusTextController,
                  autofocus: true,
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: c.textPrimary,
                  ),
                  onSubmitted: (_) => _saveStatus(),
                  decoration: _editorFieldDecoration(
                    c,
                    isRtl ? 'وضعیت شما…' : 'What are you up to?',
                    isRtl,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: BriskSpacing.sp8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              BriskButton(
                label: isRtl ? 'پاک کردن' : 'Clear',
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: isRtl,
                onPressed: () {
                  _statusEmojiController.clear();
                  _statusTextController.clear();
                  widget.onStatusSaved?.call('', '');
                  setState(() => _editingStatus = false);
                },
              ),
              const SizedBox(width: 4),
              BriskButton(
                label: s.cancel,
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: isRtl,
                onPressed: () => setState(() => _editingStatus = false),
              ),
              const SizedBox(width: 6),
              BriskButton(
                label: isRtl ? 'ذخیره' : 'Save',
                variant: BriskButtonVariant.primary,
                compact: true,
                isPersian: isRtl,
                onPressed: _saveStatus,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _saveStatus() {
    final emoji = _statusEmojiController.text.trim();
    final text = _statusTextController.text.trim();
    widget.onStatusSaved?.call(emoji, text);
    setState(() => _editingStatus = false);
  }

  Widget _buildBioSection(
    BriskColors c,
    AppStrings s,
    UserPresenceInfo? presence,
  ) {
    final isRtl = s.isRtl;
    final bioText = presence?.bio.trim() ?? '';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(LucideIcons.info, size: 14, color: c.textMuted),
              const SizedBox(width: 6),
              Text(
                isRtl ? 'بیوگرافی' : 'Bio',
                style: BriskType.micro(
                  isPersian: isRtl,
                  color: c.textMuted,
                  weight: FontWeight.w600,
                  tabular: false,
                ),
              ),
              const Spacer(),
              if (widget.isOwnProfile && !_editingBio)
                InkWell(
                  borderRadius: BriskRadius.sm,
                  onTap: () {
                    _bioController.text = bioText;
                    setState(() => _editingBio = true);
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.pencil, size: 13, color: c.brandText),
                        const SizedBox(width: 4),
                        Text(
                          s.edit,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.brandText,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (_editingBio && widget.isOwnProfile) ...[
            TextField(
              controller: _bioController,
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              maxLength: 240,
              style: BriskType.bodyCompact(
                isPersian: isRtl,
                color: c.textPrimary,
              ),
              decoration: _editorFieldDecoration(
                c,
                isRtl
                    ? 'چند جمله کوتاه درباره خودتان بنویسید…'
                    : 'Add a short bio…',
                isRtl,
                padding: const EdgeInsets.all(10),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                BriskButton(
                  label: s.cancel,
                  variant: BriskButtonVariant.ghost,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: () {
                    _bioController.text = bioText;
                    setState(() => _editingBio = false);
                  },
                ),
                const SizedBox(width: 6),
                BriskButton(
                  label: isRtl ? 'ذخیره' : 'Save',
                  variant: BriskButtonVariant.primary,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: () {
                    widget.onBioSaved?.call(_bioController.text.trim());
                    setState(() => _editingBio = false);
                  },
                ),
              ],
            ),
          ] else
            SelectableText(
              bioText.isNotEmpty
                  ? bioText
                  : (isRtl
                      ? 'برای افزودن بیوگرافی روی ویرایش بزنید…'
                      : 'Add a short bio about yourself…'),
              textDirection: BidiDetector.detect(
                bioText.isNotEmpty ? bioText : (isRtl ? 'ف' : 'A'),
                fallback: s.direction,
              ),
              style: BriskType.bodyCompact(
                isPersian: bioText.isNotEmpty
                    ? BidiDetector.containsRtl(bioText)
                    : isRtl,
                color: bioText.isNotEmpty ? c.textPrimary : c.textMuted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActivitySection(
    BriskColors c,
    AppStrings s,
    UserPresenceInfo? presence,
  ) {
    final isRtl = s.isRtl;
    if (_editingActivity && widget.isOwnProfile) {
      final presets = <ActivityKind>[
        ActivityKind.videoCall,
        ActivityKind.voiceCall,
        ActivityKind.screenSharing,
        ActivityKind.playing,
        ActivityKind.listening,
        ActivityKind.coding,
        ActivityKind.custom,
        ActivityKind.none,
      ];
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: BriskRadius.md,
          border: Border.all(color: c.borderSubtle, width: 1.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isRtl ? 'تنظیم فعالیت فعلی' : 'Set current activity',
              style: BriskType.micro(
                isPersian: isRtl,
                color: c.textMuted,
                weight: FontWeight.w600,
                tabular: false,
              ),
            ),
            const SizedBox(height: BriskSpacing.sp8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final kind in presets)
                  InkWell(
                    borderRadius: BriskRadius.full,
                    onTap: () => setState(() {
                      _selectedActivityKind = kind;
                      if (kind == ActivityKind.none) {
                        _activityTitleController.clear();
                        _activityDetailController.clear();
                      }
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _selectedActivityKind == kind
                            ? c.surfaceSelected
                            : c.surface2,
                        borderRadius: BriskRadius.full,
                        border: Border.all(
                          color: _selectedActivityKind == kind
                              ? c.borderSelected
                              : c.borderSubtle,
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            kind == ActivityKind.none
                                ? LucideIcons.x
                                : activityKindIcon(kind),
                            size: 13.5,
                            color: _selectedActivityKind == kind
                                ? (kind == ActivityKind.none
                                    ? c.textMuted
                                    : activityKindColor(kind))
                                : c.textMuted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            activityKindLabel(kind, isRtl: isRtl),
                            style: BriskType.micro(
                              isPersian: isRtl,
                              color: _selectedActivityKind == kind
                                  ? c.textPrimary
                                  : c.textSecondary,
                              weight: FontWeight.w600,
                              tabular: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (_selectedActivityKind != ActivityKind.none) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _activityTitleController,
                style: BriskType.bodyCompact(
                  isPersian: isRtl,
                  color: c.textPrimary,
                ),
                decoration: _editorFieldDecoration(
                  c,
                  switch (_selectedActivityKind) {
                    ActivityKind.playing =>
                      isRtl ? 'نام بازی…' : 'Game name…',
                    ActivityKind.listening =>
                      isRtl ? 'آهنگ یا پادکست…' : 'Track or playlist…',
                    ActivityKind.videoCall || ActivityKind.voiceCall =>
                      isRtl ? 'نام اتاق تماس…' : 'Call room (optional)…',
                    ActivityKind.coding =>
                      isRtl ? 'نام پروژه…' : 'Project name (optional)…',
                    _ => isRtl ? 'عنوان فعالیت…' : 'Activity title…',
                  },
                  isRtl,
                ),
              ),
              const SizedBox(height: BriskSpacing.sp8),
              TextField(
                controller: _activityDetailController,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: c.textPrimary,
                ),
                decoration: _editorFieldDecoration(
                  c,
                  isRtl ? 'جزئیات (اختیاری)' : 'Details (optional)',
                  isRtl,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                BriskButton(
                  label: s.cancel,
                  variant: BriskButtonVariant.ghost,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: () {
                    _selectedActivityKind =
                        presence?.activityKind ?? ActivityKind.none;
                    _activityTitleController.text =
                        presence?.activityTitle ?? '';
                    _activityDetailController.text =
                        presence?.activityDetail ?? '';
                    setState(() => _editingActivity = false);
                  },
                ),
                const SizedBox(width: 6),
                BriskButton(
                  label: isRtl ? 'ذخیره' : 'Save',
                  variant: BriskButtonVariant.primary,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: () {
                    widget.onActivitySaved?.call(
                      _selectedActivityKind,
                      _selectedActivityKind == ActivityKind.none
                          ? ''
                          : _activityTitleController.text.trim(),
                      _selectedActivityKind == ActivityKind.none
                          ? ''
                          : _activityDetailController.text.trim(),
                    );
                    setState(() => _editingActivity = false);
                  },
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (presence != null && presence.hasActivity) {
      return ProfileActivityCard(
        presence: presence,
        isRtl: isRtl,
        trailing: widget.isOwnProfile
            ? BriskIconButton(
                tooltip: s.edit,
                size: 32,
                iconSize: 15,
                color: c.textMuted,
                icon: const Icon(LucideIcons.pencil),
                onPressed: () {
                  _selectedActivityKind = presence.activityKind;
                  _activityTitleController.text = presence.activityTitle;
                  _activityDetailController.text = presence.activityDetail;
                  setState(() => _editingActivity = true);
                },
              )
            : null,
      );
    }

    return InkWell(
      borderRadius: BriskRadius.md,
      onTap: () => setState(() => _editingActivity = true),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: BriskRadius.md,
          border: Border.all(color: c.borderSubtle, width: 1.0),
        ),
        child: Row(
          children: [
            Icon(LucideIcons.zap, size: 17, color: c.brandText),
            const SizedBox(width: BriskSpacing.sp8),
            Expanded(
              child: Text(
                isRtl
                    ? 'تنظیم فعالیت فعلی (تماس، بازی، موسیقی…)'
                    : 'Set current activity (call, playing, listening…)',
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: c.textSecondary,
                ),
              ),
            ),
            Icon(LucideIcons.plus, size: 17, color: c.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar(BriskColors c, AppStrings s, List<_TabSpec> tabs) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle, width: 1.0)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final spec in tabs)
              _ProfileTabButton(
                label: spec.label,
                count: spec.count,
                isPersian: s.isRtl,
                active: _tab == spec.tab,
                onTap: () => setState(() => _tab = spec.tab),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildActiveTabSlivers({
    required BriskColors c,
    required AppStrings s,
    required RoomSummary room,
    required double sidePad,
    required List<ChatMessage> mediaMsgs,
    required List<ChatMessage> fileMsgs,
    required List<_ExtractedLink> links,
  }) {
    return switch (_tab) {
      _ProfileTab.members => _buildMembersSlivers(c, s, sidePad),
      _ProfileTab.media => _buildMediaSlivers(c, s, sidePad, mediaMsgs),
      _ProfileTab.files => _buildFilesSlivers(c, s, sidePad, fileMsgs),
      _ProfileTab.links => _buildLinksSlivers(c, s, sidePad, links),
      _ProfileTab.security => _buildSecuritySlivers(c, s, room, sidePad),
    };
  }

  List<Widget> _buildMembersSlivers(
    BriskColors c,
    AppStrings s,
    double sidePad,
  ) {
    if (widget.members.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: LucideIcons.users,
              message: s.members,
              isPersian: s.isRtl,
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 0),
        sliver: SliverList.separated(
          itemCount: widget.members.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final m = widget.members[i];
            final memberPresence = widget.memberPresences[m.userId];
            final isOnline = memberPresence?.isOnline == true;
            final activitySub = memberPresence != null
                ? formatActivitySubtitle(memberPresence, isRtl: s.isRtl)
                : null;
            final statusText = memberPresence != null && memberPresence.hasStatus
                ? '${memberPresence.statusEmoji} ${memberPresence.statusText}'
                    .trim()
                : null;
            final subLine = activitySub ?? statusText;
            return Material(
              color: c.surface1,
              borderRadius: BriskRadius.md,
              child: InkWell(
                borderRadius: BriskRadius.md,
                onTap: widget.onMemberTap != null
                    ? () => widget.onMemberTap!(m.userId)
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: BriskSpacing.sp12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: c.borderSubtle, width: 1.0),
                  ),
                  child: Row(
                    children: [
                      BriskAvatar(
                        initials: BriskAvatarHelper.initialsFor(m.displayName),
                        color: BriskAvatarHelper.toneFor(m.userId, c),
                        size: 38,
                        fontSize: 13.5,
                        imageKey: m.avatarUrl,
                        imageLoader:
                            m.avatarUrl != null && widget.avatarLoader != null
                                ? () => widget.avatarLoader!(m.avatarUrl!)
                                : null,
                        isOnline: isOnline,
                        statusDotColor: c.statusOnline,
                        statusRingColor: c.surface1,
                      ),
                      const SizedBox(width: BriskSpacing.sp12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: BriskEmojiText(
                                    m.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BriskType.bodyCompact(
                                      isPersian:
                                          BidiDetector.containsRtl(m.displayName),
                                      color: c.textPrimary,
                                      weight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (isOnline) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 6.5,
                                    height: 6.5,
                                    decoration: BoxDecoration(
                                      color: c.statusOnline,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subLine ?? m.userId,
                              textDirection:
                                  subLine == null ? TextDirection.ltr : null,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.caption(
                                isPersian: subLine != null &&
                                    BidiDetector.containsRtl(subLine),
                                color: activitySub != null
                                    ? activityKindColor(
                                        memberPresence!.activityKind,
                                      )
                                    : c.textMuted,
                                weight: activitySub != null
                                    ? FontWeight.w500
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (m.role != 'Member')
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.brandSubtle,
                            borderRadius: BriskRadius.sm,
                          ),
                          child: Text(
                            m.role,
                            style: BriskType.micro(
                              color: c.brandText,
                              weight: FontWeight.w600,
                              tabular: false,
                            ),
                          ),
                        ),
                      if (widget.onMemberTap != null) ...[
                        const SizedBox(width: 4),
                        Icon(
                          LucideIcons.chevronRightDir,
                          size: 16,
                          color: c.textMuted,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _buildMediaSlivers(
    BriskColors c,
    AppStrings s,
    double sidePad,
    List<ChatMessage> mediaMsgs,
  ) {
    if (mediaMsgs.isEmpty || widget.mediaLoader == null) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: LucideIcons.images,
              message: s.noSharedMedia,
              isPersian: s.isRtl,
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 0),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
          ),
          delegate: SliverChildBuilderDelegate(
            (_, i) {
              final msg = mediaMsgs[i];
              final dateStr = BriskDateFormatter.formatChatListTime(
                msg.timestampMs,
                isPersian: s.isRtl,
              );
              return _MediaThumbTile(
                mediaSourceJson: msg.mediaSourceJson!,
                mediaLoader: widget.mediaLoader!,
                title: msg.senderName,
                subtitle: dateStr,
                onOpenGallery: () => showMediaGalleryLightbox(
                  context: context,
                  initialIndex: i,
                  items: [
                    for (final m in mediaMsgs)
                      MediaLightboxItem(
                        loader: () => widget.mediaLoader!(m.mediaSourceJson!),
                        title: m.senderName,
                        subtitle: BriskDateFormatter.formatChatListTime(
                          m.timestampMs,
                          isPersian: s.isRtl,
                        ),
                        filename: m.mediaFilename,
                        caption: (m.body.trim().isNotEmpty &&
                                m.body.trim().toLowerCase() !=
                                    (m.mediaFilename ?? '')
                                        .trim()
                                        .toLowerCase())
                            ? m.body.trim()
                            : null,
                      ),
                  ],
                ),
              );
            },
            childCount: mediaMsgs.length,
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildFilesSlivers(
    BriskColors c,
    AppStrings s,
    double sidePad,
    List<ChatMessage> fileMsgs,
  ) {
    if (fileMsgs.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: LucideIcons.folderOpen,
              message: s.noSharedFiles,
              isPersian: s.isRtl,
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 0),
        sliver: SliverList.separated(
          itemCount: fileMsgs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final m = fileMsgs[i];
            final (icon, iconColor) = switch (m.mediaKind) {
              'video' => (LucideIcons.video, c.glacierAccent),
              'audio' => (LucideIcons.audioLines, c.statusOnline),
              _ => (LucideIcons.fileText, c.brandText),
            };
            final title =
                (m.mediaFilename != null && m.mediaFilename!.isNotEmpty)
                    ? m.mediaFilename!
                    : m.body;
            final dateStr = BriskDateFormatter.formatChatListTime(
              m.timestampMs,
              isPersian: s.isRtl,
            );
            return Container(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: c.surface1,
                borderRadius: BriskRadius.md,
                border: Border.all(color: c.borderSubtle, width: 1.0),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BriskRadius.sm,
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, size: 19, color: iconColor),
                  ),
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.bodyCompact(
                            isPersian: BidiDetector.containsRtl(title),
                            color: c.textPrimary,
                            weight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${m.senderName} · $dateStr',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: s.isRtl,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (m.mediaSourceJson != null &&
                      widget.mediaLoader != null) ...[
                    BriskIconButton(
                      tooltip:
                          s.isRtl ? 'ذخیره در دانلودها' : 'Save to Downloads',
                      size: 36,
                      iconSize: 17,
                      color: c.brandText,
                      icon: const Icon(LucideIcons.download),
                      onPressed: () async {
                        final bytes =
                            await widget.mediaLoader!(m.mediaSourceJson!);
                        if (bytes == null || !mounted) return;
                        await MediaSaveService.saveToDownloads(
                          context,
                          bytes: bytes,
                          filename: m.mediaFilename,
                          isRtl: s.isRtl,
                        );
                      },
                    ),
                    BriskIconButton(
                      tooltip: s.isRtl ? 'ذخیره در مسیر دلخواه…' : 'Save As…',
                      size: 36,
                      iconSize: 16,
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.folderDown),
                      onPressed: () async {
                        final bytes =
                            await widget.mediaLoader!(m.mediaSourceJson!);
                        if (bytes == null || !mounted) return;
                        await MediaSaveService.saveAs(
                          context,
                          bytes: bytes,
                          filename: m.mediaFilename,
                          isRtl: s.isRtl,
                        );
                      },
                    ),
                  ],
                  BriskIconButton(
                    tooltip: s.copy,
                    size: 36,
                    iconSize: 16,
                    color: c.textMuted,
                    icon: const Icon(LucideIcons.copy),
                    onPressed: () => _copyToClipboard(title),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _buildLinksSlivers(
    BriskColors c,
    AppStrings s,
    double sidePad,
    List<_ExtractedLink> links,
  ) {
    if (links.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: LucideIcons.link2Off,
              message: s.noSharedLinks,
              isPersian: s.isRtl,
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 16, sidePad, 0),
        sliver: SliverList.separated(
          itemCount: links.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final link = links[i];
            return Material(
              color: c.surface1,
              borderRadius: BriskRadius.md,
              child: InkWell(
                borderRadius: BriskRadius.md,
                onTap: () => _copyToClipboard(link.url, feedback: s.linkCopied),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: BriskSpacing.sp12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: c.borderSubtle, width: 1.0),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: c.brandSubtle,
                          borderRadius: BriskRadius.sm,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          LucideIcons.link2,
                          size: 18,
                          color: c.brandText,
                        ),
                      ),
                      const SizedBox(width: BriskSpacing.sp12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              link.host,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.bodyCompact(
                                color: c.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              link.url,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.caption(color: c.textMuted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: BriskSpacing.sp8),
                      Icon(LucideIcons.copy, size: 16, color: c.textMuted),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _buildSecuritySlivers(
    BriskColors c,
    AppStrings s,
    RoomSummary room,
    double sidePad,
  ) {
    final enc = widget.encryptionStatus;
    final isRtl = s.isRtl;
    final encState = room.encryptionState;
    final isEncrypted = encState == RoomEncryptionState.encrypted;
    final isNotEncrypted = encState == RoomEncryptionState.notEncrypted;

    final encTitle = isEncrypted
        ? s.encrypted
        : (isNotEncrypted
            ? (isRtl ? 'رمزنگاری نشده' : 'Not encrypted')
            : (isRtl ? 'وضعیت رمزنگاری نامشخص' : 'Encryption unverified'));

    final encDesc = isEncrypted
        ? (isRtl
            ? 'پیام‌های این گفتگو روی دستگاه شما رمزنگاری می‌شوند.'
            : 'Messages in this room are encrypted on your device.')
        : (isNotEncrypted
            ? (isRtl
                ? 'این گفتگو بدون رمزنگاری سرتاسری است.'
                : 'End-to-end encryption is not enabled for this room.')
            : (isRtl
                ? 'وضعیت رمزنگاری این گفتگو هنوز تایید نشده است.'
                : 'Encryption status for this room has not been confirmed yet.'));

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 18, sidePad, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Honest E2EE / Unencrypted / Unknown status banner
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isEncrypted ? c.surface1 : c.statusWarningSubtle,
                  borderRadius: BriskRadius.md,
                  border: Border.all(
                    color: isEncrypted ? c.borderSubtle : c.statusWarningBorder,
                    width: 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: isEncrypted
                            ? c.glacierSubtle
                            : c.statusWarningSubtle,
                        borderRadius: BriskRadius.sm,
                        border: isEncrypted
                            ? null
                            : Border.all(
                                color: c.statusWarningBorder,
                                width: 1.0,
                              ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        isEncrypted
                            ? LucideIcons.shieldCheck
                            : (isNotEncrypted
                                ? LucideIcons.shieldOff
                                : LucideIcons.shieldAlert),
                        size: 18,
                        color: isEncrypted ? c.glacierAccent : c.statusWarning,
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            encTitle,
                            style: BriskType.bodyCompact(
                              isPersian: isRtl,
                              color: isEncrypted
                                  ? c.textPrimary
                                  : c.statusWarning,
                              weight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            encDesc,
                            style: BriskType.caption(
                              isPersian: isRtl,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: BriskSpacing.sp12),

              // Room identifiers card
              Container(
                decoration: BoxDecoration(
                  color: c.surface1,
                  borderRadius: BriskRadius.md,
                  border: Border.all(color: c.borderSubtle, width: 1.0),
                ),
                child: Column(
                  children: [
                    _SecurityRow(
                      icon: LucideIcons.hash,
                      label: s.roomId,
                      value: room.id,
                      isPersian: isRtl,
                      monospace: true,
                      trailing: BriskIconButton(
                        tooltip: s.copy,
                        size: 36,
                        iconSize: 16,
                        color: c.textMuted,
                        icon: const Icon(LucideIcons.copy),
                        onPressed: () => _copyToClipboard(room.id),
                      ),
                    ),
                    if (room.canonicalAlias != null &&
                        room.canonicalAlias!.isNotEmpty) ...[
                      Divider(height: 1, indent: 46, color: c.borderSubtle),
                      _SecurityRow(
                        icon: LucideIcons.atSign,
                        label: isRtl ? 'آدرس اتاق' : 'Canonical alias',
                        value: room.canonicalAlias!,
                        isPersian: isRtl,
                        monospace: true,
                        trailing: BriskIconButton(
                          tooltip: s.copy,
                          size: 36,
                          iconSize: 16,
                          color: c.textMuted,
                          icon: const Icon(LucideIcons.copy),
                          onPressed: () =>
                              _copyToClipboard(room.canonicalAlias!),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (enc != null) ...[
                const SizedBox(height: BriskSpacing.sp16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    s.security,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: c.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: BriskSpacing.sp8),
                Container(
                  decoration: BoxDecoration(
                    color: c.surface1,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: c.borderSubtle, width: 1.0),
                  ),
                  child: Column(
                    children: [
                      _SecurityRow(
                        icon: LucideIcons.monitorSmartphone,
                        label: isRtl ? 'شناسه دستگاه' : 'Device ID',
                        value: enc.deviceId,
                        isPersian: isRtl,
                        monospace: true,
                        trailing: BriskIconButton(
                          tooltip: s.copy,
                          size: 36,
                          iconSize: 16,
                          color: c.textMuted,
                          icon: const Icon(LucideIcons.copy),
                          onPressed: () => _copyToClipboard(enc.deviceId),
                        ),
                      ),
                      Divider(height: 1, indent: 46, color: c.borderSubtle),
                      _SecurityRow(
                        icon: LucideIcons.keyRound,
                        label: isRtl ? 'بازیابی کلید' : 'Recovery',
                        value: _localizeCryptoState(enc.recoveryState, isRtl),
                        isPersian: isRtl,
                      ),
                      Divider(height: 1, indent: 46, color: c.borderSubtle),
                      _SecurityRow(
                        icon: LucideIcons.cloud,
                        label: isRtl ? 'پشتیبان‌گیری کلید' : 'Backup',
                        value: _localizeCryptoState(enc.backupState, isRtl),
                        isPersian: isRtl,
                      ),
                      Divider(height: 1, indent: 46, color: c.borderSubtle),
                      _SecurityRow(
                        icon: LucideIcons.shield,
                        label: isRtl ? 'امضای متقابل' : 'Cross-signing',
                        value: enc.isCrossSigningReady
                            ? (isRtl ? 'آماده' : 'Ready')
                            : (isRtl ? 'نیاز به تنظیم' : 'Needs setup'),
                        valueColor: enc.isCrossSigningReady
                            ? c.glacierAccent
                            : c.statusWarning,
                        isPersian: isRtl,
                      ),
                    ],
                  ),
                ),
              ],

              if (room.isAdminRoom) ...[
                const SizedBox(height: BriskSpacing.sp16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: c.statusWarningSubtle,
                    borderRadius: BriskRadius.md,
                    border: Border.all(
                      color: c.statusWarningBorder,
                      width: 1.0,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        LucideIcons.shield,
                        size: 18,
                        color: c.statusWarning,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isRtl
                              ? 'اتاق مدیریت سرور. دستورات مخرب پیش از ارسال نیاز به تایید دارند.'
                              : 'Server Admin Room. Destructive commands prompt for confirmation before sending.',
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }
}

class _TabSpec {
  const _TabSpec({
    required this.tab,
    required this.label,
    this.count,
  });

  final _ProfileTab tab;
  final String label;
  final int? count;
}

class _ExtractedLink {
  const _ExtractedLink({
    required this.url,
    required this.host,
    required this.senderName,
    required this.timestamp,
  });

  final String url;
  final String host;
  final String senderName;
  final DateTime timestamp;
}

class _HeaderBackButton extends StatelessWidget {
  const _HeaderBackButton({
    required this.label,
    required this.isRtl,
    required this.onTap,
  });

  final String label;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.chevronLeftDir,
              size: 18,
              color: c.brandText,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: BriskType.labelStrong(
                isPersian: isRtl,
                color: c.brandText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.isPersian,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final bool isPersian;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = active ? c.brandText : c.textPrimary;
    final bg = active ? c.surfaceSelected : c.surface1;
    final borderColor = active ? c.borderSelected : c.borderSubtle;

    return Material(
      color: bg,
      borderRadius: BriskRadius.full,
      child: InkWell(
        borderRadius: BriskRadius.full,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BriskRadius.full,
            border: Border.all(color: borderColor, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: BriskType.labelStrong(
                  isPersian: isPersian,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileTabButton extends StatelessWidget {
  const _ProfileTabButton({
    required this.label,
    required this.isPersian,
    required this.active,
    required this.onTap,
    this.count,
  });

  final String label;
  final int? count;
  final bool isPersian;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final countStr = count != null
        ? BriskDigits.localize('$count', isPersian: isPersian)
        : null;
    return InkWell(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.labelStrong(
                      isPersian: isPersian,
                      color: active ? c.textPrimary : c.textMuted,
                      weight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (countStr != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    countStr,
                    style: BriskType.micro(
                      isPersian: isPersian,
                      color: active ? c.brandText : c.textMuted,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: 2.5,
            decoration: BoxDecoration(
              color: active ? c.brandPrimary : Colors.transparent,
              borderRadius: BriskRadius.full,
            ),
          ),
        ],
      ),
    );
  }
}

class _SecurityRow extends StatelessWidget {
  const _SecurityRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.isPersian,
    this.monospace = false,
    this.valueColor,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool isPersian;
  final bool monospace;
  final Color? valueColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(icon, size: 17, color: c.textMuted),
          const SizedBox(width: BriskSpacing.sp12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: BriskType.micro(
                    isPersian: isPersian,
                    color: c.textMuted,
                    tabular: false,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  textDirection: monospace ? TextDirection.ltr : null,
                  style: monospace
                      ? BriskType.mono(
                          fontSize: 12,
                          color: valueColor ?? c.textPrimary,
                        )
                      : BriskType.bodyCompact(
                          isPersian: isPersian,
                          color: valueColor ?? c.textPrimary,
                          weight: FontWeight.w500,
                        ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _EmptySectionState extends StatelessWidget {
  const _EmptySectionState({
    required this.icon,
    required this.message,
    required this.isPersian,
  });

  final IconData icon;
  final String message;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 28, color: c.textMuted),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: BriskType.bodyCompact(
              isPersian: isPersian,
              color: c.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaThumbTile extends StatefulWidget {
  const _MediaThumbTile({
    required this.mediaSourceJson,
    required this.mediaLoader,
    this.title,
    this.subtitle,
    this.onOpenGallery,
  });

  final String mediaSourceJson;
  final Future<Uint8List?> Function(String) mediaLoader;
  final String? title;
  final String? subtitle;
  final VoidCallback? onOpenGallery;

  @override
  State<_MediaThumbTile> createState() => _MediaThumbTileState();
}

class _MediaThumbTileState extends State<_MediaThumbTile> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.mediaLoader(widget.mediaSourceJson);
  }

  @override
  void didUpdateWidget(covariant _MediaThumbTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaSourceJson != widget.mediaSourceJson ||
        oldWidget.mediaLoader != widget.mediaLoader) {
      _future = widget.mediaLoader(widget.mediaSourceJson);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return Container(
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BriskRadius.sm,
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            alignment: Alignment.center,
            child: snap.connectionState == ConnectionState.waiting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.textMuted,
                    ),
                  )
                : Icon(LucideIcons.imageOff, size: 18, color: c.textMuted),
          );
        }
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.onOpenGallery ??
                () => showMediaLightbox(
                      context: context,
                      bytes: bytes,
                      title: widget.title,
                      subtitle: widget.subtitle,
                    ),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BriskRadius.sm,
                border: Border.all(color: c.borderSubtle, width: 1.0),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
          ),
        );
      },
    );
  }
}
