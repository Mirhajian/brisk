import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/presence_store.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../../widgets/user_profile_modal.dart';
import '../settings_primitives.dart';

/// Account & Profile Settings section.
class AccountSettingsSection extends StatefulWidget {
  const AccountSettingsSection({
    super.key,
    required this.controller,
    required this.onShowToast,
    required this.onOpenKeyBackup,
    this.popParentOnSignOut = false,
  });

  final AppController controller;
  final void Function(String message, {bool isError}) onShowToast;
  final VoidCallback onOpenKeyBackup;
  final bool popParentOnSignOut;

  @override
  State<AccountSettingsSection> createState() => _AccountSettingsSectionState();
}

class _AccountSettingsSectionState extends State<AccountSettingsSection> {
  static const int _maxBioChars = 140;

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _bioCtrl = TextEditingController();
  String? _syncedKey;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  void _syncControllers() {
    final c = widget.controller;
    final key =
        '${c.session?.userId ?? ''}|${c.myProfile?.displayName ?? ''}|${c.presenceStore.myBio}';
    if (_syncedKey == key) return;
    _syncedKey = key;
    final desiredName = c.myProfile?.displayName ?? '';
    if (_nameCtrl.text != desiredName) _nameCtrl.text = desiredName;
    final desiredBio = c.presenceStore.myBio;
    if (_bioCtrl.text != desiredBio) _bioCtrl.text = desiredBio;
  }

