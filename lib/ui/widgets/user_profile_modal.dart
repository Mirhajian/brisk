import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/localization.dart';
import '../../core/theme.dart';
import '../../services/presence_store.dart';
import 'brisk_icons.dart';

/// Standard macOS/iOS green online presence indicator color.
const Color kBriskOnlineGreen = Color(0xFF34C759);

/// Curated quick status emojis shown in the inline status editor.
const List<String> kBriskQuickStatusEmojis = [
  '🎧',
  '💻',
  '☕',
  '🚀',
  '🎯',
  '🌙',
  '✈️',
  '🔇',
];

/// Returns the accent color associated with an [ActivityKind].
Color activityKindColor(ActivityKind kind) {
  return switch (kind) {
    ActivityKind.videoCall => const Color(0xFF34C759),
    ActivityKind.voiceCall => const Color(0xFF30B0C7),
    ActivityKind.screenSharing => const Color(0xFF5E5CE6),
    ActivityKind.playing => const Color(0xFFBF5AF2),
    ActivityKind.listening => const Color(0xFFFF375F),
    ActivityKind.coding => const Color(0xFF0A84FF),
    ActivityKind.custom => const Color(0xFFFF9F0A),
    ActivityKind.none => const Color(0xFF8E8E93),
  };
}

/// Returns the icon associated with an [ActivityKind].
IconData activityKindIcon(ActivityKind kind) {
  return switch (kind) {
    ActivityKind.videoCall => Icons.videocam_rounded,
    ActivityKind.voiceCall => Icons.call_rounded,
    ActivityKind.screenSharing => Icons.screen_share_rounded,
    ActivityKind.playing => Icons.sports_esports_rounded,
    ActivityKind.listening => Icons.headphones_rounded,
    ActivityKind.coding => Icons.code_rounded,
    ActivityKind.custom => Icons.bolt_rounded,
    ActivityKind.none => Icons.auto_awesome_rounded,
  };
}

/// Returns a short localized preset label for an [ActivityKind].
String activityKindLabel(ActivityKind kind, {required bool isRtl}) {
  return switch (kind) {
    ActivityKind.videoCall => isRtl ? 'تماس تصویری' : 'In a video call',
    ActivityKind.voiceCall => isRtl ? 'تماس صوتی' : 'In a voice call',
    ActivityKind.screenSharing => isRtl ? 'اشتراک صفحه' : 'Screen sharing',
    ActivityKind.playing => isRtl ? 'در حال بازی' : 'Playing…',
    ActivityKind.listening => isRtl ? 'گوش دادن به…' : 'Listening to…',
    ActivityKind.coding => isRtl ? 'برنامه‌نویسی' : 'Coding',
    ActivityKind.custom => isRtl ? 'دلخواه…' : 'Custom…',
    ActivityKind.none => isRtl ? 'پاک کردن' : 'Clear',
  };
}

