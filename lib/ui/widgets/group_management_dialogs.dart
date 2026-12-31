import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/text_direction.dart';
import '../../services/models.dart';
import '../design/design_system.dart';

/// Result of picking a group avatar image.
typedef PickedGroupAvatar = ({Uint8List bytes, String mimeType});

/// Picks an image for a group avatar using `image_picker` on Android/iOS and
/// `file_selector` on desktop platforms.
Future<PickedGroupAvatar?> pickGroupAvatarImage() async {
  try {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 88,
      );
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) return null;
      return (bytes: bytes, mimeType: _guessImageMimeType(picked.name));
    }

    const imageGroup = fs.XTypeGroup(
      label: 'Images',
      extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'gif'],
    );
    final file = await fs.openFile(
      acceptedTypeGroups: const <fs.XTypeGroup>[imageGroup],
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    return (bytes: bytes, mimeType: _guessImageMimeType(file.name));
  } catch (_) {
    return null;
  }
}

String _guessImageMimeType(String filename) {
  final lower = filename.trim().toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  return 'image/jpeg';
}

/// Returns a localized display label for a Matrix power-level role.
String localizePowerLevelRole(int powerLevel, {required bool isPersian}) {
  if (powerLevel >= 100) return isPersian ? 'مدیر' : 'Admin';
  if (powerLevel >= 50) return isPersian ? 'ناظر' : 'Moderator';
  return isPersian ? 'عضو' : 'Member';
}

/// Returns whether the current user can perform at least one moderation or
/// role-change action on [target].
bool canManageGroupMember({
  required RoomMember target,
  required RoomPermissions permissions,
  String? currentUserId,
  bool hasRoleHandler = false,
  bool hasKickHandler = false,
  bool hasBanHandler = false,
}) {
  if (currentUserId != null &&
      currentUserId.isNotEmpty &&
      target.userId.toLowerCase() == currentUserId.toLowerCase()) {
    return false;
  }
  if (permissions.ownPowerLevel <= target.powerLevel) {
    return false;
  }
  final canRole = permissions.canChangePowerLevels && hasRoleHandler;
  final canKick = permissions.canKick && hasKickHandler;
  final canBan = permissions.canBan && hasBanHandler;
  return canRole || canKick || canBan;
}

/// Shows a solid elevated dialog to edit a group's name or topic.
/// Zero `BackdropFilter`, EN/FA + RTL.
Future<String?> showEditGroupTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String initialValue,
  required bool isPersian,
  int maxLines = 1,
  bool allowEmpty = false,
  String? hintText,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _EditGroupTextDialog(
      title: title,
      label: label,
      initialValue: initialValue,
      isPersian: isPersian,
      maxLines: maxLines,
      allowEmpty: allowEmpty,
      hintText: hintText,
    ),
  );
}

class _EditGroupTextDialog extends StatefulWidget {
  const _EditGroupTextDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    required this.isPersian,
    required this.maxLines,
    required this.allowEmpty,
    this.hintText,
  });

  final String title;
  final String label;
  final String initialValue;
  final bool isPersian;
  final int maxLines;
  final bool allowEmpty;
  final String? hintText;

  @override
  State<_EditGroupTextDialog> createState() => _EditGroupTextDialogState();
}