  Future<void> _saveProfile() async {
    final c = widget.controller;
    final s = c.strings;
    final nextName = _nameCtrl.text.trim();
    final nextBio = _bioCtrl.text.trim();
    setState(() => _saving = true);
    try {
      if (nextName.isNotEmpty &&
          nextName != (c.myProfile?.displayName ?? '').trim()) {
        await c.updateMyDisplayName(nextName);
      }
      if (nextBio != c.presenceStore.myBio.trim()) {
        await c.updateMyBio(nextBio);
      }
      _syncedKey = null;
      if (mounted) {
        widget.onShowToast(s.isRtl ? 'پروفایل ذخیره شد' : 'Profile saved');
      }
    } catch (_) {
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'ذخیره پروفایل ناموفق بود' : 'Could not save profile',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickAvatar() async {
    final c = widget.controller;
    final s = c.strings;
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    final lower = file.name.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
    setState(() => _saving = true);
    try {
      await c.updateMyAvatar(filePath: file.path, mimeType: mime);
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'تصویر پروفایل به‌روزرسانی شد' : 'Profile photo updated',
        );
      }
    } catch (_) {
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'بارگذاری تصویر ناموفق بود' : 'Could not upload photo',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removeAvatar() async {
    final c = widget.controller;
    final s = c.strings;
    final confirmed = await showSettingsConfirmDialog(
      context,
      title: s.isRtl ? 'حذف تصویر پروفایل؟' : 'Remove profile photo?',
      message: s.isRtl
          ? 'تصویر پروفایل شما حذف و حرف اول نامتان نمایش داده می‌شود.'
          : 'Your profile photo will be removed and replaced with your initials.',
      confirmLabel: s.isRtl ? 'حذف' : 'Remove',
      cancelLabel: s.cancel,
      isPersian: s.isRtl,
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    try {
      await c.removeMyAvatar();
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'تصویر پروفایل حذف شد' : 'Profile photo removed',
        );
      }
    } catch (_) {
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'حذف تصویر ناموفق بود' : 'Could not remove photo',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    widget.onShowToast('${widget.controller.strings.copied}: $label');
  }

  void _openStatusModal() {
    final c = widget.controller;
    final uid = c.session?.userId;
    if (uid == null) return;
    final displayName =
        (c.myProfile?.displayName?.trim().isNotEmpty ?? false)
            ? c.myProfile!.displayName!.trim()
            : uid.split(':').first.replaceFirst('@', '');
    showUserProfileModal(
      context: context,
      userId: uid,
      displayName: displayName,
      avatarUrl: c.myProfile?.avatarUrl,
      presence: c.presenceStore.myProfile,
      lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
      isOwnProfile: true,
      strings: c.strings,
      avatarLoader: c.getAvatarBytes,
      onBioSaved: c.updateMyBio,
      onStatusSaved: c.updateMyStatus,
      onActivitySaved: c.updateMyActivity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final session = c.session;
    final userId = session?.userId ?? '';
    final deviceId = session?.deviceId ?? '—';
    final serverName = session?.serverName ??
        Uri.tryParse(session?.homeserverUrl ?? '')?.host ??
        '—';
    final avatarUrl = c.myProfile?.avatarUrl;
    final fallbackName = userId.startsWith('@')
        ? userId.substring(1).split(':').first
        : (s.isRtl ? 'کاربر' : 'User');
    final displaySeed = userId.isNotEmpty ? userId : fallbackName;
    final initials = BriskAvatarHelper.initialsFor(
      (c.myProfile?.displayName?.trim().isNotEmpty ?? false)
          ? c.myProfile!.displayName!.trim()
          : fallbackName,
    );

    _syncControllers();
    final hasUnsaved =
        _nameCtrl.text.trim() != (c.myProfile?.displayName ?? '').trim() ||
            _bioCtrl.text.trim() != c.presenceStore.myBio.trim();
    final bioRemaining = (_maxBioChars - _bioCtrl.text.characters.length)
        .clamp(0, _maxBioChars);

    return ListenableBuilder(
      listenable: c.presenceStore,
      builder: (context, _) {
        final myStatus = [
          c.presenceStore.myStatusEmoji.trim(),
          c.presenceStore.myStatusText.trim(),
        ].where((t) => t.isNotEmpty).join(' ');
        final myActivity = c.presenceStore.myProfile != null
            ? formatActivitySubtitle(c.presenceStore.myProfile!, isRtl: s.isRtl)
            : null;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroupHeading(
              title: s.isRtl ? 'پروفایل' : 'Profile',
              isPersian: s.isRtl,
              trailing: hasUnsaved && session != null
                  ? BriskButton(
                      label: s.isRtl ? 'ذخیره تغییرات' : 'Save changes',
                      compact: true,
                      isPersian: s.isRtl,
                      onPressed: _saving ? null : _saveProfile,
                    )
                  : null,
            ),
            SettingsGroupCard(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: (_saving || session == null) ? null : _pickAvatar,
                      child: MouseRegion(
                        cursor: session == null
                            ? SystemMouseCursors.basic
                            : SystemMouseCursors.click,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            BriskAvatar(
                              initials: initials,
                              color:
                                  BriskAvatarHelper.toneFor(displaySeed, colors),
                              size: 64,
                              fontSize: 22,
                              imageBytes: c.cachedAvatarBytes(avatarUrl),
                              imageKey: avatarUrl,
                              imageLoader: avatarUrl != null
                                  ? () => c.getAvatarBytes(avatarUrl)
                                  : null,
                            ),
                            PositionedDirectional(
                              end: 0,
                              bottom: 0,
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: colors.brandPrimary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.surface1,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  LucideIcons.camera,
                                  size: 12,
                                  color: colors.brandOnPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _nameCtrl,
                            enabled: session != null && !_saving,
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) => _saveProfile(),
                            style: BriskType.body(
                              isPersian: s.isRtl,
                              color: colors.textPrimary,
                            ).copyWith(fontWeight: FontWeight.w600),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: colors.surface2,
                              hintText: s.isRtl ? 'نام نمایشی' : 'Display name',
                              hintStyle: BriskType.bodyCompact(
                                isPersian: s.isRtl,
                                color: colors.textMuted,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BriskRadius.sm,
                                borderSide:
                                    BorderSide(color: colors.borderSubtle),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BriskRadius.sm,
                                borderSide:
                                    BorderSide(color: colors.borderSubtle),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BriskRadius.sm,
                                borderSide: BorderSide(
                                  color: colors.brandPrimary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              InkWell(
                                onTap: (_saving || session == null)
                                    ? null
                                    : _pickAvatar,
                                child: Text(
                                  s.isRtl ? 'تغییر تصویر' : 'Change photo',
                                  style: BriskType.caption(
                                    isPersian: s.isRtl,
                                    color: colors.brandText,
                                  ).copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (avatarUrl != null && session != null)
                                InkWell(
                                  onTap: _saving ? null : _removeAvatar,
                                  child: Text(
                                    s.isRtl ? 'حذف تصویر' : 'Remove photo',
                                    style: BriskType.caption(
                                      isPersian: s.isRtl,
                                      color: colors.statusDangerText,
                                    ).copyWith(fontWeight: FontWeight.w500),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  s.isRtl ? 'بیوگرافی' : 'Bio',
                  style: BriskType.caption(
                    isPersian: s.isRtl,
                    color: colors.textSecondary,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _bioCtrl,
                  enabled: session != null && !_saving,
                  maxLines: 3,
                  minLines: 1,
                  maxLength: _maxBioChars,
                  onChanged: (_) => setState(() {}),
                  style: BriskType.bodyCompact(
                    isPersian: s.isRtl,
                    color: colors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    filled: true,
                    fillColor: colors.surface2,
                    hintText: s.isRtl
                        ? 'چند کلمه درباره خودتان بنویسید…'
                        : 'A few words about yourself…',
                    hintStyle: BriskType.bodyCompact(
                      isPersian: s.isRtl,
                      color: colors.textMuted,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    suffixIcon: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 10),
                      child: Align(
                        widthFactor: 1,
                        alignment: Alignment.center,
                        child: Text(
                          BriskDigits.localize(
                            '$bioRemaining',
                            isPersian: s.isRtl,
                          ),
                          style: BriskType.caption(
                            isPersian: s.isRtl,
                            color: bioRemaining < 20
                                ? colors.statusDangerText
                                : colors.textMuted,
                          ).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.sm,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.sm,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.sm,
                      borderSide: BorderSide(
                        color: colors.brandPrimary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SettingsGroupCard(
              children: [
                SettingsActionRow(
                  icon: LucideIcons.smile,
                  title: s.isRtl ? 'وضعیت و فعالیت' : 'Status & activity',
                  subtitle: myActivity ??
                      (myStatus.isNotEmpty
                          ? myStatus
                          : (s.isRtl
                              ? 'تنظیم وضعیت دلخواه یا فعالیت فعلی'
                              : 'Set a custom status or current activity')),
                  showChevron: true,
                  isPersian: s.isRtl,
                  onTap: session == null ? null : _openStatusModal,
                ),
              ],
            ),
            const SizedBox(height: 22),
            SettingsGroupHeading(
              title: s.isRtl ? 'جزئیات حساب' : 'Account details',
              isPersian: s.isRtl,
            ),
            SettingsGroupCard(
              children: [
                SettingsKeyValueRow(
                  icon: LucideIcons.atSign,
                  label: s.isRtl ? 'شناسه کاربری' : 'Username',
                  value: userId.isNotEmpty ? userId : '—',
                  isPersian: s.isRtl,
                  ltrValue: true,
                  onCopy: userId.isNotEmpty
                      ? () => _copy(
                            userId,
                            s.isRtl ? 'شناسه کاربری' : 'Username',
                          )
                      : null,
                ),
                const SettingsDivider(indent: 42),
                SettingsKeyValueRow(
                  icon: LucideIcons.smartphone,
                  label: s.isRtl ? 'شناسه دستگاه' : 'Device ID',
                  value: deviceId,
                  isPersian: s.isRtl,
                  ltrValue: true,
                  monospace: true,
                  onCopy: deviceId != '—'
                      ? () => _copy(
                            deviceId,
                            s.isRtl ? 'شناسه دستگاه' : 'Device ID',
                          )
                      : null,
                ),
                const SettingsDivider(indent: 42),
                SettingsKeyValueRow(
                  icon: LucideIcons.server,
                  label: s.isRtl ? 'سرور متصل' : 'Homeserver',
                  value: serverName,
                  isPersian: s.isRtl,
                  ltrValue: true,
                  onCopy: serverName != '—'
                      ? () => _copy(
                            serverName,
                            s.isRtl ? 'سرور متصل' : 'Homeserver',
                          )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 22),
            SettingsGroupCard(
              children: [
                SettingsActionRow(
                  icon: LucideIcons.logOut,
                  title: s.isRtl ? 'خروج از حساب' : 'Sign out',
                  subtitle: s.isRtl
                      ? 'پیش از خروج وضعیت پشتیبان کلید و پیام‌های ارسال‌نشده بررسی می‌شود.'
                      : 'Checks key backup and unsent messages before signing out.',
                  destructive: true,
                  isPersian: s.isRtl,
                  onTap: () => showSafeSignOutDialog(
                    context,
                    controller: c,
                    onOpenKeyBackup: widget.onOpenKeyBackup,
                    popParentOnConfirm: widget.popParentOnSignOut,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
