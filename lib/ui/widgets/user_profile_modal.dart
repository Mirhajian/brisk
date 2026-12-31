import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../services/presence_store.dart';
import '../design/design_system.dart';

/// Online presence dot color (aligned with `BriskColors.statusOnline`).
const Color kBriskOnlineGreen = Color(0xFF16A34A);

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

/// Returns the semantic accent color associated with an [ActivityKind].
Color activityKindColor(ActivityKind kind) {
  return switch (kind) {
    ActivityKind.videoCall => const Color(0xFF16A34A),
    ActivityKind.voiceCall => const Color(0xFF0EA5E9),
    ActivityKind.screenSharing => const Color(0xFF6366F1),
    ActivityKind.playing => const Color(0xFF9333EA),
    ActivityKind.listening => const Color(0xFFE11D48),
    ActivityKind.coding => const Color(0xFF246BFD),
    ActivityKind.custom => const Color(0xFFD97706),
    ActivityKind.none => const Color(0xFF64748B),
  };
}

/// Returns the Lucide icon associated with an [ActivityKind].
IconData activityKindIcon(ActivityKind kind) {
  return switch (kind) {
    ActivityKind.videoCall => LucideIcons.video,
    ActivityKind.voiceCall => LucideIcons.phone,
    ActivityKind.screenSharing => LucideIcons.monitorUp,
    ActivityKind.playing => LucideIcons.gamepad2,
    ActivityKind.listening => LucideIcons.headphones,
    ActivityKind.coding => LucideIcons.code,
    ActivityKind.custom => LucideIcons.zap,
    ActivityKind.none => LucideIcons.sparkles,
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

/// Flat tonal capsule badge displaying a user's custom emoji + status text.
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
    final c = context.briskColors;
    final cleanEmoji = emoji.trim();
    final cleanText = text.trim();
    final isEmpty = cleanEmoji.isEmpty && cleanText.isEmpty;
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isEmpty ? c.surface2 : c.brandSubtle,
        borderRadius: BriskRadius.full,
        border: Border.all(
          color: isEmpty ? c.borderSubtle : c.borderSelected,
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isEmpty) ...[
            Icon(LucideIcons.smilePlus, size: 14, color: c.textMuted),
            const SizedBox(width: 6),
            Text(
              placeholder ?? (isRtl ? 'تنظیم وضعیت' : 'Set status'),
              style: BriskType.caption(
                isPersian: isRtl,
                color: c.textMuted,
              ),
            ),
          ] else ...[
            if (cleanEmoji.isNotEmpty)
              Text(
                cleanEmoji,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.1,
                  fontFamilyFallback: BriskType.emojiFallback,
                ),
              ),
            if (cleanEmoji.isNotEmpty && cleanText.isNotEmpty)
              const SizedBox(width: 6),
            if (cleanText.isNotEmpty)
              Flexible(
                child: Text(
                  cleanText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: BidiDetector.detect(
                    cleanText,
                    fallback: isRtl ? TextDirection.rtl : TextDirection.ltr,
                  ),
                  style: BriskType.caption(
                    isPersian: BidiDetector.containsRtl(cleanText),
                    color: c.textPrimary,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
          ],
          if (onTap != null && !isEmpty) ...[
            const SizedBox(width: 6),
            Icon(LucideIcons.pencil, size: 12, color: c.textMuted),
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      borderRadius: BriskRadius.full,
      child: InkWell(
        borderRadius: BriskRadius.full,
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// Flat tonal real-time activity card with solid icon badge, formatted subtitle,
/// optional detail line, and a live ticking elapsed timer badge (zero glow/blur).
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
    final c = context.briskColors;
    final info = widget.presence;
    if (!info.hasActivity) return const SizedBox.shrink();

    final accent = activityKindColor(info.activityKind);
    final icon = activityKindIcon(info.activityKind);
    final subtitle = formatActivitySubtitle(info, isRtl: widget.isRtl) ??
        activityKindLabel(info.activityKind, isRtl: widget.isRtl);
    final rawElapsed = formatActivityElapsed(info.activityStartedAt);
    final elapsed = BriskDigits.localize(rawElapsed, isPersian: widget.isRtl);
    final detail = info.activityDetail.trim();
    final title = info.activityTitle.trim();

    final headline = title.isNotEmpty
        ? subtitle
        : activityKindLabel(info.activityKind, isRtl: widget.isRtl);
    final badgeSize = widget.compact ? 36.0 : 40.0;

    return Container(
      padding: EdgeInsets.all(widget.compact ? 10 : 12),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Row(
        children: [
          Container(
            width: badgeSize,
            height: badgeSize,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BriskRadius.sm,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: widget.compact ? 17 : 19,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: BriskSpacing.sp12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      widget.isRtl ? 'فعالیت فعلی' : 'Current activity',
                      style: BriskType.micro(
                        isPersian: widget.isRtl,
                        color: c.textMuted,
                        weight: FontWeight.w600,
                        tabular: false,
                      ),
                    ),
                    if (elapsed.isNotEmpty) ...[
                      const SizedBox(width: BriskSpacing.sp8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceSelected,
                          borderRadius: BriskRadius.full,
                        ),
                        child: Text(
                          elapsed,
                          textDirection: TextDirection.ltr,
                          style: BriskType.micro(
                            isPersian: widget.isRtl,
                            color: c.brandText,
                            weight: FontWeight.w600,
                            tabular: true,
                          ).copyWith(fontSize: 10),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  headline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: BidiDetector.containsRtl(headline),
                    color: c.textPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
                if (detail.isNotEmpty && !headline.contains(detail)) ...[
                  const SizedBox(height: 1.5),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.caption(
                      isPersian: BidiDetector.containsRtl(detail),
                      color: c.textSecondary,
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

/// Opens a solid flat-tonal [UserProfileModal] dialog for any user avatar or mention.
Future<void> showUserProfileModal({
  required BuildContext context,
  required String userId,
  required String displayName,
  required AppStrings strings,
  String? avatarUrl,
  UserPresenceInfo? presence,
  PresenceStore? presenceStore,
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
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: strings.close,
    barrierColor: const Color(0x8A080B10),
    transitionDuration:
        reducedMotion ? Duration.zero : const Duration(milliseconds: 170),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return SafeArea(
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
                presenceStore: presenceStore,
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
      );
    },
    transitionBuilder: (_, animation, _, child) {
      if (reducedMotion) return child;
      final curve = animation.status == AnimationStatus.reverse
          ? Curves.easeInCubic.flipped
          : Curves.easeOutCubic;
      return FadeTransition(
        opacity: animation.drive(CurveTween(curve: curve)),
        child: ScaleTransition(
          scale: animation.drive(
            Tween<double>(begin: 0.96, end: 1.0).chain(
              CurveTween(curve: curve),
            ),
          ),
          child: child,
        ),
      );
    },
  );
}

/// Compact solid L3 user profile card shown when clicking an avatar or `@mention`.
class UserProfileModal extends StatefulWidget {
  const UserProfileModal({
    super.key,
    required this.userId,
    required this.displayName,
    required this.strings,
    this.avatarUrl,
    this.presence,
    this.presenceStore,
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
  final PresenceStore? presenceStore;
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
  final void Function(ActivityKind kind, String title, String detail)?
      onActivitySaved;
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

  void _onPresenceStoreUpdate() {
    final store = widget.presenceStore;
    if (!mounted || store == null) return;
    final live = store.profileFor(widget.userId);
    if (live != null && live != _effectivePresence) {
      setState(() {
        _effectivePresence = live;
        if (!_editing) {
          _syncControllers();
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _effectivePresence =
        widget.presenceStore?.profileFor(widget.userId) ??
        widget.presence ??
        UserPresenceInfo(userId: widget.userId);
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
    widget.presenceStore?.addListener(_onPresenceStoreUpdate);
  }

  @override
  void didUpdateWidget(covariant UserProfileModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presenceStore != widget.presenceStore) {
      oldWidget.presenceStore?.removeListener(_onPresenceStoreUpdate);
      widget.presenceStore?.addListener(_onPresenceStoreUpdate);
    }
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
    widget.presenceStore?.removeListener(_onPresenceStoreUpdate);
    _bioController.dispose();
    _statusEmojiController.dispose();
    _statusTextController.dispose();
    _activityTitleController.dispose();
    _activityDetailController.dispose();
    super.dispose();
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
    final c = context.briskColors;
    final brightness = Theme.of(context).brightness;
    final s = widget.strings;
    final isRtl = s.isRtl;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final avatarColor = BriskAvatarHelper.toneFor(widget.userId, c);
    final info = _effectivePresence;
    final isOnline = info.isOnline;
    final lastSeenLabel = BriskDigits.localize(
      formatLastSeen(
        info,
        isRtl: isRtl,
        privacy: widget.lastSeenPrivacy,
        isContact: widget.isContact,
      ),
      isPersian: isRtl,
    );
    final showOnlineTint = isOnline &&
        (widget.lastSeenPrivacy == LastSeenPrivacy.everybody ||
            (widget.lastSeenPrivacy == LastSeenPrivacy.contacts &&
                widget.isContact));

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
            child: Container(
              decoration: BoxDecoration(
                color: c.elevated,
                borderRadius: BriskRadius.lg,
                boxShadow: BriskElevation.floating(brightness),
              ),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                child: Stack(
                  children: [
                    if (widget.onClose != null)
                      PositionedDirectional(
                        top: 10,
                        end: 10,
                        child: BriskIconButton(
                          tooltip: s.close,
                          size: 36,
                          iconSize: 18,
                          backgroundColor: c.surface2,
                          color: c.textSecondary,
                          icon: const Icon(LucideIcons.x),
                          onPressed: widget.onClose,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 26, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: BriskAvatar(
                              initials: BriskAvatarHelper.initialsFor(
                                widget.displayName,
                              ),
                              color: avatarColor,
                              size: 76,
                              fontSize: 25,
                              imageKey: widget.avatarUrl,
                              imageLoader: widget.avatarUrl != null &&
                                      widget.avatarLoader != null
                                  ? () => widget.avatarLoader!(widget.avatarUrl!)
                                  : null,
                              isOnline: showOnlineTint,
                              statusDotColor: c.statusOnline,
                              statusRingColor: c.elevated,
                            ),
                          ),
                          const SizedBox(height: BriskSpacing.sp12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  widget.displayName,
                                  textAlign: TextAlign.center,
                                  textDirection: BidiDetector.detect(
                                    widget.displayName,
                                    fallback: s.direction,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BriskType.pageTitle(
                                    isPersian: BidiDetector.containsRtl(
                                      widget.displayName,
                                    ),
                                    color: c.textPrimary,
                                    weight: FontWeight.w700,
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
                                    color: c.brandSubtle,
                                    borderRadius: BriskRadius.sm,
                                  ),
                                  child: Text(
                                    widget.role!,
                                    style: BriskType.micro(
                                      color: c.brandText,
                                      weight: FontWeight.w600,
                                      tabular: false,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 5),
                          Center(
                            child: InkWell(
                              borderRadius: BriskRadius.sm,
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
                                        textDirection: TextDirection.ltr,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: BriskType.mono(
                                          fontSize: 12,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Icon(
                                      _copied
                                          ? LucideIcons.check
                                          : LucideIcons.copy,
                                      size: 13,
                                      color: _copied
                                          ? c.statusOnline
                                          : c.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BriskRadius.full,
                                border: Border.all(
                                  color: c.borderSubtle,
                                  width: 1.0,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (showOnlineTint) ...[
                                    Container(
                                      width: 6.5,
                                      height: 6.5,
                                      decoration: BoxDecoration(
                                        color: c.statusOnline,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  Text(
                                    lastSeenLabel,
                                    style: BriskType.micro(
                                      isPersian: isRtl,
                                      color: showOnlineTint
                                          ? c.statusOnline
                                          : c.textMuted,
                                      weight: FontWeight.w600,
                                      tabular: true,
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
                          const SizedBox(height: BriskSpacing.sp16),
                          Row(
                            children: [
                              if (widget.onMessage != null) ...[
                                Expanded(
                                  child: _ModalActionButton(
                                    icon: LucideIcons.messageSquare,
                                    label: isRtl ? 'پیام' : 'Message',
                                    isPersian: isRtl,
                                    primary: true,
                                    onTap: widget.onMessage!,
                                  ),
                                ),
                                const SizedBox(width: BriskSpacing.sp8),
                              ],
                              if (widget.onVoiceCall != null) ...[
                                Expanded(
                                  child: _ModalActionButton(
                                    icon: LucideIcons.phone,
                                    label: s.call,
                                    isPersian: isRtl,
                                    onTap: widget.onVoiceCall!,
                                  ),
                                ),
                                const SizedBox(width: BriskSpacing.sp8),
                              ],
                              if (widget.onVideoCall != null) ...[
                                Expanded(
                                  child: _ModalActionButton(
                                    icon: LucideIcons.video,
                                    label: s.videoCall,
                                    isPersian: isRtl,
                                    onTap: widget.onVideoCall!,
                                  ),
                                ),
                                const SizedBox(width: BriskSpacing.sp8),
                              ],
                              Expanded(
                                child: _ModalActionButton(
                                  icon: _copied
                                      ? LucideIcons.check
                                      : LucideIcons.copy,
                                  label: isRtl ? 'کپی ID' : 'Copy ID',
                                  isPersian: isRtl,
                                  onTap: _copyUserId,
                                ),
                              ),
                            ],
                          ),
                          if (info.hasActivity && !_editing) ...[
                            const SizedBox(height: 14),
                            ProfileActivityCard(
                              presence: info,
                              isRtl: isRtl,
                              compact: true,
                            ),
                          ],
                          if (info.hasBio && !_editing) ...[
                            const SizedBox(height: BriskSpacing.sp12),
                            Container(
                              padding: const EdgeInsets.all(BriskSpacing.sp12),
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BriskRadius.md,
                                border: Border.all(
                                  color: c.borderSubtle,
                                  width: 1.0,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isRtl ? 'بیوگرافی' : 'Bio',
                                    style: BriskType.micro(
                                      isPersian: isRtl,
                                      color: c.textMuted,
                                      weight: FontWeight.w600,
                                      tabular: false,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    info.bio,
                                    textDirection: BidiDetector.detect(
                                      info.bio,
                                      fallback: s.direction,
                                    ),
                                    style: BriskType.bodyCompact(
                                      isPersian: BidiDetector.containsRtl(
                                        info.bio,
                                      ),
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (widget.isOwnProfile) ...[
                            const SizedBox(height: 14),
                            AnimatedSize(
                              duration: reducedMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 160),
                              curve: Curves.easeOutCubic,
                              child: _editing
                                  ? _buildInlineEditor(c, s)
                                  : BriskButton(
                                      label: isRtl
                                          ? 'ویرایش پروفایل'
                                          : 'Edit Profile',
                                      leadingIcon: LucideIcons.pencil,
                                      variant: BriskButtonVariant.secondary,
                                      expand: true,
                                      isPersian: isRtl,
                                      onPressed: () {
                                        _syncControllers();
                                        setState(() => _editing = true);
                                      },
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
    );
  }

  Widget _buildInlineEditor(BriskColors c, AppStrings s) {
    final isRtl = s.isRtl;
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

    InputDecoration fieldDeco(String hint, {EdgeInsets? padding}) =>
        InputDecoration(
          hintText: hint,
          hintStyle: BriskType.caption(isPersian: isRtl, color: c.textMuted),
          counterText: '',
          filled: true,
          fillColor: c.surface1,
          isDense: true,
          contentPadding: padding ??
              const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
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

    return Container(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isRtl ? 'بیوگرافی' : 'Bio',
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textMuted,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _bioController,
            maxLines: 2,
            maxLength: 180,
            style: BriskType.bodyCompact(
              isPersian: isRtl,
              color: c.textPrimary,
            ),
            decoration: fieldDeco(
              isRtl ? 'چند کلمه درباره خودتان…' : 'Write a short bio…',
            ),
          ),
          const SizedBox(height: BriskSpacing.sp12),
          Text(
            isRtl ? 'وضعیت دلخواه' : 'Status',
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textMuted,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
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
                          : c.surface1,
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
          const SizedBox(height: 6),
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
                  decoration: fieldDeco(
                    '🙂',
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: TextField(
                  controller: _statusTextController,
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: c.textPrimary,
                  ),
                  decoration: fieldDeco(
                    isRtl ? 'الان مشغول چی هستید؟' : 'Focusing, away…',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: BriskSpacing.sp12),
          Text(
            isRtl ? 'فعالیت فعلی' : 'Activity',
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textMuted,
              weight: FontWeight.w600,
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
                  label: activityKindLabel(kind, isRtl: isRtl),
                  selected: _selectedActivityKind == kind,
                  isPersian: isRtl,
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
            const SizedBox(height: BriskSpacing.sp8),
            TextField(
              controller: _activityTitleController,
              style: BriskType.bodyCompact(
                isPersian: isRtl,
                color: c.textPrimary,
              ),
              decoration: fieldDeco(
                switch (_selectedActivityKind) {
                  ActivityKind.playing => isRtl ? 'نام بازی…' : 'Game name…',
                  ActivityKind.listening =>
                    isRtl ? 'نام آهنگ یا پادکست…' : 'Track or playlist…',
                  ActivityKind.videoCall || ActivityKind.voiceCall =>
                    isRtl ? 'نام اتاق تماس…' : 'Call room (optional)…',
                  ActivityKind.coding =>
                    isRtl ? 'نام پروژه…' : 'Project name (optional)…',
                  _ => isRtl ? 'عنوان فعالیت…' : 'Activity title…',
                },
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _activityDetailController,
              style: BriskType.caption(
                isPersian: isRtl,
                color: c.textPrimary,
              ),
              decoration: fieldDeco(
                isRtl ? 'جزئیات (اختیاری)' : 'Details (optional)',
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ],
          const SizedBox(height: BriskSpacing.sp12),
          Row(
            children: [
              Expanded(
                child: BriskButton(
                  label: s.cancel,
                  variant: BriskButtonVariant.ghost,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: () {
                    _syncControllers();
                    setState(() => _editing = false);
                  },
                ),
              ),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: BriskButton(
                  label: isRtl ? 'ذخیره' : 'Save',
                  variant: BriskButtonVariant.primary,
                  compact: true,
                  isPersian: isRtl,
                  onPressed: _saveEdits,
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
    required this.isPersian,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final bool isPersian;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = primary ? c.brandOnPrimary : c.textPrimary;
    final bg = primary ? c.brandPrimary : c.surface2;

    return Material(
      color: bg,
      borderRadius: BriskRadius.md,
      child: InkWell(
        borderRadius: BriskRadius.md,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BriskRadius.md,
            border: primary
                ? null
                : Border.all(color: c.borderSubtle, width: 1.0),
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
                style: BriskType.micro(
                  isPersian: isPersian,
                  color: fg,
                  weight: FontWeight.w600,
                  tabular: false,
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
    required this.isPersian,
    required this.onTap,
  });

  final ActivityKind kind;
  final String label;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final accent =
        kind == ActivityKind.none ? c.textMuted : activityKindColor(kind);
    return InkWell(
      borderRadius: BriskRadius.full,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.surfaceSelected : c.surface1,
          borderRadius: BriskRadius.full,
          border: Border.all(
            color: selected ? c.borderSelected : c.borderSubtle,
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
              size: 13,
              color: selected ? accent : c.textMuted,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: BriskType.micro(
                isPersian: isPersian,
                color: selected ? c.textPrimary : c.textSecondary,
                weight: FontWeight.w600,
                tabular: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
