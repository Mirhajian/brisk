import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/app_controller.dart';
import '../design/design_system.dart';
import 'settings_primitives.dart';

/// Top Profile & Account Switcher card used at the top of Desktop/Tablet left
/// rail and Mobile root Settings screen.
class SettingsProfileHeader extends StatefulWidget {
  const SettingsProfileHeader({
    super.key,
    required this.controller,
    required this.onOpenAccount,
    required this.onShowToast,
    this.compact = false,
  });

  final AppController controller;
  final VoidCallback onOpenAccount;
  final void Function(String message) onShowToast;
  final bool compact;

  @override
  State<SettingsProfileHeader> createState() => _SettingsProfileHeaderState();
}

class _SettingsProfileHeaderState extends State<SettingsProfileHeader> {
  bool _accountsExpanded = false;

  String _displayNameFor(AppController c) {
    final name = c.myProfile?.displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final uid = c.session?.userId ?? '';
    if (uid.startsWith('@')) {
      final colon = uid.indexOf(':');
      return colon > 1 ? uid.substring(1, colon) : uid.substring(1);
    }
    return c.strings.isRtl ? 'حساب کاربری' : 'Account';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final session = c.session;
    final displayName = _displayNameFor(c);
    final userId = session?.userId ?? '';
    final avatarUrl = c.myProfile?.avatarUrl;
    final avatarSeed = userId.isNotEmpty ? userId : displayName;
    final avatarBg = BriskAvatarHelper.toneFor(avatarSeed, colors);
    final initials = BriskAvatarHelper.initialsFor(displayName);
    final otherAccounts = c.accounts
        .where((a) => a.userId != session?.userId)
        .toList(growable: false);

    return SettingsGroupCard(
      children: [
        InkWell(
          onTap: widget.onOpenAccount,
          hoverColor: colors.surfaceHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                BriskAvatar(
                  initials: initials,
                  color: avatarBg,
                  size: widget.compact ? 48 : 42,
                  fontSize: widget.compact ? 18 : 15,
                  imageBytes: c.cachedAvatarBytes(avatarUrl),
                  imageKey: avatarUrl,
                  imageLoader: avatarUrl != null
                      ? () => c.getAvatarBytes(avatarUrl)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (userId.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BriskType.caption(
                              isPersian: false,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (userId.isNotEmpty)
                  IconButton(
                    tooltip: s.isRtl ? 'کپی شناسه' : 'Copy handle',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    icon: Icon(
                      LucideIcons.copy,
                      size: 14.5,
                      color: colors.textMuted,
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: userId));
                      widget.onShowToast(
                        s.isRtl ? 'شناسه کپی شد' : 'Handle copied',
                      );
                    },
                  ),
                Icon(
                  s.isRtl ? LucideIcons.chevronLeft : LucideIcons.chevronRight,
                  size: 16,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
        const SettingsDivider(indent: 14),
        InkWell(
          onTap: () => setState(() => _accountsExpanded = !_accountsExpanded),
          hoverColor: colors.surfaceHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(
                  LucideIcons.users,
                  size: 14.5,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    otherAccounts.isEmpty
                        ? (s.isRtl ? 'افزودن حساب' : 'Add account')
                        : BriskDigits.localize(
                            s.isRtl
                                ? 'تغییر حساب (${c.accounts.length})'
                                : 'Switch account (${c.accounts.length})',
                            isPersian: s.isRtl,
                          ),
                    style: BriskType.caption(
                      isPersian: s.isRtl,
                      color: colors.textSecondary,
                    ).copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                Icon(
                  _accountsExpanded
                      ? LucideIcons.chevronUp
                      : LucideIcons.chevronDown,
                  size: 15,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (_accountsExpanded) ...[
          const SettingsDivider(indent: 14),
          for (final acc in otherAccounts) ...[
            InkWell(
              onTap: () {
                setState(() => _accountsExpanded = false);
                c.switchAccount(acc.userId);
              },
              hoverColor: colors.surfaceHover,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Row(
                  children: [
                    BriskAvatar(
                      initials: BriskAvatarHelper.initialsFor(
                        acc.userId.replaceFirst('@', '').split(':').first,
                      ),
                      color: BriskAvatarHelper.toneFor(acc.userId, colors),
                      size: 28,
                      fontSize: 11,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          acc.userId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: false,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: s.isRtl ? 'حذف حساب' : 'Remove account',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      icon: Icon(
                        LucideIcons.trash2,
                        size: 13.5,
                        color: colors.textMuted,
                      ),
                      onPressed: () async {
                        final ok = await showSettingsConfirmDialog(
                          context,
                          title: s.isRtl
                              ? 'حذف این حساب از دستگاه؟'
                              : 'Remove account?',
                          message: s.isRtl
                              ? 'نشست ${acc.userId} از این دستگاه حذف می‌شود. برای دسترسی دوباره باید مجدداً وارد شوید.'
                              : 'The session for ${acc.userId} will be removed from this device. You will need to sign in again to access it.',
                          confirmLabel: s.isRtl ? 'حذف حساب' : 'Remove',
                          cancelLabel: s.cancel,
                          isPersian: s.isRtl,
                        );
                        if (!ok || !mounted) return;
                        await c.removeAccount(acc.userId);
                        if (mounted) {
                          widget.onShowToast(
                            s.isRtl ? 'حساب حذف شد' : 'Account removed',
                          );
                        }
                      },
                    ),
                    Icon(
                      LucideIcons.arrowLeftRight,
                      size: 13.5,
                      color: colors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            const SettingsDivider(indent: 52),
          ],
          InkWell(
            onTap: () {
              setState(() => _accountsExpanded = false);
              c.startAddAccount();
            },
            hoverColor: colors.surfaceHover,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  SettingsIconTile(
                    icon: LucideIcons.plus,
                    tone: SettingsIconTone.brand,
                    size: 26,
                    iconSize: 14,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    s.isRtl ? 'افزودن حساب جدید' : 'Add another account',
                    style: BriskType.caption(
                      isPersian: s.isRtl,
                      color: colors.brandText,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
