import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../core/localization.dart';
import '../../core/theme.dart';
import '../../platform/media_save_service.dart';
import '../../services/models.dart';
import '../../services/presence_store.dart';
import 'brisk_icons.dart';
import 'media_lightbox.dart';
import 'user_profile_modal.dart';

enum _ProfileTab { members, media, files, links, security }

/// Full-width center-pane Profile / Room View for a contact, group, or admin room.
///
/// Keeps the right panel free for Emoji & Stickers while giving shared media,
/// files, links, members, and encryption details generous breathing room.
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
  final void Function(ActivityKind kind, String title, String detail)? onActivitySaved;
  final Map<String, UserPresenceInfo> memberPresences;
  final bool reserveTrafficLightSpace;

  @override
  State<PeerProfileView> createState() => _PeerProfileViewState();
}

class _PeerProfileViewState extends State<PeerProfileView> {
  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()\[\]]+');
  static final DateFormat _shortDateFmt = DateFormat('MMM d, y');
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

  Color _avatarBase(String id) {
    const palette = [
      Color(0xFF4F8FF7),
      Color(0xFF39A87B),
      Color(0xFFE08B3E),
      Color(0xFFD9647A),
      Color(0xFF816EE8),
      Color(0xFF3FA6B8),
      Color(0xFF2EA66B),
      Color(0xFFE06D53),
      Color(0xFF5B86E5),
      Color(0xFFC471ED),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, c) => (acc * 37 + c) & 0x7fffffff);
    return palette[hash % palette.length];
  }

  String _subtitleText(RoomSummary room, AppStrings s) {
    if (room.isDirect) {
      if (room.isEncrypted) {
        return s.isRtl
            ? 'گفتگوی خصوصی · رمزنگاری سرتاسری'
            : 'Private chat · End-to-end encrypted';
      }
      return s.isRtl ? 'گفتگوی خصوصی' : 'Private chat';
    }
    return '${room.memberCount} ${s.members}';
  }

  List<_ExtractedLink> _extractLinks(List<ChatMessage> messages) {
    final seen = <String>{};
    final results = <_ExtractedLink>[];
    for (final m in messages.reversed) {
      for (final match in _urlRegex.allMatches(m.body)) {
        var raw = match.group(0);
        if (raw == null) continue;
        while (raw!.isNotEmpty && _isTrailingPunctuation(raw.codeUnitAt(raw.length - 1))) {
          raw = raw.substring(0, raw.length - 1);
        }
        if (raw.isEmpty || !seen.add(raw)) continue;
        results.add(
          _ExtractedLink(
            url: raw,
            host: Uri.tryParse(raw)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? raw,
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
    final p = context.palette;
    final s = widget.strings;
    final room = widget.room;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141B22);
    final avatarColor = room.isAdminRoom ? const Color(0xFFE88D38) : _avatarBase(room.id);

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

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): widget.onBack,
      },
      child: Focus(
        autofocus: true,
        child: ColoredBox(
          color: p.chatBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(p, s, room, primaryText),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final sidePad = math.max(20.0, (constraints.maxWidth - _maxContentWidth) / 2);
                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
                          sliver: SliverToBoxAdapter(
                            child: _buildHero(p, s, room, avatarColor, primaryText),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(sidePad, 26, sidePad, 0),
                          sliver: SliverToBoxAdapter(
                            child: _buildTabBar(p, tabs, primaryText),
                          ),
                        ),
                        ..._buildActiveTabSlivers(
                          p: p,
                          s: s,
                          room: room,
                          sidePad: sidePad,
                          primaryText: primaryText,
                          isDark: isDark,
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
    );
  }

  Widget _buildHeader(BriskPalette p, AppStrings s, RoomSummary room, Color primaryText) {
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final topSafe = isMobile ? MediaQuery.paddingOf(context).top : 0.0;
    final extraTop = widget.reserveTrafficLightSpace ? 28.0 : 0.0;
    return Container(
      height: 58 + extraTop + topSafe,
      padding: EdgeInsets.fromLTRB(12, extraTop + topSafe, 12, 0),
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          _HeaderBackButton(
            label: s.back,
            isRtl: s.isRtl,
            accent: p.accent,
            onTap: widget.onBack,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              room.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: primaryText,
                letterSpacing: -0.1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (!isMobile)
            Tooltip(
              message: '${s.close} (Esc)',
              child: InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: widget.onBack,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: p.divider),
                  ),
                  child: Text(
                    'Esc',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: p.mutedText,
                      letterSpacing: 0.2,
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
    BriskPalette p,
    AppStrings s,
    RoomSummary room,
    Color avatarColor,
    Color primaryText,
  ) {
    final presence = widget.peerPresence;
    final showOnlineDot = presence?.isOnline == true &&
        (widget.isOwnProfile ||
            widget.lastSeenPrivacy != LastSeenPrivacy.nobody);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasBioSection =
        (presence?.hasBio == true) || widget.isOwnProfile;
    final hasActivitySection =
        (presence?.hasActivity == true) || widget.isOwnProfile;
    final hasStatusSection =
        (presence?.hasStatus == true) || widget.isOwnProfile;

    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: showOnlineDot
                      ? kBriskOnlineGreen.withValues(alpha: 0.55)
                      : p.divider,
                  width: 1.5,
                ),
              ),
              child: BriskAvatar(
                initials: room.initials,
                color: avatarColor,
                size: 92,
                fontSize: 30,
                imageKey: room.avatarUrl,
                imageLoader: room.avatarUrl != null && widget.avatarLoader != null
                    ? () => widget.avatarLoader!(room.avatarUrl!)
                    : null,
                child: room.isAdminRoom
                    ? const Icon(Icons.terminal_rounded, color: Colors.white, size: 40)
                    : null,
              ),
            ),
            if (showOnlineDot)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: kBriskOnlineGreen,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.chatBg, width: 3.5),
                  ),
                ),
              ),
            if (room.isEncrypted)
              Positioned(
                left: showOnlineDot ? 2 : null,
                right: showOnlineDot ? null : 2,
                bottom: 2,
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: p.headerBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.divider, width: 1.5),
                  ),
                  alignment: Alignment.center,
                  child: const BriskLockGlyph(size: 13, color: Color(0xFF3CCB7F)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                room.displayName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.35,
                  color: primaryText,
                  height: 1.2,
                ),
              ),
            ),
            if (room.isAdminRoom) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.orangeAccent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  s.adminBadge,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.orangeAccent,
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
              color: showOnlineDot
                  ? kBriskOnlineGreen.withValues(alpha: 0.14)
                  : p.surfaceElevated.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: showOnlineDot
                    ? kBriskOnlineGreen.withValues(alpha: 0.30)
                    : p.divider,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showOnlineDot) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: kBriskOnlineGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  formatLastSeen(
                    presence,
                    isRtl: s.isRtl,
                    privacy: widget.isOwnProfile
                        ? LastSeenPrivacy.everybody
                        : widget.lastSeenPrivacy,
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: showOnlineDot ? kBriskOnlineGreen : p.mutedText,
                  ),
                ),
                if (room.isEncrypted) ...[
                  const SizedBox(width: 7),
                  Text(
                    '·',
                    style: TextStyle(color: p.mutedText.withValues(alpha: 0.6)),
                  ),
                  const SizedBox(width: 5),
                  const BriskLockGlyph(size: 11, color: Color(0xFF3CCB7F)),
                ],
              ],
            ),
          ),
        ] else
          Text(
            _subtitleText(room, s),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: p.mutedText,
              fontWeight: FontWeight.w500,
            ),
          ),
        if (hasStatusSection) ...[
          const SizedBox(height: 10),
          if (_editingStatus && widget.isOwnProfile)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: _buildStatusEditor(p, s, primaryText, isDark),
            )
          else
            ProfileStatusPill(
              emoji: presence?.statusEmoji ?? '',
              text: presence?.statusText ?? '',
              placeholder: s.isRtl ? 'تنظیم وضعیت…' : 'Set status…',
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
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              room.topic!.trim(),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: p.mutedText,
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
                icon: Icons.call_outlined,
                label: s.call,
                onTap: widget.onVoiceCall!,
              ),
            if (widget.onVideoCall != null)
              _ActionPill(
                icon: Icons.videocam_outlined,
                label: s.videoCall,
                onTap: widget.onVideoCall!,
              ),
            _ActionPill(
              icon: widget.isMuted
                  ? Icons.notifications_off_rounded
                  : Icons.notifications_active_outlined,
              label: widget.isMuted ? s.unmute : s.mute,
              active: widget.isMuted,
              onTap: widget.onToggleMute,
            ),
            if (widget.onSearchTap != null)
              _ActionPill(
                icon: Icons.search_rounded,
                label: s.search,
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
                  _buildActivitySection(p, s, presence, primaryText, isDark),
                  if (hasBioSection) const SizedBox(height: 10),
                ],
                if (hasBioSection)
                  _buildBioSection(p, s, presence, primaryText, isDark),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStatusEditor(
    BriskPalette p,
    AppStrings s,
    Color primaryText,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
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
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _statusEmojiController.text = emoji),
                  child: Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _statusEmojiController.text.trim() == emoji
                          ? p.accent.withValues(alpha: 0.22)
                          : p.searchFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _statusEmojiController.text.trim() == emoji
                            ? p.accent.withValues(alpha: 0.55)
                            : Colors.transparent,
                      ),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 15)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 48,
                child: TextField(
                  controller: _statusEmojiController,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15),
                  decoration: InputDecoration(
                    hintText: '🙂',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _statusTextController,
                  autofocus: true,
                  style: TextStyle(fontSize: 13, color: primaryText),
                  onSubmitted: (_) => _saveStatus(),
                  decoration: InputDecoration(
                    hintText: s.isRtl ? 'وضعیت شما…' : 'What are you up to?',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () {
                  _statusEmojiController.clear();
                  _statusTextController.clear();
                  widget.onStatusSaved?.call('', '');
                  setState(() => _editingStatus = false);
                },
                child: Text(s.isRtl ? 'پاک کردن' : 'Clear'),
              ),
              TextButton(
                onPressed: () => setState(() => _editingStatus = false),
                child: Text(s.cancel),
              ),
              const SizedBox(width: 4),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                onPressed: _saveStatus,
                child: Text(s.isRtl ? 'ذخیره' : 'Save'),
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
    BriskPalette p,
    AppStrings s,
    UserPresenceInfo? presence,
    Color primaryText,
    bool isDark,
  ) {
    final bioText = presence?.bio.trim() ?? '';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 15, color: p.mutedText),
              const SizedBox(width: 6),
              Text(
                s.isRtl ? 'بیوگرافی' : 'BIO',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: s.isRtl ? 0 : 0.6,
                  color: p.mutedText,
                ),
              ),
              const Spacer(),
              if (widget.isOwnProfile && !_editingBio)
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    _bioController.text = bioText;
                    setState(() => _editingBio = true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.edit_rounded, size: 13, color: p.accent),
                        const SizedBox(width: 4),
                        Text(
                          s.edit,
                          style: TextStyle(
                            fontSize: 11.5,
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
          const SizedBox(height: 6),
          if (_editingBio && widget.isOwnProfile) ...[
            TextField(
              controller: _bioController,
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              maxLength: 240,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: primaryText),
              decoration: InputDecoration(
                hintText: s.isRtl
                    ? 'چند جمله کوتاه درباره خودتان بنویسید…'
                    : 'Add a short bio…',
                isDense: true,
                contentPadding: const EdgeInsets.all(10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    _bioController.text = bioText;
                    setState(() => _editingBio = false);
                  },
                  child: Text(s.cancel),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 32),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  onPressed: () {
                    widget.onBioSaved?.call(_bioController.text.trim());
                    setState(() => _editingBio = false);
                  },
                  child: Text(s.isRtl ? 'ذخیره' : 'Save'),
                ),
              ],
            ),
          ] else
            SelectableText(
              bioText.isNotEmpty
                  ? bioText
                  : (s.isRtl
                      ? 'برای افزودن بیوگرافی روی ویرایش بزنید…'
                      : 'Add a short bio about yourself…'),
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: bioText.isNotEmpty ? primaryText : p.mutedText,
                fontStyle: bioText.isEmpty ? FontStyle.italic : FontStyle.normal,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActivitySection(
    BriskPalette p,
    AppStrings s,
    UserPresenceInfo? presence,
    Color primaryText,
    bool isDark,
  ) {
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
          color: p.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.isRtl ? 'تنظیم فعالیت فعلی' : 'SET CURRENT ACTIVITY',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: s.isRtl ? 0 : 0.6,
                color: p.mutedText,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final kind in presets)
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => setState(() {
                      _selectedActivityKind = kind;
                      if (kind == ActivityKind.none) {
                        _activityTitleController.clear();
                        _activityDetailController.clear();
                      }
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _selectedActivityKind == kind
                            ? (kind == ActivityKind.none
                                    ? p.mutedText
                                    : activityKindColor(kind))
                                .withValues(alpha: 0.20)
                            : p.searchFill,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _selectedActivityKind == kind
                              ? (kind == ActivityKind.none
                                      ? p.mutedText
                                      : activityKindColor(kind))
                                  .withValues(alpha: 0.55)
                              : p.divider,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            kind == ActivityKind.none
                                ? Icons.close_rounded
                                : activityKindIcon(kind),
                            size: 13.5,
                            color: _selectedActivityKind == kind
                                ? (kind == ActivityKind.none
                                    ? p.mutedText
                                    : activityKindColor(kind))
                                : p.mutedText,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            activityKindLabel(kind, isRtl: s.isRtl),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _selectedActivityKind == kind
                                  ? (kind == ActivityKind.none
                                      ? primaryText
                                      : activityKindColor(kind))
                                  : p.mutedText,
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
                style: TextStyle(fontSize: 13, color: primaryText),
                decoration: InputDecoration(
                  hintText: switch (_selectedActivityKind) {
                    ActivityKind.playing => s.isRtl ? 'نام بازی…' : 'Game name…',
                    ActivityKind.listening =>
                      s.isRtl ? 'آهنگ یا پادکست…' : 'Track or playlist…',
                    ActivityKind.videoCall || ActivityKind.voiceCall =>
                      s.isRtl ? 'نام اتاق تماس…' : 'Call room (optional)…',
                    ActivityKind.coding =>
                      s.isRtl ? 'نام پروژه…' : 'Project name (optional)…',
                    _ => s.isRtl ? 'عنوان فعالیت…' : 'Activity title…',
                  },
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _activityDetailController,
                style: TextStyle(fontSize: 12.5, color: primaryText),
                decoration: InputDecoration(
                  hintText: s.isRtl ? 'جزئیات (اختیاری)' : 'Details (optional)',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    _selectedActivityKind =
                        presence?.activityKind ?? ActivityKind.none;
                    _activityTitleController.text = presence?.activityTitle ?? '';
                    _activityDetailController.text =
                        presence?.activityDetail ?? '';
                    setState(() => _editingActivity = false);
                  },
                  child: Text(s.cancel),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 32),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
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
                  child: Text(s.isRtl ? 'ذخیره' : 'Save'),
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
        isRtl: s.isRtl,
        trailing: widget.isOwnProfile
            ? IconButton(
                tooltip: s.edit,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.edit_rounded, size: 16, color: p.mutedText),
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

    // Own profile with no active activity: show compact invite button.
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _editingActivity = true),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: p.surfaceElevated.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.divider),
        ),
        child: Row(
          children: [
            Icon(Icons.bolt_rounded, size: 18, color: p.accent),
            const SizedBox(width: 8),
            Text(
              s.isRtl ? 'تنظیم فعالیت فعلی (تماس، بازی، موسیقی…)' : 'Set current activity (call, playing, listening…)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: p.mutedText,
              ),
            ),
            const Spacer(),
            Icon(Icons.add_rounded, size: 18, color: p.mutedText),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar(BriskPalette p, List<_TabSpec> tabs, Color primaryText) {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          for (final spec in tabs)
            Expanded(
              child: _ProfileTabButton(
                label: spec.label,
                count: spec.count,
                active: _tab == spec.tab,
                accent: p.accent,
                inactiveColor: p.mutedText,
                activeTextColor: primaryText,
                onTap: () => setState(() => _tab = spec.tab),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildActiveTabSlivers({
    required BriskPalette p,
    required AppStrings s,
    required RoomSummary room,
    required double sidePad,
    required Color primaryText,
    required bool isDark,
    required List<ChatMessage> mediaMsgs,
    required List<ChatMessage> fileMsgs,
    required List<_ExtractedLink> links,
  }) {
    return switch (_tab) {
      _ProfileTab.members => _buildMembersSlivers(p, s, sidePad, primaryText),
      _ProfileTab.media => _buildMediaSlivers(p, s, sidePad, mediaMsgs),
      _ProfileTab.files => _buildFilesSlivers(p, s, sidePad, primaryText, fileMsgs),
      _ProfileTab.links => _buildLinksSlivers(p, s, sidePad, primaryText, links),
      _ProfileTab.security => _buildSecuritySlivers(p, s, room, sidePad, primaryText, isDark),
    };
  }

  List<Widget> _buildMembersSlivers(
    BriskPalette p,
    AppStrings s,
    double sidePad,
    Color primaryText,
  ) {
    if (widget.members.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: Icons.group_outlined,
              message: s.members,
              palette: p,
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
                ? '${memberPresence.statusEmoji} ${memberPresence.statusText}'.trim()
                : null;
            final subLine = activitySub ?? statusText;
            final initial = m.displayName.trim().isNotEmpty
                ? String.fromCharCode(m.displayName.trim().runes.first).toUpperCase()
                : '?';
            return Material(
              color: p.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: widget.onMemberTap != null
                    ? () => widget.onMemberTap!(m.userId)
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    children: [
                      BriskAvatar(
                        initials: initial,
                        color: _avatarBase(m.userId),
                        size: 38,
                        fontSize: 13.5,
                        imageKey: m.avatarUrl,
                        imageLoader: m.avatarUrl != null && widget.avatarLoader != null
                            ? () => widget.avatarLoader!(m.avatarUrl!)
                            : null,
                        showStatusDot: isOnline,
                        statusDotColor: kBriskOnlineGreen,
                        statusRingColor: p.surfaceElevated,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    m.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: primaryText,
                                    ),
                                  ),
                                ),
                                if (isOnline) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 6.5,
                                    height: 6.5,
                                    decoration: const BoxDecoration(
                                      color: kBriskOnlineGreen,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subLine ?? m.userId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: activitySub != null
                                    ? activityKindColor(memberPresence!.activityKind)
                                    : p.mutedText,
                                fontWeight: activitySub != null
                                    ? FontWeight.w500
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (m.role != 'Member')
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            m.role,
                            style: TextStyle(
                              fontSize: 11,
                              color: p.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (widget.onMemberTap != null) ...[
                        const SizedBox(width: 4),
                        Icon(
                          s.isRtl
                              ? Icons.chevron_left_rounded
                              : Icons.chevron_right_rounded,
                          size: 18,
                          color: p.mutedText.withValues(alpha: 0.7),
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
    BriskPalette p,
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
              icon: Icons.photo_library_outlined,
              message: s.noSharedMedia,
              palette: p,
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
              return _MediaThumbTile(
                mediaSourceJson: msg.mediaSourceJson!,
                mediaLoader: widget.mediaLoader!,
                title: msg.senderName,
                subtitle: _shortDateFmt.format(msg.timestamp),
                onOpenGallery: () => showMediaGalleryLightbox(
                  context: context,
                  initialIndex: i,
                  items: [
                    for (final m in mediaMsgs)
                      MediaLightboxItem(
                        loader: () => widget.mediaLoader!(m.mediaSourceJson!),
                        title: m.senderName,
                        subtitle: _shortDateFmt.format(m.timestamp),
                        filename: m.mediaFilename,
                        caption: (m.body.trim().isNotEmpty &&
                                m.body.trim().toLowerCase() !=
                                    (m.mediaFilename ?? '').trim().toLowerCase())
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
    BriskPalette p,
    AppStrings s,
    double sidePad,
    Color primaryText,
    List<ChatMessage> fileMsgs,
  ) {
    if (fileMsgs.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: Icons.folder_open_rounded,
              message: s.noSharedFiles,
              palette: p,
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
            final (icon, badgeColor) = switch (m.mediaKind) {
              'video' => (Icons.videocam_rounded, const Color(0xFF6B7FF2)),
              'audio' => (Icons.graphic_eq_rounded, const Color(0xFF2EA67D)),
              _ => (Icons.insert_drive_file_rounded, p.accent),
            };
            final title = (m.mediaFilename != null && m.mediaFilename!.isNotEmpty)
                ? m.mediaFilename!
                : m.body;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: p.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.divider),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 20, color: badgeColor),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${m.senderName} · ${_shortDateFmt.format(m.timestamp)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  if (m.mediaSourceJson != null && widget.mediaLoader != null) ...[
                    IconButton(
                      tooltip: s.isRtl ? 'ذخیره در Downloads' : 'Save to Downloads',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.download_rounded, size: 17, color: p.accent),
                      onPressed: () async {
                        final bytes = await widget.mediaLoader!(m.mediaSourceJson!);
                        if (bytes == null || !mounted) return;
                        await MediaSaveService.saveToDownloads(
                          context,
                          bytes: bytes,
                          filename: m.mediaFilename,
                          isRtl: s.isRtl,
                        );
                      },
                    ),
                    IconButton(
                      tooltip: s.isRtl ? 'ذخیره در مسیر دلخواه…' : 'Save As…',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.save_alt_rounded, size: 16, color: p.mutedText),
                      onPressed: () async {
                        final bytes = await widget.mediaLoader!(m.mediaSourceJson!);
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
                  IconButton(
                    tooltip: s.copy,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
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
    BriskPalette p,
    AppStrings s,
    double sidePad,
    Color primaryText,
    List<_ExtractedLink> links,
  ) {
    if (links.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 28, sidePad, 0),
          sliver: SliverToBoxAdapter(
            child: _EmptySectionState(
              icon: Icons.link_off_rounded,
              message: s.noSharedLinks,
              palette: p,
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
              color: p.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _copyToClipboard(link.url, feedback: s.linkCopied),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.divider),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.link_rounded, size: 19, color: p.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              link.host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: primaryText,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              link.url,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: p.mutedText),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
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
    BriskPalette p,
    AppStrings s,
    RoomSummary room,
    double sidePad,
    Color primaryText,
    bool isDark,
  ) {
    final enc = widget.encryptionStatus;
    final encryptedColor = room.isEncrypted ? const Color(0xFF3CCB7F) : p.mutedText;

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(sidePad, 18, sidePad, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // E2EE status banner
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: room.isEncrypted
                      ? const Color(0xFF3CCB7F).withValues(alpha: isDark ? 0.12 : 0.10)
                      : p.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: room.isEncrypted
                        ? const Color(0xFF3CCB7F).withValues(alpha: 0.34)
                        : p.divider,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: encryptedColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: room.isEncrypted
                          ? const BriskLockGlyph(size: 18, color: Color(0xFF3CCB7F))
                          : Icon(Icons.lock_open_rounded, size: 18, color: p.mutedText),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            room.isEncrypted ? s.encrypted : s.unencrypted,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: room.isEncrypted ? const Color(0xFF3CCB7F) : primaryText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            room.isEncrypted
                                ? (s.isRtl
                                    ? 'پیام‌های این گفتگو روی دستگاه شما رمزنگاری می‌شوند.'
                                    : 'Messages in this room are encrypted on your device.')
                                : (s.isRtl
                                    ? 'این گفتگو بدون رمزنگاری سرتاسری است.'
                                    : 'End-to-end encryption is not enabled for this room.'),
                            style: TextStyle(fontSize: 12, color: p.mutedText),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Room identifiers card
              Container(
                decoration: BoxDecoration(
                  color: p.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.divider),
                ),
                child: Column(
                  children: [
                    _SecurityRow(
                      icon: Icons.tag_rounded,
                      label: s.roomId,
                      value: room.id,
                      monospace: true,
                      primaryText: primaryText,
                      trailing: IconButton(
                        tooltip: s.copy,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
                        onPressed: () => _copyToClipboard(room.id),
                      ),
                    ),
                    if (room.canonicalAlias != null && room.canonicalAlias!.isNotEmpty) ...[
                      Divider(height: 1, indent: 46, color: p.divider),
                      _SecurityRow(
                        icon: Icons.alternate_email_rounded,
                        label: s.isRtl ? 'آدرس اتاق' : 'Canonical alias',
                        value: room.canonicalAlias!,
                        monospace: true,
                        primaryText: primaryText,
                        trailing: IconButton(
                          tooltip: s.copy,
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
                          onPressed: () => _copyToClipboard(room.canonicalAlias!),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (enc != null) ...[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    s.security,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.mutedText,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.divider),
                  ),
                  child: Column(
                    children: [
                      _SecurityRow(
                        icon: Icons.devices_rounded,
                        label: s.isRtl ? 'شناسه دستگاه' : 'Device ID',
                        value: enc.deviceId,
                        monospace: true,
                        primaryText: primaryText,
                        trailing: IconButton(
                          tooltip: s.copy,
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.copy_rounded, size: 16, color: p.mutedText),
                          onPressed: () => _copyToClipboard(enc.deviceId),
                        ),
                      ),
                      Divider(height: 1, indent: 46, color: p.divider),
                      _SecurityRow(
                        icon: Icons.vpn_key_outlined,
                        label: s.isRtl ? 'بازیابی کلید' : 'Recovery',
                        value: enc.recoveryState,
                        primaryText: primaryText,
                      ),
                      Divider(height: 1, indent: 46, color: p.divider),
                      _SecurityRow(
                        icon: Icons.cloud_done_outlined,
                        label: s.isRtl ? 'پشتیبان‌گیری کلید' : 'Backup',
                        value: enc.backupState,
                        primaryText: primaryText,
                      ),
                      Divider(height: 1, indent: 46, color: p.divider),
                      _SecurityRow(
                        icon: Icons.verified_user_outlined,
                        label: s.isRtl ? 'امضای متقابل' : 'Cross-signing',
                        value: enc.isCrossSigningReady ? 'Ready' : 'Pending',
                        valueColor: enc.isCrossSigningReady
                            ? const Color(0xFF3CCB7F)
                            : Colors.orangeAccent,
                        primaryText: primaryText,
                      ),
                    ],
                  ),
                ),
              ],

              if (room.isAdminRoom) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.orangeAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.orangeAccent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.shield_rounded, size: 18, color: Colors.orangeAccent),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Conduit Admin Room. Destructive commands prompt for confirmation before sending.',
                          style: TextStyle(fontSize: 12.5, height: 1.4),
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
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool isRtl;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isRtl ? Icons.arrow_forward_ios_rounded : Icons.arrow_back_ios_new_rounded,
              size: 15,
              color: accent,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: accent,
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
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = active ? p.accent : Theme.of(context).colorScheme.onSurface;
    final bg = active ? p.accent.withValues(alpha: 0.16) : p.surfaceElevated;
    final borderColor = active ? p.accent.withValues(alpha: 0.45) : p.divider;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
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
    required this.active,
    required this.accent,
    required this.inactiveColor,
    required this.activeTextColor,
    required this.onTap,
    this.count,
  });

  final String label;
  final int? count;
  final bool active;
  final Color accent;
  final Color inactiveColor;
  final Color activeTextColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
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
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? activeTextColor : inactiveColor,
                    ),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: active ? accent : inactiveColor.withValues(alpha: 0.78),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            height: 2.5,
            decoration: BoxDecoration(
              color: active ? accent : Colors.transparent,
              borderRadius: BorderRadius.circular(2),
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
    required this.primaryText,
    this.monospace = false,
    this.valueColor,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color primaryText;
  final bool monospace;
  final Color? valueColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(icon, size: 18, color: p.mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11.5, color: p.mutedText),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: TextStyle(
                    fontSize: monospace ? 12 : 13,
                    fontWeight: FontWeight.w500,
                    fontFamily: monospace ? 'SF Mono' : null,
                    fontFamilyFallback: monospace ? const ['Menlo', 'monospace'] : null,
                    color: valueColor ?? primaryText,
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
    required this.palette,
  });

  final IconData icon;
  final String message;
  final BriskPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: palette.mutedText.withValues(alpha: 0.8)),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: palette.mutedText),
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
    final p = context.palette;
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return Container(
            decoration: BoxDecoration(
              color: p.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.divider),
            ),
            alignment: Alignment.center,
            child: snap.connectionState == ConnectionState.waiting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.mutedText.withValues(alpha: 0.6),
                    ),
                  )
                : Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: p.mutedText.withValues(alpha: 0.6),
                  ),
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
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.divider),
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