class _EditGroupTextDialogState extends State<_EditGroupTextDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _ctrl.text.trim();
    if (!widget.allowEmpty && value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final width = math.min(
      400.0,
      math.max(260.0, MediaQuery.sizeOf(context).width - 32.0),
    );

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle),
        ),
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.title,
                  style: BriskType.sectionTitle(
                    isPersian: fa,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey<String>('group-edit-text-field'),
                  controller: _ctrl,
                  autofocus: true,
                  maxLines: widget.maxLines,
                  textDirection: BidiDetector.detect(
                    _ctrl.text,
                    fallback: fa ? TextDirection.rtl : TextDirection.ltr,
                  ),
                  style: BriskType.body(isPersian: fa, color: c.textPrimary),
                  onSubmitted: widget.maxLines == 1 ? (_) => _submit() : null,
                  decoration: InputDecoration(
                    labelText: widget.label,
                    hintText: widget.hintText,
                    filled: true,
                    fillColor: c.surface2,
                    labelStyle: BriskType.caption(
                      isPersian: fa,
                      color: c.textSecondary,
                    ),
                    hintStyle: BriskType.bodyCompact(
                      isPersian: fa,
                      color: c.textMuted,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.brandPrimary, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: fa ? 'لغو' : 'Cancel',
                      variant: BriskButtonVariant.secondary,
                      compact: true,
                      isPersian: fa,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    BriskButton(
                      key: const ValueKey<String>('group-edit-save-btn'),
                      label: fa ? 'ذخیره' : 'Save',
                      variant: BriskButtonVariant.primary,
                      compact: true,
                      isPersian: fa,
                      onPressed: _submit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a solid elevated confirmation dialog for kicking or banning a member.
/// Returns `({String? reason})` when confirmed, or `null` when cancelled.
Future<({String? reason})?> showMemberModerationConfirmDialog(
  BuildContext context, {
  required RoomMember member,
  required bool isBan,
  required bool isPersian,
}) {
  return showDialog<({String? reason})>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _MemberModerationConfirmDialog(
      member: member,
      isBan: isBan,
      isPersian: isPersian,
    ),
  );
}

class _MemberModerationConfirmDialog extends StatefulWidget {
  const _MemberModerationConfirmDialog({
    required this.member,
    required this.isBan,
    required this.isPersian,
  });

  final RoomMember member;
  final bool isBan;
  final bool isPersian;

  @override
  State<_MemberModerationConfirmDialog> createState() =>
      _MemberModerationConfirmDialogState();
}

class _MemberModerationConfirmDialogState
    extends State<_MemberModerationConfirmDialog> {
  final _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final isBan = widget.isBan;
    final targetName = widget.member.displayName.trim().isNotEmpty
        ? widget.member.displayName.trim()
        : widget.member.userId;
    final title = isBan
        ? (fa ? 'مسدود کردن عضو' : 'Ban member')
        : (fa ? 'اخراج عضو' : 'Kick member');
    final body = isBan
        ? (fa
            ? 'آیا مطمئنید می‌خواهید «$targetName» را از این گروه مسدود کنید؟ این کاربر دیگر نمی‌تواند دوباره عضو شود.'
            : 'Ban "$targetName" from this group? They will not be able to rejoin unless unbanned.')
        : (fa
            ? 'آیا مطمئنید می‌خواهید «$targetName» را از این گروه اخراج کنید؟'
            : 'Remove "$targetName" from this group? They can rejoin if invited again.');
    final confirmLabel = isBan
        ? (fa ? 'مسدود کردن' : 'Ban')
        : (fa ? 'اخراج' : 'Kick');
    final width = math.min(
      400.0,
      math.max(260.0, MediaQuery.sizeOf(context).width - 32.0),
    );

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle),
        ),
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      isBan ? LucideIcons.ban : LucideIcons.userMinus,
                      size: 18,
                      color: isBan ? c.statusDangerText : c.statusWarning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: BriskType.sectionTitle(
                          isPersian: fa,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  body,
                  style: BriskType.bodyCompact(
                    isPersian: fa,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('moderation-reason-field'),
                  controller: _reasonCtrl,
                  style: BriskType.bodyCompact(
                    isPersian: fa,
                    color: c.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: fa ? 'دلیل (اختیاری)' : 'Reason (optional)',
                    filled: true,
                    fillColor: c.surface2,
                    labelStyle: BriskType.caption(
                      isPersian: fa,
                      color: c.textSecondary,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: fa ? 'لغو' : 'Cancel',
                      variant: BriskButtonVariant.secondary,
                      compact: true,
                      isPersian: fa,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    BriskButton(
                      key: ValueKey<String>(
                        isBan ? 'confirm-ban-btn' : 'confirm-kick-btn',
                      ),
                      label: confirmLabel,
                      variant: isBan
                          ? BriskButtonVariant.destructive
                          : BriskButtonVariant.primary,
                      compact: true,
                      isPersian: fa,
                      onPressed: () {
                        final r = _reasonCtrl.text.trim();
                        Navigator.of(context).pop((reason: r.isEmpty ? null : r));
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a solid elevated dialog to search the user directory and invite a
/// member to the group. Returns the invited user ID when submitted.
Future<String?> showInviteMemberDialog(
  BuildContext context, {
  required bool isPersian,
  Future<List<UserDirectoryEntry>> Function(String query)? onSearchUsers,
  Set<String> existingMemberIds = const {},
  String? serverName,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _InviteMemberDialog(
      isPersian: isPersian,
      onSearchUsers: onSearchUsers,
      existingMemberIds: existingMemberIds,
      serverName: serverName,
    ),
  );
}

class _InviteMemberDialog extends StatefulWidget {
  const _InviteMemberDialog({
    required this.isPersian,
    this.onSearchUsers,
    this.existingMemberIds = const {},
    this.serverName,
  });

  final bool isPersian;
  final Future<List<UserDirectoryEntry>> Function(String query)? onSearchUsers;
  final Set<String> existingMemberIds;
  final String? serverName;

  @override
  State<_InviteMemberDialog> createState() => _InviteMemberDialogState();
}

class _InviteMemberDialogState extends State<_InviteMemberDialog> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<UserDirectoryEntry> _results = const [];
  bool _searching = false;
  int _gen = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2 || widget.onSearchUsers == null) {
      setState(() {
        _results = const [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 120), () async {
      final gen = ++_gen;
      if (mounted) setState(() => _searching = true);
      try {
        final found = await widget.onSearchUsers!(trimmed);
        if (!mounted || gen != _gen) return;
        final existingLower =
            widget.existingMemberIds.map((e) => e.toLowerCase()).toSet();
        setState(() {
          _results = found
              .where((u) => !existingLower.contains(u.userId.toLowerCase()))
              .toList(growable: false);
          _searching = false;
        });
      } catch (_) {
        if (!mounted || gen != _gen) return;
        setState(() {
          _results = const [];
          _searching = false;
        });
      }
    });
  }

  void _submitRaw() {
    final trimmed = _ctrl.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final server = widget.serverName ?? 'example.org';
    final width = math.min(
      420.0,
      math.max(260.0, MediaQuery.sizeOf(context).width - 32.0),
    );

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle),
        ),
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.userPlus, size: 18, color: c.brandText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        fa ? 'دعوت عضو به گروه' : 'Invite member',
                        style: BriskType.sectionTitle(
                          isPersian: fa,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: fa ? 'بستن' : 'Close',
                      icon: Icon(LucideIcons.x, size: 17, color: c.textMuted),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('invite-member-search-field'),
                  controller: _ctrl,
                  autofocus: true,
                  onChanged: _onQueryChanged,
                  onSubmitted: (_) => _submitRaw(),
                  style: BriskType.body(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: fa
                        ? 'جستجوی کاربر یا آیدی ماتریکس'
                        : 'Search user or Matrix ID',
                    hintText: '@alice:$server',
                    prefixIcon: Icon(
                      LucideIcons.search,
                      size: 16,
                      color: c.textMuted,
                    ),
                    filled: true,
                    fillColor: c.surface2,
                    labelStyle: BriskType.caption(
                      isPersian: fa,
                      color: c.textSecondary,
                    ),
                    hintStyle: BriskType.bodyCompact(
                      isPersian: fa,
                      color: c.textMuted,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.borderSubtle),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: c.brandPrimary, width: 1.5),
                    ),
                  ),
                ),
                if (_searching) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    minHeight: 2,
                    color: c.brandPrimary,
                    backgroundColor: c.surface2,
                  ),
                ],
                if (_results.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: Material(
                      color: c.surface2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BriskRadius.md,
                        side: BorderSide(color: c.borderSubtle),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _results.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: c.borderSubtle,
                        ),
                        itemBuilder: (_, i) {
                          final u = _results[i];
                          return ListTile(
                            key: ValueKey<String>('invite-result-${u.userId}'),
                            dense: true,
                            leading: BriskAvatar(
                              initials:
                                  BriskAvatarHelper.initialsFor(u.bestName),
                              color: BriskAvatarHelper.toneFor(u.userId, c),
                              size: 30,
                              fontSize: 11,
                            ),
                            title: Text(
                              u.bestName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.caption(
                                isPersian: BidiDetector.containsRtl(u.bestName),
                                color: c.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              u.userId,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BriskType.micro(
                                color: c.textMuted,
                                tabular: false,
                              ),
                            ),
                            trailing: Icon(
                              LucideIcons.userPlus,
                              size: 16,
                              color: c.brandText,
                            ),
                            onTap: () => Navigator.of(context).pop(u.userId),
                          );
                        },
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: fa ? 'لغو' : 'Cancel',
                      variant: BriskButtonVariant.secondary,
                      compact: true,
                      isPersian: fa,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    BriskButton(
                      key: const ValueKey<String>('invite-member-submit-btn'),
                      label: fa ? 'دعوت' : 'Invite',
                      variant: BriskButtonVariant.primary,
                      compact: true,
                      isPersian: fa,
                      onPressed: _submitRaw,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _MemberMenuAction {
  roleMember,
  roleModerator,
  roleAdmin,
  kick,
  ban,
}

/// Permission-gated overflow menu for a group member row.
///
/// Renders [SizedBox.shrink] whenever the current user does not outrank
/// [member] or lacks permission for every available action.
class GroupMemberActionMenu extends StatelessWidget {
  const GroupMemberActionMenu({
    super.key,
    required this.member,
    required this.permissions,
    required this.isPersian,
    this.currentUserId,
    this.onSetMemberRole,
    this.onKickMember,
    this.onBanMember,
  });

  final RoomMember member;
  final RoomPermissions permissions;
  final bool isPersian;
  final String? currentUserId;
  final Future<void> Function(String userId, int powerLevel)? onSetMemberRole;
  final Future<void> Function(String userId, {String? reason})? onKickMember;
  final Future<void> Function(String userId, {String? reason})? onBanMember;

  @override
  Widget build(BuildContext context) {
    final allowed = canManageGroupMember(
      target: member,
      permissions: permissions,
      currentUserId: currentUserId,
      hasRoleHandler: onSetMemberRole != null,
      hasKickHandler: onKickMember != null,
      hasBanHandler: onBanMember != null,
    );
    if (!allowed) return const SizedBox.shrink();

    final c = context.briskColors;
    final fa = isPersian;
    final canRole = permissions.canChangePowerLevels && onSetMemberRole != null;
    final canKick = permissions.canKick && onKickMember != null;
    final canBan = permissions.canBan && onBanMember != null;

    return PopupMenuButton<_MemberMenuAction>(
      key: ValueKey<String>('member-actions-${member.userId}'),
      tooltip: fa ? 'مدیریت عضو' : 'Manage member',
      color: c.elevated,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BriskRadius.md,
        side: BorderSide(color: c.borderSubtle),
      ),
      icon: Icon(
        LucideIcons.ellipsisVertical,
        size: 16,
        color: c.textSecondary,
      ),
      onSelected: (action) async {
        switch (action) {
          case _MemberMenuAction.roleMember:
            await onSetMemberRole?.call(member.userId, 0);
          case _MemberMenuAction.roleModerator:
            await onSetMemberRole?.call(member.userId, 50);
          case _MemberMenuAction.roleAdmin:
            await onSetMemberRole?.call(member.userId, 100);
          case _MemberMenuAction.kick:
            final res = await showMemberModerationConfirmDialog(
              context,
              member: member,
              isBan: false,
              isPersian: fa,
            );
            if (res != null) {
              await onKickMember?.call(member.userId, reason: res.reason);
            }
          case _MemberMenuAction.ban:
            final res = await showMemberModerationConfirmDialog(
              context,
              member: member,
              isBan: true,
              isPersian: fa,
            );
            if (res != null) {
              await onBanMember?.call(member.userId, reason: res.reason);
            }
        }
      },
      itemBuilder: (_) {
        final items = <PopupMenuEntry<_MemberMenuAction>>[];
        if (canRole) {
          items.add(
            PopupMenuItem<_MemberMenuAction>(
              value: _MemberMenuAction.roleMember,
              child: _RoleMenuRow(
                label: fa ? 'نقش: عضو' : 'Set role: Member',
                selected: member.powerLevel < 50,
                isPersian: fa,
              ),
            ),
          );
          if (permissions.ownPowerLevel >= 50) {
            items.add(
              PopupMenuItem<_MemberMenuAction>(
                value: _MemberMenuAction.roleModerator,
                child: _RoleMenuRow(
                  label: fa ? 'نقش: ناظر' : 'Set role: Moderator',
                  selected: member.powerLevel >= 50 && member.powerLevel < 100,
                  isPersian: fa,
                ),
              ),
            );
          }
          if (permissions.ownPowerLevel >= 100) {
            items.add(
              PopupMenuItem<_MemberMenuAction>(
                value: _MemberMenuAction.roleAdmin,
                child: _RoleMenuRow(
                  label: fa ? 'نقش: مدیر' : 'Set role: Admin',
                  selected: member.powerLevel >= 100,
                  isPersian: fa,
                ),
              ),
            );
          }
          if (canKick || canBan) {
            items.add(const PopupMenuDivider());
          }
        }
        if (canKick) {
          items.add(
            PopupMenuItem<_MemberMenuAction>(
              value: _MemberMenuAction.kick,
              child: Row(
                children: [
                  Icon(
                    LucideIcons.userMinus,
                    size: 15,
                    color: c.statusWarning,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fa ? 'اخراج از گروه' : 'Kick',
                    style: BriskType.caption(
                      isPersian: fa,
                      color: c.textPrimary,
                      weight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        if (canBan) {
          items.add(
            PopupMenuItem<_MemberMenuAction>(
              value: _MemberMenuAction.ban,
              child: Row(
                children: [
                  Icon(
                    LucideIcons.ban,
                    size: 15,
                    color: c.statusDangerText,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fa ? 'مسدود کردن' : 'Ban',
                    style: BriskType.caption(
                      isPersian: fa,
                      color: c.statusDangerText,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return items;
      },
    );
  }
}

class _RoleMenuRow extends StatelessWidget {
  const _RoleMenuRow({
    required this.label,
    required this.selected,
    required this.isPersian,
  });

  final String label;
  final bool selected;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Row(
      children: [
        Icon(
          selected ? LucideIcons.check : LucideIcons.shield,
          size: 15,
          color: selected ? c.brandText : c.textMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: BriskType.caption(
              isPersian: isPersian,
              color: selected ? c.brandText : c.textPrimary,
              weight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