/// Deterministic avatar accent color for a user ID.
Color briskAvatarColorForUser(String id) {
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

/// Sleek capsule badge displaying a user's custom emoji + status text.
class ProfileStatusPill extends StatelessWidget {
  const ProfileStatusPill({
    super.key,
    required this.emoji,
    required this.text,
    this.onTap,
    this.placeholder,
  });

  final String emoji;
  final String text;
  final VoidCallback? onTap;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cleanEmoji = emoji.trim();
    final cleanText = text.trim();
    final isEmpty = cleanEmoji.isEmpty && cleanText.isEmpty;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141B22);

    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isEmpty
            ? p.surfaceElevated.withValues(alpha: 0.65)
            : p.accent.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isEmpty
              ? p.divider
              : p.accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isEmpty) ...[
            Icon(Icons.add_reaction_outlined, size: 14, color: p.mutedText),
            const SizedBox(width: 6),
            Text(
              placeholder ?? 'Set status',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: p.mutedText,
              ),
            ),
          ] else ...[
            if (cleanEmoji.isNotEmpty)
              Text(
                cleanEmoji,
                style: const TextStyle(fontSize: 13.5, height: 1.1),
              ),
            if (cleanEmoji.isNotEmpty && cleanText.isNotEmpty)
              const SizedBox(width: 6),
            if (cleanText.isNotEmpty)
              Flexible(
                child: Text(
                  cleanText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: primaryText,
                  ),
                ),
              ),
          ],
          if (onTap != null && !isEmpty) ...[
            const SizedBox(width: 6),
            Icon(Icons.edit_rounded, size: 12, color: p.mutedText),
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// Rich real-time activity card with vibrant icon badge, formatted subtitle,
/// optional detail line, and a live ticking elapsed timer badge.
class ProfileActivityCard extends StatefulWidget {
  const ProfileActivityCard({
    super.key,
    required this.presence,
    required this.isRtl,
    this.trailing,
    this.compact = false,
  });

  final UserPresenceInfo presence;
  final bool isRtl;
  final Widget? trailing;
  final bool compact;

  @override
  State<ProfileActivityCard> createState() => _ProfileActivityCardState();
}

class _ProfileActivityCardState extends State<ProfileActivityCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant ProfileActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presence.activityStartedAt !=
            widget.presence.activityStartedAt ||
        oldWidget.presence.activityKind != widget.presence.activityKind) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    final shouldTick = widget.presence.hasActivity &&
        widget.presence.activityStartedAt != null;
    if (shouldTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!shouldTick && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final info = widget.presence;
    if (!info.hasActivity) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141B22);
    final accent = activityKindColor(info.activityKind);
    final icon = activityKindIcon(info.activityKind);
    final subtitle = formatActivitySubtitle(info, isRtl: widget.isRtl) ??
        activityKindLabel(info.activityKind, isRtl: widget.isRtl);
    final elapsed = formatActivityElapsed(info.activityStartedAt);
    final detail = info.activityDetail.trim();
    final title = info.activityTitle.trim();

    final headline = title.isNotEmpty ? subtitle : activityKindLabel(info.activityKind, isRtl: widget.isRtl);
    final badgeSize = widget.compact ? 36.0 : 40.0;

    return Container(
      padding: EdgeInsets.all(widget.compact ? 10 : 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: badgeSize,
            height: badgeSize,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  accent,
                  Color.lerp(accent, Colors.black, 0.22)!,
                ],
              ),
              borderRadius: BorderRadius.circular(widget.compact ? 10 : 11),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.30),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: widget.compact ? 18 : 20, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      widget.isRtl ? 'فعالیت فعلی' : 'CURRENT ACTIVITY',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: widget.isRtl ? 0 : 0.6,
                        color: accent,
                      ),
                    ),
                    if (elapsed.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          elapsed,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  headline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.compact ? 12.5 : 13.5,
                    fontWeight: FontWeight.w600,
                    color: primaryText,
                    height: 1.25,
                  ),
                ),
                if (detail.isNotEmpty && !headline.contains(detail)) ...[
                  const SizedBox(height: 1.5),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.mutedText,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ?widget.trailing,
        ],
      ),
    );
  }
}

/// Opens a sleek frosted [UserProfileModal] dialog for any user avatar or mention.
Future<void> showUserProfileModal({
  required BuildContext context,
  required String userId,
  required String displayName,
  required AppStrings strings,
  String? avatarUrl,
  UserPresenceInfo? presence,
  LastSeenPrivacy lastSeenPrivacy = LastSeenPrivacy.everybody,
  bool isContact = true,
  bool isOwnProfile = false,
  String? role,
  Future<Uint8List?> Function(String mxcUrl)? avatarLoader,
  VoidCallback? onMessage,
  VoidCallback? onVoiceCall,
  VoidCallback? onVideoCall,
  ValueChanged<String>? onBioSaved,
  void Function(String emoji, String text)? onStatusSaved,
  void Function(ActivityKind kind, String title, String detail)? onActivitySaved,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: strings.close,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    transitionDuration: const Duration(milliseconds: 190),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Material(
                color: Colors.transparent,
                child: UserProfileModal(
                  userId: userId,
                  displayName: displayName,
                  strings: strings,
                  avatarUrl: avatarUrl,
                  presence: presence,
                  lastSeenPrivacy: lastSeenPrivacy,
                  isContact: isContact,
                  isOwnProfile: isOwnProfile,
                  role: role,
                  avatarLoader: avatarLoader,
                  onMessage: onMessage != null
                      ? () {
                          Navigator.of(dialogContext).pop();
                          onMessage();
                        }
                      : null,
                  onVoiceCall: onVoiceCall != null
                      ? () {
                          Navigator.of(dialogContext).pop();
                          onVoiceCall();
                        }
                      : null,
                  onVideoCall: onVideoCall != null
                      ? () {
                          Navigator.of(dialogContext).pop();
                          onVideoCall();
                        }
                      : null,
                  onBioSaved: onBioSaved,
                  onStatusSaved: onStatusSaved,
                  onActivitySaved: onActivitySaved,
                  onClose: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Compact frosted user profile card shown when clicking an avatar or `@mention`.
class UserProfileModal extends StatefulWidget {
  const UserProfileModal({
    super.key,
    required this.userId,
    required this.displayName,
    required this.strings,
    this.avatarUrl,
    this.presence,
    this.lastSeenPrivacy = LastSeenPrivacy.everybody,
    this.isContact = true,
    this.isOwnProfile = false,
    this.role,
    this.avatarLoader,
    this.onMessage,
    this.onVoiceCall,
    this.onVideoCall,
    this.onBioSaved,
    this.onStatusSaved,
    this.onActivitySaved,
    this.onClose,
  });

  final String userId;
  final String displayName;
  final AppStrings strings;
  final String? avatarUrl;
  final UserPresenceInfo? presence;
  final LastSeenPrivacy lastSeenPrivacy;
  final bool isContact;
  final bool isOwnProfile;
  final String? role;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;
  final VoidCallback? onMessage;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final ValueChanged<String>? onBioSaved;
  final void Function(String emoji, String text)? onStatusSaved;
  final void Function(ActivityKind kind, String title, String detail)? onActivitySaved;
  final VoidCallback? onClose;

  @override
  State<UserProfileModal> createState() => _UserProfileModalState();
}

class _UserProfileModalState extends State<UserProfileModal> {
  bool _editing = false;
  bool _copied = false;

  late UserPresenceInfo _effectivePresence;
  late TextEditingController _bioController;
  late TextEditingController _statusEmojiController;
  late TextEditingController _statusTextController;
  late TextEditingController _activityTitleController;
  late TextEditingController _activityDetailController;
  late ActivityKind _selectedActivityKind;

  @override
  void initState() {
    super.initState();
    _effectivePresence =
        widget.presence ?? UserPresenceInfo(userId: widget.userId);
    _bioController = TextEditingController(text: _effectivePresence.bio);
    _statusEmojiController =
        TextEditingController(text: _effectivePresence.statusEmoji);
    _statusTextController =
        TextEditingController(text: _effectivePresence.statusText);
    _selectedActivityKind = _effectivePresence.activityKind;
    _activityTitleController =
        TextEditingController(text: _effectivePresence.activityTitle);
    _activityDetailController =
        TextEditingController(text: _effectivePresence.activityDetail);
  }

  @override
  void didUpdateWidget(covariant UserProfileModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presence != widget.presence && widget.presence != null) {
      _effectivePresence = widget.presence!;
      if (!_editing) {
        _syncControllers();
      }
    }
  }

  void _syncControllers() {
    _bioController.text = _effectivePresence.bio;
    _statusEmojiController.text = _effectivePresence.statusEmoji;
    _statusTextController.text = _effectivePresence.statusText;
    _selectedActivityKind = _effectivePresence.activityKind;
    _activityTitleController.text = _effectivePresence.activityTitle;
    _activityDetailController.text = _effectivePresence.activityDetail;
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

  String _initials(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return '?';
    final parts = clean.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final a = String.fromCharCode(parts[0].runes.first);
      final b = String.fromCharCode(parts[1].runes.first);
      return '$a$b'.toUpperCase();
    }
    return String.fromCharCodes(clean.runes.take(2)).toUpperCase();
  }

  void _copyUserId() {
    Clipboard.setData(ClipboardData(text: widget.userId));
    setState(() => _copied = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(widget.strings.copied),
        duration: const Duration(milliseconds: 1200),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _saveEdits() {
    final bio = _bioController.text.trim();
    final emoji = _statusEmojiController.text.trim();
    final statusText = _statusTextController.text.trim();
    final actTitle = _activityTitleController.text.trim();
    final actDetail = _activityDetailController.text.trim();

    final prevKind = _effectivePresence.activityKind;
    final nextStartedAt = _selectedActivityKind == ActivityKind.none
        ? null
        : (prevKind == _selectedActivityKind
            ? (_effectivePresence.activityStartedAt ?? DateTime.now())
            : DateTime.now());

    setState(() {
      _effectivePresence = _effectivePresence.copyWith(
        bio: bio,
        statusEmoji: emoji,
        statusText: statusText,
        activityKind: _selectedActivityKind,
        activityTitle:
            _selectedActivityKind == ActivityKind.none ? '' : actTitle,
        activityDetail:
            _selectedActivityKind == ActivityKind.none ? '' : actDetail,
        activityStartedAt: nextStartedAt,
        clearActivityStartedAt: nextStartedAt == null,
      );
      _editing = false;
    });

    widget.onBioSaved?.call(bio);
    widget.onStatusSaved?.call(emoji, statusText);
    widget.onActivitySaved?.call(
      _selectedActivityKind,
      _selectedActivityKind == ActivityKind.none ? '' : actTitle,
      _selectedActivityKind == ActivityKind.none ? '' : actDetail,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.strings;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF141B22);
    final baseColor = briskAvatarColorForUser(widget.userId);
    final info = _effectivePresence;
    final isOnline = info.isOnline;
    final lastSeenLabel = formatLastSeen(
      info,
      isRtl: s.isRtl,
      privacy: widget.lastSeenPrivacy,
      isContact: widget.isContact,
    );
    final showOnlineTint = isOnline &&
        (widget.lastSeenPrivacy == LastSeenPrivacy.everybody ||
            (widget.lastSeenPrivacy == LastSeenPrivacy.contacts &&
                widget.isContact));

    final cardFill = isDark
        ? p.sidebarBg.withValues(alpha: 0.88)
        : Colors.white.withValues(alpha: 0.90);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        if (widget.onClose != null)
          const SingleActivator(LogicalKeyboardKey.escape): widget.onClose!,
      },
      child: Focus(
        autofocus: true,
        child: Directionality(
          textDirection: s.direction,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380, maxHeight: 680),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  decoration: BoxDecoration(
                    color: cardFill,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : Colors.black.withValues(alpha: 0.08),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                        blurRadius: 36,
                        offset: const Offset(0, 16),
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    child: Stack(
                      children: [
                        // Subtle top accent wash
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 112,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  baseColor.withValues(alpha: isDark ? 0.28 : 0.18),
                                  baseColor.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (widget.onClose != null)
                          PositionedDirectional(
                            top: 10,
                            end: 10,
                            child: IconButton(
                              tooltip: s.close,
                              visualDensity: VisualDensity.compact,
                              style: IconButton.styleFrom(
                                backgroundColor: isDark
                                    ? Colors.black.withValues(alpha: 0.22)
                                    : Colors.black.withValues(alpha: 0.05),
                              ),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: p.mutedText,
                              ),
                              onPressed: widget.onClose,
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 26, 20, 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Avatar + online dot
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: showOnlineTint
                                          ? kBriskOnlineGreen.withValues(alpha: 0.55)
                                          : p.divider,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: BriskAvatar(
                                    initials: _initials(widget.displayName),
                                    color: baseColor,
                                    size: 76,
                                    fontSize: 25,
                                    imageKey: widget.avatarUrl,
                                    imageLoader: widget.avatarUrl != null &&
                                            widget.avatarLoader != null
                                        ? () => widget.avatarLoader!(widget.avatarUrl!)
                                        : null,
                                    showStatusDot: showOnlineTint,
                                    statusDotColor: kBriskOnlineGreen,
                                    statusRingColor: isDark ? p.sidebarBg : Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              // Display name + role
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      widget.displayName,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.3,
                                        color: primaryText,
                                      ),
                                    ),
                                  ),
                                  if (widget.role != null &&
                                      widget.role!.isNotEmpty &&
                                      widget.role != 'Member') ...[
                                    const SizedBox(width: 7),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.accent.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        widget.role!,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 5),
                              // Copyable @username:domain
                              Center(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: _copyUserId,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            widget.userId,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontFamily: 'SF Mono',
                                              fontFamilyFallback: const [
                                                'Menlo',
                                                'monospace',
                                              ],
                                              color: p.mutedText,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Icon(
                                          _copied
                                              ? Icons.check_rounded
                                              : Icons.copy_rounded,
                                          size: 13,
                                          color: _copied
                                              ? kBriskOnlineGreen
                                              : p.mutedText,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              // Live online / last-seen badge
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: showOnlineTint
                                        ? kBriskOnlineGreen.withValues(alpha: 0.14)
                                        : p.surfaceElevated.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (showOnlineTint) ...[
                                        Container(
                                          width: 6.5,
                                          height: 6.5,
                                          decoration: const BoxDecoration(
                                            color: kBriskOnlineGreen,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                      ],
                                      Text(
                                        lastSeenLabel,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: showOnlineTint
                                              ? kBriskOnlineGreen
                                              : p.mutedText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (info.hasStatus) ...[
                                const SizedBox(height: 10),
                                Center(
                                  child: ProfileStatusPill(
                                    emoji: info.statusEmoji,
                                    text: info.statusText,
                                    onTap: widget.isOwnProfile
                                        ? () => setState(() => _editing = true)
                                        : null,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              // Action buttons
                              Row(
                                children: [
                                  if (widget.onMessage != null) ...[
                                    Expanded(
                                      child: _ModalActionButton(
                                        icon: Icons.chat_bubble_outline_rounded,
                                        label: s.isRtl ? 'پیام' : 'Message',
                                        primary: true,
                                        onTap: widget.onMessage!,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  if (widget.onVoiceCall != null) ...[
                                    Expanded(
                                      child: _ModalActionButton(
                                        icon: Icons.call_outlined,
                                        label: s.call,
                                        onTap: widget.onVoiceCall!,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  if (widget.onVideoCall != null) ...[
                                    Expanded(
                                      child: _ModalActionButton(
                                        icon: Icons.videocam_outlined,
                                        label: s.videoCall,
                                        onTap: widget.onVideoCall!,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: _ModalActionButton(
                                      icon: _copied
                                          ? Icons.check_rounded
                                          : Icons.copy_rounded,
                                      label: s.isRtl ? 'کپی ID' : 'Copy ID',
                                      onTap: _copyUserId,
                                    ),
                                  ),
                                ],
                              ),
                              if (info.hasActivity && !_editing) ...[
                                const SizedBox(height: 14),
                                ProfileActivityCard(
                                  presence: info,
                                  isRtl: s.isRtl,
                                  compact: true,
                                ),
                              ],
                              if (info.hasBio && !_editing) ...[
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: p.surfaceElevated.withValues(alpha: 0.8),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(color: p.divider),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s.isRtl ? 'بیوگرافی' : 'BIO',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: s.isRtl ? 0 : 0.6,
                                          color: p.mutedText,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      SelectableText(
                                        info.bio,
                                        style: TextStyle(
                                          fontSize: 13,
                                          height: 1.4,
                                          color: primaryText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (widget.isOwnProfile) ...[
                                const SizedBox(height: 14),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  child: _editing
                                      ? _buildInlineEditor(p, s, primaryText, isDark)
                                      : OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: p.accent,
                                            side: BorderSide(
                                              color: p.accent.withValues(alpha: 0.4),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 10,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                          ),
                                          onPressed: () {
                                            _syncControllers();
                                            setState(() => _editing = true);
                                          },
                                          icon: const Icon(Icons.edit_rounded, size: 16),
                                          label: Text(
                                            s.isRtl ? 'ویرایش پروفایل' : 'Edit Profile',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInlineEditor(
    BriskPalette p,
    AppStrings s,
    Color primaryText,
    bool isDark,
  ) {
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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceElevated.withValues(alpha: isDark ? 0.92 : 0.95),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.isRtl ? 'بیوگرافی' : 'Bio',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.mutedText,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _bioController,
            maxLines: 2,
            maxLength: 180,
            style: TextStyle(fontSize: 13, color: primaryText),
            decoration: InputDecoration(
              hintText: s.isRtl ? 'چند کلمه درباره خودتان…' : 'Write a short bio…',
              counterText: '',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            s.isRtl ? 'وضعیت دلخواه' : 'Status',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.mutedText,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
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
                            ? p.accent.withValues(alpha: 0.6)
                            : Colors.transparent,
                      ),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 15)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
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
                  style: TextStyle(fontSize: 13, color: primaryText),
                  decoration: InputDecoration(
                    hintText: s.isRtl ? 'الان مشغول چی هستید؟' : 'Focusing, away…',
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
          const SizedBox(height: 12),
          Text(
            s.isRtl ? 'فعالیت فعلی' : 'Activity',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.mutedText,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final kind in presets)
                _ActivityPresetChip(
                  kind: kind,
                  label: activityKindLabel(kind, isRtl: s.isRtl),
                  selected: _selectedActivityKind == kind,
                  onTap: () => setState(() {
                    _selectedActivityKind = kind;
                    if (kind == ActivityKind.none) {
                      _activityTitleController.clear();
                      _activityDetailController.clear();
                    }
                  }),
                ),
            ],
          ),
          if (_selectedActivityKind != ActivityKind.none) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _activityTitleController,
              style: TextStyle(fontSize: 13, color: primaryText),
              decoration: InputDecoration(
                hintText: switch (_selectedActivityKind) {
                  ActivityKind.playing => s.isRtl ? 'نام بازی…' : 'Game name…',
                  ActivityKind.listening => s.isRtl ? 'نام آهنگ یا پادکست…' : 'Track or playlist…',
                  ActivityKind.videoCall || ActivityKind.voiceCall =>
                    s.isRtl ? 'نام اتاق تماس…' : 'Call room (optional)…',
                  ActivityKind.coding => s.isRtl ? 'نام پروژه…' : 'Project name (optional)…',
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
            const SizedBox(height: 6),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () {
                    _syncControllers();
                    setState(() => _editing = false);
                  },
                  child: Text(s.cancel),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _saveEdits,
                  child: Text(s.isRtl ? 'ذخیره' : 'Save'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModalActionButton extends StatelessWidget {
  const _ModalActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = primary ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final bg = primary ? p.accent : p.surfaceElevated;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: primary ? null : Border.all(color: p.divider),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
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

class _ActivityPresetChip extends StatelessWidget {
  const _ActivityPresetChip({
    required this.kind,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ActivityKind kind;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent =
        kind == ActivityKind.none ? p.mutedText : activityKindColor(kind);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.20) : p.searchFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.55)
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
              size: 13,
              color: selected ? accent : p.mutedText,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: selected ? accent : p.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
