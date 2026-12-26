import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/localization.dart';
import '../core/theme.dart';
import '../core/wallpapers.dart';
import '../platform/sound_service.dart';
import '../services/app_lock_service.dart';
import '../services/devices_service.dart';
import '../services/group_call_layout.dart';
import '../services/matrix_service.dart';
import '../services/models.dart';
import '../services/presence_store.dart';
import '../state/app_controller.dart';
import 'widgets/brisk_confirm_dialog.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/brisk_toast.dart';
import 'widgets/connection_popover.dart' show showConnectionStatusPopover;
import 'widgets/motion.dart';
import 'widgets/user_profile_modal.dart';

enum SettingsCategory {
  account,
  appearance,
  folders,
  chat,
  notifications,
  privacy,
  calls,
  storage,
  language,
  about,
}

extension SettingsCategoryX on SettingsCategory {
  IconData get icon => switch (this) {
        SettingsCategory.account => Icons.person_outline_rounded,
        SettingsCategory.appearance => Icons.palette_outlined,
        SettingsCategory.folders => Icons.folder_outlined,
        SettingsCategory.chat => Icons.chat_bubble_outline_rounded,
        SettingsCategory.notifications => Icons.notifications_none_rounded,
        SettingsCategory.privacy => Icons.shield_outlined,
        SettingsCategory.calls => Icons.videocam_outlined,
        SettingsCategory.storage => Icons.storage_outlined,
        SettingsCategory.language => Icons.language_rounded,
        SettingsCategory.about => Icons.info_outline_rounded,
      };

  IconData get activeIcon => switch (this) {
        SettingsCategory.account => Icons.person_rounded,
        SettingsCategory.appearance => Icons.palette_rounded,
        SettingsCategory.folders => Icons.folder_rounded,
        SettingsCategory.chat => Icons.chat_bubble_rounded,
        SettingsCategory.notifications => Icons.notifications_rounded,
        SettingsCategory.privacy => Icons.shield_rounded,
        SettingsCategory.calls => Icons.videocam_rounded,
        SettingsCategory.storage => Icons.storage_rounded,
        SettingsCategory.language => Icons.language_rounded,
        SettingsCategory.about => Icons.info_rounded,
      };

  Color get badgeColor => switch (this) {
        SettingsCategory.account => const Color(0xFF3390EC),
        SettingsCategory.appearance => const Color(0xFF7B61FF),
        SettingsCategory.folders => const Color(0xFF34A8D8),
        SettingsCategory.chat => const Color(0xFF2EA67D),
        SettingsCategory.notifications => const Color(0xFFE5505E),
        SettingsCategory.privacy => const Color(0xFF5D768E),
        SettingsCategory.calls => const Color(0xFF34B36A),
        SettingsCategory.storage => const Color(0xFF29A19C),
        SettingsCategory.language => const Color(0xFFE59738),
        SettingsCategory.about => const Color(0xFF6B7FF2),
      };

  String label(AppStrings s) => switch (this) {
        SettingsCategory.account => s.isRtl ? 'حساب کاربری' : 'Account',
        SettingsCategory.appearance => s.appearance,
        SettingsCategory.folders => s.isRtl ? 'پوشه‌های گفتگو' : 'Chat Folders',
        SettingsCategory.chat => s.chatSettings,
        SettingsCategory.notifications => s.notifications,
        SettingsCategory.privacy => s.privacySecurity,
        SettingsCategory.calls => s.callsSettings,
        SettingsCategory.storage => s.dataStorage,
        SettingsCategory.language => s.languageLabel,
        SettingsCategory.about => s.aboutApp,
      };

  String subtitle(AppStrings s) => switch (this) {
        SettingsCategory.account =>
          s.isRtl ? 'پروفایل، حساب‌های متصل و خروج' : 'Profile, connected accounts & sign-out',
        SettingsCategory.appearance => s.isRtl
            ? 'تم‌ها، رنگ تاکیدی، پس‌زمینه و تایپوگرافی'
            : 'Themes, accent colors, wallpapers & typography',
        SettingsCategory.folders =>
          s.isRtl ? 'سفارشی‌سازی تب‌های پوشه در نوار کناری' : 'Customize sidebar conversation tabs',
        SettingsCategory.chat =>
          s.isRtl ? 'رفتار پیام‌نویس و میان‌برهای صفحه‌کلید' : 'Composer behavior & keyboard shortcuts',
        SettingsCategory.notifications => s.isRtl
            ? 'اعلان‌های دسکتاپ، زنگ پیام و آهنگ تماس'
            : 'Desktop alerts, chimes & call ringtones',
        SettingsCategory.privacy => s.isRtl
            ? 'نشست‌های فعال، رمزنگاری و حافظه امن محلی'
            : 'Active sessions, encryption & local storage',
        SettingsCategory.calls => s.isRtl
            ? 'موتور رسانه سخت‌افزاری و عیب‌یابی شبکه'
            : 'Hardware media engine & network diagnostics',
        SettingsCategory.storage =>
          s.isRtl ? 'بررسی و پاک‌سازی حافظه موقت رسانه' : 'Inspect and clear in-memory media cache',
        SettingsCategory.language =>
          s.isRtl ? 'زبان رابط کاربری و جهت نوشتار' : 'Interface language & text direction',
        SettingsCategory.about =>
          s.isRtl ? 'نسخه، معماری و مشخصات سرور' : 'Version, architecture & homeserver details',
      };
}

/// Non-secret summary extracted from a TURN server response.
@immutable
class _SafeTurnSummary {
  const _SafeTurnSummary({
    required this.uriCount,
    required this.ttlSeconds,
    required this.hasStun,
    required this.hasTurn,
    required this.hasTurns,
  });

  final int uriCount;
  final int ttlSeconds;
  final bool hasStun;
  final bool hasTurn;
  final bool hasTurns;
}

Future<void> showSettingsDialog(
  BuildContext context,
  AppController controller, {
  SettingsCategory initialCategory = SettingsCategory.account,
}) {
  final duration = controller.animationsEnabled
      ? const Duration(milliseconds: 220)
      : Duration.zero;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: controller.strings.close,
    barrierColor: Colors.black.withValues(alpha: 0.48),
    transitionDuration: duration,
    pageBuilder: (dialogContext, _, _) {
      return _SettingsDialog(
        controller: controller,
        initialCategory: initialCategory,
      );
    },
    transitionBuilder: (_, animation, _, child) {
      if (!controller.animationsEnabled) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Full-pane split Settings view where categories occupy the left sidebar
/// column and the active Settings page fills the right main chat panel.
class InlineSettingsWorkspace extends StatelessWidget {
  const InlineSettingsWorkspace({
    super.key,
    required this.controller,
    this.initialCategory = SettingsCategory.appearance,
    this.sidebarWidth = 304,
    this.onClose,
    this.onRegisterBackHandler,
    this.bottomOverlay,
  });

  final AppController controller;
  final SettingsCategory initialCategory;
  final double sidebarWidth;
  final VoidCallback? onClose;
  final ValueChanged<bool Function()?>? onRegisterBackHandler;
  final Widget? bottomOverlay;

  @override
  Widget build(BuildContext context) {
    return _SettingsDialog(
      controller: controller,
      initialCategory: initialCategory,
      inline: true,
      inlineSidebarWidth: sidebarWidth,
      onClose: onClose,
      onRegisterBackHandler: onRegisterBackHandler,
      bottomOverlay: bottomOverlay,
    );
  }
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({
    required this.controller,
    this.initialCategory = SettingsCategory.account,
    this.inline = false,
    this.inlineSidebarWidth = 304,
    this.onClose,
    this.onRegisterBackHandler,
    this.bottomOverlay,
  });

  final AppController controller;
  final SettingsCategory initialCategory;
  final bool inline;
  final double inlineSidebarWidth;
  final VoidCallback? onClose;
  final ValueChanged<bool Function()?>? onRegisterBackHandler;
  final Widget? bottomOverlay;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _devicesService = DevicesService();

  bool get _isNonMacDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);
  bool get _reserveTopInset => !_isNonMacDesktop;

  late SettingsCategory _category;
  bool _narrowShowDetail = false;
  List<MatrixDeviceSession>? _cachedDevices;
  String? _cachedDevicesSessionKey;

  bool _handleBack() {
    if (_narrowShowDetail) {
      setState(() => _narrowShowDetail = false);
      return true;
    }
    return false;
  }

  void _handleOpenEncryptionSettings() {
    if (!mounted) return;
    setState(() {
      _category = SettingsCategory.privacy;
      _narrowShowDetail = true;
    });
  }

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
    widget.onRegisterBackHandler?.call(_handleBack);
    widget.controller.onOpenEncryptionSettings ??= _handleOpenEncryptionSettings;
  }

  @override
  void didUpdateWidget(covariant _SettingsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory) {
      _category = widget.initialCategory;
    }
    if (oldWidget.onRegisterBackHandler != widget.onRegisterBackHandler) {
      oldWidget.onRegisterBackHandler?.call(null);
      widget.onRegisterBackHandler?.call(_handleBack);
    }
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller.onOpenEncryptionSettings ==
          _handleOpenEncryptionSettings) {
        oldWidget.controller.onOpenEncryptionSettings = null;
      }
      widget.controller.onOpenEncryptionSettings ??= _handleOpenEncryptionSettings;
    }
  }
  bool _refreshingEncryption = false;
  bool _checkingTurn = false;
  _SafeTurnSummary? _turnSummary;
  String? _turnError;
  bool _checkingRtc = false;
  bool _updatingProfile = false;
  MatrixRtcDiscovery? _rtcResult;
  String? _rtcError;
  final TextEditingController _settingsSearchCtrl = TextEditingController();
  String _settingsSearchQuery = '';
  final TextEditingController _profileNameCtrl = TextEditingController();
  final TextEditingController _profileBioCtrl = TextEditingController();
  String? _profileSyncedKey;
  static const int _kMaxBioChars = 140;

  @override
  void dispose() {
    widget.onRegisterBackHandler?.call(null);
    if (widget.controller.onOpenEncryptionSettings ==
        _handleOpenEncryptionSettings) {
      widget.controller.onOpenEncryptionSettings = null;
    }
    _settingsSearchCtrl.dispose();
    _profileNameCtrl.dispose();
    _profileBioCtrl.dispose();
    super.dispose();
  }

  void _syncProfileControllersIfNeeded() {
    final c = widget.controller;
    final key = '${c.session?.userId ?? ''}|${c.myProfile?.displayName ?? ''}|${c.presenceStore.myBio}';
    if (_profileSyncedKey == key) return;
    _profileSyncedKey = key;
    final desiredName = c.myProfile?.displayName ?? '';
    if (_profileNameCtrl.text != desiredName) {
      _profileNameCtrl.text = desiredName;
    }
    final desiredBio = c.presenceStore.myBio;
    if (_profileBioCtrl.text != desiredBio) {
      _profileBioCtrl.text = desiredBio;
    }
  }

  Future<void> _saveProfileInline() async {
    final c = widget.controller;
    final s = c.strings;
    final nextName = _profileNameCtrl.text.trim();
    final nextBio = _profileBioCtrl.text.trim();
    setState(() => _updatingProfile = true);
    try {
      if (nextName.isNotEmpty && nextName != (c.myProfile?.displayName ?? '').trim()) {
        await c.updateMyDisplayName(nextName);
      }
      if (nextBio != c.presenceStore.myBio.trim()) {
        await c.updateMyBio(nextBio);
      }
      _profileSyncedKey = null;
      if (mounted) {
        _showSnack(s.isRtl ? 'پروفایل ذخیره شد' : 'Profile saved');
      }
    } catch (e) {
      if (mounted) {
        _showSnack(
          s.isRtl ? 'ذخیره ناموفق بود' : 'Could not save profile',
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _updatingProfile = false);
    }
  }

  void _showQrHandleDialog(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final uid = c.session?.userId ?? '@user:example.com';
    final displayName = c.myProfile?.displayName ?? uid.split(':').first.replaceFirst('@', '');
    final initials = displayName.trim().isEmpty
        ? '?'
        : String.fromCharCodes(displayName.trim().runes.take(2)).toUpperCase();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: BriskGlassSurface(
          borderRadius: BorderRadius.circular(22),
          blurSigma: 24,
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          child: SizedBox(
            width: 280,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BriskAvatar(
                  initials: initials,
                  color: p.accent,
                  size: 64,
                  fontSize: 22,
                  imageBytes: c.cachedAvatarBytes(c.myProfile?.avatarUrl),
                  imageKey: c.myProfile?.avatarUrl,
                  imageLoader: c.myProfile?.avatarUrl != null
                      ? () => c.getAvatarBytes(c.myProfile!.avatarUrl!)
                      : null,
                ),
                const SizedBox(height: 12),
                Text(
                  displayName,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF141C24),
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  uid,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: p.accent,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: 148,
                  height: 148,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.14),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.qr_code_2_rounded,
                    size: 124,
                    color: p.accent,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: Text(s.isRtl ? 'کپی شناسه' : 'Copy ID'),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: uid));
                          Navigator.of(ctx).pop();
                          _showSnack(s.copied);
                        },
                      ),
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

  String? _sessionCacheKey(SessionInfo? session) {
    if (session == null) return null;
    return '${session.homeserverUrl}|${session.userId}|${session.deviceId}';
  }

  void _handleDevicesUpdated(SessionInfo session, List<MatrixDeviceSession> devices) {
    if (!mounted) return;
    setState(() {
      _cachedDevicesSessionKey = _sessionCacheKey(session);
      _cachedDevices = List<MatrixDeviceSession>.unmodifiable(devices);
    });
  }

  Future<void> _pickAndUploadAvatar() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Images', extensions: ['png', 'jpg', 'jpeg', 'webp']),
      ],
    );
    if (file == null) return;
    setState(() => _updatingProfile = true);
    try {
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.jpg') || lower.endsWith('.jpeg')
          ? 'image/jpeg'
          : (lower.endsWith('.webp') ? 'image/webp' : 'image/png');
      await widget.controller.updateMyAvatar(filePath: file.path, mimeType: mime);
      if (mounted) _showSnack('Profile photo updated', icon: Icons.check_circle_outline_rounded);
    } catch (e) {
      if (mounted) _showSnack('Avatar upload failed: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _updatingProfile = false);
    }
  }

  Future<void> _removeAvatar() async {
    final s = widget.controller.strings;
    final confirmed = await showBriskDeleteConfirmDialog(
      context,
      title: s.isRtl ? 'حذف تصویر پروفایل؟' : 'Remove profile photo?',
      message: s.isRtl
          ? 'تصویر پروفایل شما حذف خواهد شد.'
          : 'Your current profile photo will be removed.',
      confirmLabel: s.isRtl ? 'حذف' : 'Remove',
      cancelLabel: s.isRtl ? 'لغو' : 'Cancel',
      destructive: true,
      isRtl: s.isRtl,
    );
    if (!confirmed || !mounted) return;
    setState(() => _updatingProfile = true);
    try {
      await widget.controller.removeMyAvatar();
      if (mounted) _showSnack('Profile photo removed');
    } catch (e) {
      if (mounted) _showSnack('Failed to remove photo: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _updatingProfile = false);
    }
  }

  Future<void> _editDisplayName() async {
    final ctrl = TextEditingController(text: widget.controller.myProfile?.displayName ?? '');
    final s = widget.controller.strings;
    final p = context.palette;
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.sidebarBg,
        title: Text(s.isRtl ? 'نام نمایشی' : 'Display name'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
          decoration: InputDecoration(
            hintText: s.isRtl ? 'نام خود را وارد کنید' : 'Enter display name',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(s.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: Text(s.isRtl ? 'ذخیره' : 'Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null) return;
    setState(() => _updatingProfile = true);
    try {
      await widget.controller.updateMyDisplayName(next);
      if (mounted) _showSnack('Display name updated');
    } catch (e) {
      if (mounted) _showSnack('Failed to update name: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _updatingProfile = false);
    }
  }

  void _selectCategory(SettingsCategory next, {bool openNarrowDetail = false}) {
    setState(() {
      _category = next;
      if (openNarrowDetail) _narrowShowDetail = true;
    });
  }

  void _showSnack(String message, {IconData icon = Icons.check_circle_outline_rounded}) {
    final kind = icon == Icons.error_outline_rounded
        ? BriskToastKind.error
        : icon == Icons.warning_amber_rounded
            ? BriskToastKind.warning
            : BriskToastKind.success;
    BriskToast.show(context, message: message, kind: kind);
  }

  Future<void> _copyText(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _showSnack('${widget.controller.strings.copied}: $label', icon: Icons.copy_rounded);
  }

  Future<void> _confirmSignOut() async {
    final s = widget.controller.strings;
    final p = BriskPalette.forPreset(
      widget.controller.themePreset,
      widget.controller.accent.color,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: AlertDialog(
          backgroundColor: p.sidebarBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.divider),
          ),
          title: Text(
            s.isRtl ? 'خروج از حساب کاربری؟' : 'Sign out of Brisk?',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          content: Text(
            s.isRtl
                ? 'نشست شما از این دستگاه حذف می‌شود و برای ادامه باید دوباره وارد شوید.'
                : 'Your session will be removed from this device. You can sign back in anytime.',
            style: TextStyle(fontSize: 13, color: p.mutedText, height: 1.45),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(s.cancel),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFD9534F),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(s.signOut),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    Navigator.of(context).pop();
    await widget.controller.logout();
  }

  Future<void> _refreshEncryption() async {
    if (_refreshingEncryption) return;
    setState(() => _refreshingEncryption = true);
    try {
      await widget.controller.refreshEncryptionStatus();
      if (mounted) {
        _showSnack(
          widget.controller.strings.isRtl
              ? 'وضعیت رمزنگاری به‌روزرسانی شد'
              : 'Encryption status refreshed',
          icon: Icons.verified_user_outlined,
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingEncryption = false);
    }
  }

  Future<void> _checkTurnServer() async {
    if (_checkingTurn) return;
    setState(() {
      _checkingTurn = true;
      _turnError = null;
    });
    try {
      final info = await widget.controller.matrixService.fetchTurnServer();
      // Keep only non-secret metadata; never store or display credentials.
      final summary = _SafeTurnSummary(
        uriCount: info.uris.length,
        ttlSeconds: info.ttlSeconds,
        hasStun: info.uris.any((u) => u.startsWith('stun:')),
        hasTurn: info.uris.any((u) => u.startsWith('turn:')),
        hasTurns: info.uris.any((u) => u.startsWith('turns:')),
      );
      if (mounted) setState(() => _turnSummary = summary);
    } catch (e) {
      if (mounted) setState(() => _turnError = e.toString());
    } finally {
      if (mounted) setState(() => _checkingTurn = false);
    }
  }

  Future<void> _checkRtcSupport() async {
    if (_checkingRtc) return;
    setState(() {
      _checkingRtc = true;
      _rtcError = null;
    });
    try {
      final result = await widget.controller.matrixService.checkMatrixRtcSupport();
      if (mounted) setState(() => _rtcResult = result);
    } catch (e) {
      if (mounted) setState(() => _rtcError = e.toString());
    } finally {
      if (mounted) setState(() => _checkingRtc = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.strings;
        final resolvedTheme = BriskTheme.build(
          c.themePreset.brightness,
          c.accent,
          preset: c.themePreset,
        );
        final p = resolvedTheme.extension<BriskPalette>()!;
        final isDark = c.themePreset.brightness == Brightness.dark;
        if (widget.inline) {
          return Theme(
            data: resolvedTheme,
            child: Directionality(
              textDirection: s.direction,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 600.0;
                  final sidebarW = widget.inlineSidebarWidth.clamp(240.0, 380.0);
                  return ScaffoldMessenger(
                    key: _messengerKey,
                    child: Scaffold(
                      backgroundColor: p.chatBg,
                      body: isWide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: sidebarW,
                                  child: Stack(
                                    children: [
                                      _buildSidebar(p, s, isDark, fillWidth: true),
                                      if (widget.bottomOverlay != null)
                                        Positioned(
                                          bottom: 14,
                                          left: 0,
                                          right: 0,
                                          child: Center(child: widget.bottomOverlay!),
                                        ),
                                    ],
                                  ),
                                ),
                                VerticalDivider(width: 1, thickness: 1, color: p.divider),
                                Expanded(
                                  child: _buildDetailColumn(
                                    p,
                                    s,
                                    isDark,
                                    true,
                                    onCloseOverride: widget.onClose,
                                  ),
                                ),
                              ],
                            )
                          : _narrowShowDetail
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Container(
                                      color: p.sidebarBg,
                                      padding: EdgeInsets.fromLTRB(
                                        8,
                                        _reserveTopInset ? 32 : 8,
                                        8,
                                        8,
                                      ),
                                      child: Row(
                                        children: [
                                          IconButton(
                                            tooltip: s.back,
                                            icon: Icon(
                                              s.isRtl
                                                  ? Icons.arrow_forward_ios_rounded
                                                  : Icons.arrow_back_ios_new_rounded,
                                              size: 16,
                                              color: p.accent,
                                            ),
                                            onPressed: () =>
                                                setState(() => _narrowShowDetail = false),
                                          ),
                                          Text(
                                            _category.label(s),
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: isDark ? Colors.white : const Color(0xFF1A1F24),
                                            ),
                                          ),
                                          const Spacer(),
                                          if (widget.onClose != null)
                                            IconButton(
                                              tooltip: s.close,
                                              icon: const Icon(Icons.close_rounded, size: 18),
                                              onPressed: widget.onClose,
                                            ),
                                        ],
                                      ),
                                    ),
                                    Divider(height: 1, thickness: 1, color: p.divider),
                                    Expanded(
                                      child: _buildDetailColumn(
                                        p,
                                        s,
                                        isDark,
                                        false,
                                        onCloseOverride: widget.onClose,
                                      ),
                                    ),
                                  ],
                                )
                              : Stack(
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        _buildCompactHeader(
                                          p,
                                          s,
                                          isDark,
                                          onCloseOverride: widget.onClose,
                                          showTopSafeArea: _reserveTopInset,
                                        ),
                                        Divider(height: 1, thickness: 1, color: p.divider),
                                        Expanded(
                                          child: _buildSidebar(
                                            p,
                                            s,
                                            isDark,
                                            fillWidth: true,
                                            openNarrowDetail: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (widget.bottomOverlay != null)
                                      Positioned(
                                        bottom: 14,
                                        left: 0,
                                        right: 0,
                                        child: Center(child: widget.bottomOverlay!),
                                      ),
                                  ],
                                ),
                    ),
                  );
                },
              ),
            ),
          );
        }

        final mediaSize = MediaQuery.sizeOf(context);
        final maxDialogWidth = (mediaSize.width - 32).clamp(280.0, 780.0);
        final maxDialogHeight = (mediaSize.height - 40).clamp(320.0, 560.0);
        final isWide = maxDialogWidth >= 680.0;

        return Theme(
          data: resolvedTheme,
          child: Directionality(
            textDirection: s.direction,
            child: CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    Navigator.of(context).pop(),
              },
              child: Focus(
                autofocus: true,
                child: ScaffoldMessenger(
                  key: _messengerKey,
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    body: Stack(
                      children: [
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.of(context).pop(),
                            child: const SizedBox.expand(),
                          ),
                        ),
                        Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxDialogWidth,
                              maxHeight: maxDialogHeight,
                            ),
                            child: BriskGlassSurface(
                              borderRadius: BorderRadius.circular(18),
                              blurSigma: 26,
                              tint: p.chatBg,
                              opacity: isDark ? 0.88 : 0.92,
                              borderColor: isDark
                                  ? Colors.white.withValues(alpha: 0.12)
                                  : Colors.black.withValues(alpha: 0.10),
                              borderWidth: 1.0,
                              shadows: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.18),
                                  blurRadius: 38,
                                  offset: const Offset(0, 16),
                                ),
                              ],
                              child: SizedBox(
                                width: maxDialogWidth,
                                height: maxDialogHeight,
                                child: isWide
                                    ? Row(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          _buildSidebar(p, s, isDark),
                                          VerticalDivider(width: 1, thickness: 1, color: p.divider),
                                          Expanded(child: _buildDetailColumn(p, s, isDark, isWide)),
                                        ],
                                      )
                                    : Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          _buildCompactHeader(p, s, isDark),
                                          _buildHorizontalStrip(p, s, isDark),
                                          Divider(height: 1, thickness: 1, color: p.divider),
                                          Expanded(child: _buildDetailColumn(p, s, isDark, isWide)),
                                        ],
                                      ),
                              ),
                            ),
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
      },
    );
  }

  Widget _buildSidebar(
    BriskPalette p,
    AppStrings s,
    bool isDark, {
    bool fillWidth = false,
    bool openNarrowDetail = false,
  }) {
    final c = widget.controller;
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final q = _settingsSearchQuery.trim().toLowerCase();
    final isRichList = fillWidth || openNarrowDetail;
    final uid = c.session?.userId ?? '';
    final displayName = c.myProfile?.displayName?.trim().isNotEmpty == true
        ? c.myProfile!.displayName!.trim()
        : uid.split(':').first.replaceFirst('@', '');
    final avatarUrl = c.myProfile?.avatarUrl;
    final initials = displayName.isEmpty
        ? '?'
        : String.fromCharCodes(displayName.runes.take(2)).toUpperCase();
    final otherAccounts = c.accounts.where((a) => a.userId != uid).toList();
    final connLabel = switch (c.syncState) {
      SyncConnectionState.syncing => s.isRtl ? 'متصل' : 'Connected',
      SyncConnectionState.connecting => s.isRtl ? 'در حال اتصال…' : 'Connecting…',
      SyncConnectionState.error => s.isRtl ? 'خطا' : 'Issue',
      SyncConnectionState.disconnected => s.isRtl ? 'آفلاین' : 'Offline',
    };
    final connColor = switch (c.syncState) {
      SyncConnectionState.syncing => const Color(0xFF34C759),
      SyncConnectionState.connecting => const Color(0xFFF5A623),
      SyncConnectionState.error => const Color(0xFFFF5F6D),
      SyncConnectionState.disconnected => p.mutedText,
    };
    final cachedDevices = _cachedDevices;
    final deviceCountText =
        _cachedDevicesSessionKey == _sessionCacheKey(c.session) &&
                cachedDevices != null &&
                cachedDevices.isNotEmpty
            ? '${cachedDevices.length}'
            : null;
    final groupBg = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.045), p.sidebarBg)
        : Colors.white;
    final borderCol = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.06);

    bool matchesQuery(String label, [String extra = '']) {
      if (q.isEmpty) return true;
      return label.toLowerCase().contains(q) || extra.toLowerCase().contains(q);
    }

    Widget groupCard(List<Widget> rows) {
      if (rows.isEmpty) return const SizedBox.shrink();
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: groupBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderCol, width: 0.7),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              rows[i],
              if (i < rows.length - 1)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: isRichList ? 54 : 46,
                    end: 12,
                  ),
                  child: Divider(height: 0.6, thickness: 0.6, color: p.divider),
                ),
            ],
          ],
        ),
      );
    }

    Widget settingsRow({
      required IconData icon,
      required Color badgeColor,
      required String label,
      String? trailingValue,
      Color? trailingColor,
      bool selected = false,
      required VoidCallback onTap,
    }) {
      return _SettingsRowTile(
        icon: icon,
        badgeColor: badgeColor,
        label: label,
        trailingValue: trailingValue,
        trailingColor: trailingColor,
        selected: selected,
        palette: p,
        isDark: isDark,
        showChevron: isRichList,
        onTap: onTap,
      );
    }

    final group1 = <Widget>[
      if (matchesQuery(s.isRtl ? 'اتصال و سرور' : 'Connection', 'proxy server sync'))
        Builder(
          builder: (rowCtx) => settingsRow(
            icon: Icons.verified_user_rounded,
            badgeColor: const Color(0xFF34C759),
            label: s.isRtl ? 'اتصال و سرور' : 'Connection',
            trailingValue: connLabel,
            trailingColor: connColor,
            onTap: () {
              final box = rowCtx.findRenderObject() as RenderBox?;
              final pos = box != null
                  ? box.localToGlobal(Offset(box.size.width / 2, box.size.height))
                  : const Offset(220, 180);
              showConnectionStatusPopover(
                context: context,
                anchor: pos,
                controller: c,
              );
            },
          ),
        ),
    ];

    final group2 = <Widget>[
      if (matchesQuery(s.isRtl ? 'عمومی' : 'General', 'chat settings bubbles wallpaper'))
        settingsRow(
          icon: Icons.settings_rounded,
          badgeColor: const Color(0xFF8E8E93),
          label: s.isRtl ? 'عمومی' : 'General',
          selected: !openNarrowDetail && _category == SettingsCategory.chat,
          onTap: () => _selectCategory(
            SettingsCategory.chat,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'اعلان‌ها و صدا' : 'Notifications and Sounds', 'sound ringtone mute'))
        settingsRow(
          icon: Icons.notifications_rounded,
          badgeColor: const Color(0xFFFF453A),
          label: s.isRtl ? 'اعلان‌ها و صدا' : 'Notifications and Sounds',
          selected: !openNarrowDetail && _category == SettingsCategory.notifications,
          onTap: () => _selectCategory(
            SettingsCategory.notifications,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'حریم خصوصی و امنیت' : 'Privacy & Security', 'privacy lock passcode touch id windows hello e2ee last seen'))
        settingsRow(
          icon: Icons.lock_rounded,
          badgeColor: const Color(0xFF0A84FF),
          label: s.isRtl ? 'حریم خصوصی و امنیت' : 'Privacy & Security',
          selected: !openNarrowDetail && _category == SettingsCategory.privacy,
          onTap: () => _selectCategory(
            SettingsCategory.privacy,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'داده‌ها و حافظه' : 'Data and Storage', 'cache media downloads'))
        settingsRow(
          icon: Icons.storage_rounded,
          badgeColor: const Color(0xFF30D158),
          label: s.isRtl ? 'داده‌ها و حافظه' : 'Data and Storage',
          selected: !openNarrowDetail && _category == SettingsCategory.storage,
          onTap: () => _selectCategory(
            SettingsCategory.storage,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'نشست‌های فعال' : 'Active Sessions', 'devices sessions'))
        settingsRow(
          icon: Icons.laptop_mac_rounded,
          badgeColor: const Color(0xFFFF9F0A),
          label: s.isRtl ? 'نشست‌های فعال' : 'Active Sessions',
          trailingValue: deviceCountText,
          onTap: () => _selectCategory(
            SettingsCategory.privacy,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'پوشه‌های گفتگو' : 'Chat Folders', 'tabs folders'))
        settingsRow(
          icon: Icons.folder_rounded,
          badgeColor: const Color(0xFF32ADE6),
          label: s.isRtl ? 'پوشه‌های گفتگو' : 'Chat Folders',
          selected: !openNarrowDetail && _category == SettingsCategory.folders,
          onTap: () => _selectCategory(
            SettingsCategory.folders,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'ظاهر' : 'Appearance', 'theme accent dark light colors'))
        settingsRow(
          icon: Icons.brush_rounded,
          badgeColor: const Color(0xFF5AC8FA),
          label: s.isRtl ? 'ظاهر' : 'Appearance',
          selected: !openNarrowDetail && _category == SettingsCategory.appearance,
          onTap: () => _selectCategory(
            SettingsCategory.appearance,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'تماس و ویدیو' : 'Calls & Video', 'camera mic turn webrtc'))
        settingsRow(
          icon: Icons.videocam_rounded,
          badgeColor: const Color(0xFF34C759),
          label: s.isRtl ? 'تماس و ویدیو' : 'Calls & Video',
          selected: !openNarrowDetail && _category == SettingsCategory.calls,
          onTap: () => _selectCategory(
            SettingsCategory.calls,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
      if (matchesQuery(s.isRtl ? 'زبان' : 'Language', 'english persian rtl fa en'))
        settingsRow(
          icon: Icons.language_rounded,
          badgeColor: const Color(0xFFBF5AF2),
          label: s.isRtl ? 'زبان' : 'Language',
          trailingValue: s.isRtl ? 'فارسی' : 'English',
          selected: !openNarrowDetail && _category == SettingsCategory.language,
          onTap: () => _selectCategory(
            SettingsCategory.language,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
    ];

    final group3 = <Widget>[
      if (matchesQuery(s.isRtl ? 'درباره Brisk' : 'About Brisk', 'version info matrix'))
        settingsRow(
          icon: Icons.info_rounded,
          badgeColor: const Color(0xFF5E5CE6),
          label: s.isRtl ? 'درباره Brisk' : 'About Brisk',
          selected: !openNarrowDetail && _category == SettingsCategory.about,
          onTap: () => _selectCategory(
            SettingsCategory.about,
            openNarrowDetail: openNarrowDetail,
          ),
        ),
    ];

    return Container(
      width: fillWidth ? double.infinity : 272,
      color: p.sidebarBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!openNarrowDetail)
            Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                fillWidth ? (_reserveTopInset ? 32 : 10) : 14,
                12,
                8,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: s.isRtl ? 'کد QR و شناسه' : 'QR & Handle',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.qr_code_2_rounded, size: 20, color: p.accent),
                    onPressed: () => _showQrHandleDialog(context),
                  ),
                  Expanded(
                    child: Text(
                      s.settings,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: p.accent,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _selectCategory(
                      SettingsCategory.account,
                      openNarrowDetail: openNarrowDetail,
                    ),
                    child: Text(
                      s.isRtl ? 'ویرایش' : 'Edit',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            child: SizedBox(
              height: 36,
              child: TextField(
                controller: _settingsSearchCtrl,
                onChanged: (v) => setState(() => _settingsSearchQuery = v),
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: s.isRtl ? 'جستجو' : 'Search',
                  hintStyle: TextStyle(fontSize: 13, color: p.mutedText),
                  prefixIcon: Icon(Icons.search_rounded, size: 17, color: p.mutedText),
                  suffixIcon: _settingsSearchQuery.isNotEmpty
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(Icons.close_rounded, size: 15, color: p.mutedText),
                          onPressed: () {
                            _settingsSearchCtrl.clear();
                            setState(() => _settingsSearchQuery = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: p.searchFill,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(12, 2, 12, fillWidth ? 92 : 18),
              children: [
                if (q.isEmpty) ...[
                  // Profile hero + accounts switcher card
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: groupBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: borderCol, width: 0.7),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        InkWell(
                          onTap: () => _selectCategory(
                            SettingsCategory.account,
                            openNarrowDetail: openNarrowDetail,
                          ),
                          child: Container(
                            color: (!openNarrowDetail && _category == SettingsCategory.account)
                                ? p.accent.withValues(alpha: isDark ? 0.28 : 0.14)
                                : Colors.transparent,
                            padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
                            child: Row(
                              children: [
                                BriskAvatar(
                                  initials: initials,
                                  color: p.accent,
                                  size: 56,
                                  fontSize: 20,
                                  showStatusDot: false,
                                  imageBytes: c.cachedAvatarBytes(avatarUrl),
                                  imageKey: avatarUrl,
                                  imageLoader: avatarUrl != null
                                      ? () => c.getAvatarBytes(avatarUrl)
                                      : null,
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w700,
                                          color: primaryText,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Directionality(
                                        textDirection: TextDirection.ltr,
                                        child: Text(
                                          uid,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12.5, color: p.mutedText),
                                        ),
                                      ),
                                      if (c.session?.serverName != null) ...[
                                        const SizedBox(height: 1),
                                        Text(
                                          c.session!.serverName,
                                          style: TextStyle(fontSize: 11.5, color: p.accent),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Icon(
                                  s.isRtl
                                      ? Icons.chevron_left_rounded
                                      : Icons.chevron_right_rounded,
                                  size: 20,
                                  color: p.mutedText.withValues(alpha: 0.65),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 54, end: 12),
                          child: Divider(height: 0.6, thickness: 0.6, color: p.divider),
                        ),
                        InkWell(
                          onTap: _updatingProfile ? null : _pickAndUploadAvatar,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                            child: Row(
                              children: [
                                Icon(Icons.add_a_photo_outlined, size: 19, color: p.accent),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    s.isRtl ? 'تنظیم تصویر پروفایل' : 'Set Profile Photo',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.8,
                                      fontWeight: FontWeight.w500,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        for (final acct in otherAccounts) ...[
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 54, end: 12),
                            child: Divider(height: 0.6, thickness: 0.6, color: p.divider),
                          ),
                          InkWell(
                            onTap: () => c.switchAccount(acct.userId),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              child: Row(
                                children: [
                                  BriskAvatar(
                                    initials: acct.userId
                                        .replaceFirst('@', '')
                                        .split(':')
                                        .first
                                        .runes
                                        .take(2)
                                        .map(String.fromCharCode)
                                        .join()
                                        .toUpperCase(),
                                    color: const Color(0xFFE08B3E),
                                    size: 28,
                                    fontSize: 11,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      acct.userId.split(':').first.replaceFirst('@', ''),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.8,
                                        fontWeight: FontWeight.w500,
                                        color: primaryText,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    s.isRtl ? 'تغییر' : 'Switch',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: p.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 54, end: 12),
                          child: Divider(height: 0.6, thickness: 0.6, color: p.divider),
                        ),
                        InkWell(
                          onTap: c.startAddAccount,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                            child: Row(
                              children: [
                                Icon(Icons.person_add_outlined, size: 19, color: p.accent),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    s.isRtl ? 'افزودن حساب کاربری' : 'Add Account',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.8,
                                      fontWeight: FontWeight.w500,
                                      color: p.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                groupCard(group1),
                groupCard(group2),
                groupCard(group3),
                if (q.isNotEmpty && group1.isEmpty && group2.isEmpty && group3.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        s.isRtl ? 'موردی یافت نشد' : 'No matching settings',
                        style: TextStyle(fontSize: 13, color: p.mutedText),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactHeader(
    BriskPalette p,
    AppStrings s,
    bool isDark, {
    VoidCallback? onCloseOverride,
    bool showTopSafeArea = false,
  }) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    return Container(
      color: p.sidebarBg,
      padding: EdgeInsets.fromLTRB(10, showTopSafeArea ? 32 : 10, 10, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: s.isRtl ? 'کد QR و شناسه' : 'QR & Handle',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.qr_code_2_rounded, size: 20, color: p.accent),
            onPressed: () => _showQrHandleDialog(context),
          ),
          Expanded(
            child: Text(
              s.settings,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: primaryText,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: p.accent,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => _selectCategory(
              SettingsCategory.account,
              openNarrowDetail: true,
            ),
            child: Text(
              s.isRtl ? 'ویرایش' : 'Edit',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          if (onCloseOverride == null)
            IconButton(
              tooltip: s.close,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }

  Widget _buildHorizontalStrip(BriskPalette p, AppStrings s, bool isDark) {
    return Container(
      height: 46,
      color: p.sidebarBg,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: SettingsCategory.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final cat = SettingsCategory.values[index];
          final selected = _category == cat;
          final fg = selected
              ? p.accent
              : (isDark ? Colors.white.withValues(alpha: 0.78) : const Color(0xFF334155));
          return Material(
            color: selected ? p.accent.withValues(alpha: isDark ? 0.18 : 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _selectCategory(cat),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(selected ? cat.activeIcon : cat.icon, size: 16, color: fg),
                    const SizedBox(width: 6),
                    Text(
                      cat.label(s),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDetailColumn(
    BriskPalette p,
    AppStrings s,
    bool isDark,
    bool isWide, {
    VoidCallback? onCloseOverride,
  }) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final animationsEnabled = widget.controller.animationsEnabled;
    final animDuration = animationsEnabled ? BriskDurations.normal : Duration.zero;
    final headerBorder = _glassBorderColor(isDark);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [
            Color.alphaBlend(
              p.accent.withValues(alpha: isDark ? 0.055 : 0.032),
              p.chatBg,
            ),
            p.chatBg,
            Color.alphaBlend(
              _category.badgeColor.withValues(alpha: isDark ? 0.035 : 0.018),
              p.chatBg,
            ),
          ],
          stops: const [0.0, 0.52, 1.0],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -90,
            right: s.isRtl ? null : -70,
            left: s.isRtl ? -70 : null,
            child: IgnorePointer(
              child: Container(
                width: 280,
                height: 220,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _category.badgeColor.withValues(alpha: isDark ? 0.095 : 0.055),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isWide)
                Container(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: headerBorder)),
                  ),
                  child: BriskGlassSurface(
                    borderRadius: BorderRadius.zero,
                    blurSigma: 20,
                    tint: p.headerBg,
                    opacity: isDark ? 0.72 : 0.78,
                    borderWidth: 0,
                    showSpecularHighlight: false,
                    shadows: const [],
                    padding: EdgeInsets.fromLTRB(
                      22,
                      (widget.inline && s.isRtl && _reserveTopInset) ? 32 : 12,
                      14,
                      12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: animDuration,
                            switchInCurve: BriskCurves.snappy,
                            switchOutCurve: Curves.easeInCubic,
                            layoutBuilder: (currentChild, previousChildren) => Stack(
                              alignment: AlignmentDirectional.centerStart,
                              children: [
                                ...previousChildren,
                                ?currentChild,
                              ],
                            ),
                            transitionBuilder: (child, anim) {
                              if (!animationsEnabled) return child;
                              return FadeTransition(
                                opacity: anim,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.14),
                                    end: Offset.zero,
                                  ).animate(anim),
                                  child: child,
                                ),
                              );
                            },
                            child: Row(
                              key: ValueKey(_category),
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        _category.badgeColor.withValues(alpha: isDark ? 0.92 : 0.95),
                                        Color.lerp(_category.badgeColor, Colors.black, 0.18)!,
                                      ],
                                    ),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.35),
                                      width: 0.75,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: _category.badgeColor
                                            .withValues(alpha: isDark ? 0.30 : 0.22),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    _category.activeIcon,
                                    size: 18,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _category.label(s),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: primaryText,
                                          letterSpacing: s.isRtl ? 0 : -0.2,
                                          height: 1.15,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _category.subtitle(s),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.4,
                                          color: p.mutedText,
                                          height: 1.15,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Material(
                          color: Colors.transparent,
                          child: IconButton(
                            tooltip: s.close,
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              backgroundColor: isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : Colors.black.withValues(alpha: 0.045),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(color: headerBorder),
                              ),
                            ),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 17,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : const Color(0xFF334155),
                            ),
                            onPressed: onCloseOverride ?? () => Navigator.of(context).pop(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: animDuration,
                  switchInCurve: BriskCurves.snappy,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.topCenter,
                    fit: StackFit.expand,
                    children: [
                      ...previousChildren,
                      ?currentChild,
                    ],
                  ),
                  transitionBuilder: (child, anim) {
                    if (!animationsEnabled) return child;
                    return FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.028),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    );
                  },
                  child: SingleChildScrollView(
                    key: ValueKey(_category),
                    padding: EdgeInsets.fromLTRB(
                      isWide ? 24 : 16,
                      isWide ? 20 : 14,
                      isWide ? 24 : 16,
                      28,
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: _buildCategoryContent(p, s, isDark),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryContent(BriskPalette p, AppStrings s, bool isDark) {
    return switch (_category) {
      SettingsCategory.account => _buildAccountPane(p, s, isDark),
      SettingsCategory.appearance => _buildAppearancePane(p, s, isDark),
      SettingsCategory.folders => _buildFoldersPane(p, s, isDark),
      SettingsCategory.chat => _buildChatPane(p, s, isDark),
      SettingsCategory.notifications => _buildNotificationsPane(p, s, isDark),
      SettingsCategory.privacy => _buildPrivacyPane(p, s, isDark),
      SettingsCategory.calls => _buildCallsPane(p, s, isDark),
      SettingsCategory.storage => _buildStoragePane(p, s, isDark),
      SettingsCategory.language => _buildLanguagePane(p, s, isDark),
      SettingsCategory.about => _buildAboutPane(p, s, isDark),
    };
  }

  Widget _buildFoldersPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'پوشه‌های نوار کناری' : 'SIDEBAR FOLDER TABS', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              _SwitchRow(
                icon: Icons.forum_rounded,
                title: s.isRtl ? 'همه گفتگوها' : 'All Chats',
                subtitle: s.isRtl ? 'همیشه نمایش داده می‌شود' : 'Always visible on the rail',
                value: true,
                onChanged: (_) {},
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.folder_shared_rounded,
                title: s.isRtl ? 'شخصی' : 'Personal (DMs)',
                subtitle: s.isRtl ? 'گفتگوهای یک‌به‌یک' : 'Direct 1:1 conversations',
                value: c.visibleFolders.contains(ChatFolder.dms),
                onChanged: (_) => c.toggleFolderVisibility(ChatFolder.dms),
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.mark_chat_unread_rounded,
                title: s.folderUnread,
                subtitle: s.isRtl ? 'فقط گفتگوهای خوانده‌نشده' : 'Show chats with unread messages',
                value: c.visibleFolders.contains(ChatFolder.unread),
                onChanged: (_) => c.toggleFolderVisibility(ChatFolder.unread),
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.groups_rounded,
                title: s.isRtl ? 'گروه‌ها' : 'Groups',
                subtitle: s.isRtl ? 'اتاق‌های گروهی' : 'Multi-user group rooms',
                value: c.visibleFolders.contains(ChatFolder.groups),
                onChanged: (_) => c.toggleFolderVisibility(ChatFolder.groups),
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.admin_panel_settings_rounded,
                title: s.folderAdmin,
                subtitle: s.isRtl ? 'اتاق مدیریت سرور' : 'Homeserver administration room',
                value: c.visibleFolders.contains(ChatFolder.admin),
                onChanged: (_) => c.toggleFolderVisibility(ChatFolder.admin),
                palette: p,
                isDark: isDark,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 1. Account
  // ---------------------------------------------------------------------------
  Widget _buildAccountPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final session = c.session;
    final userId = session?.userId ?? (s.isRtl ? 'نامشخص' : 'Not signed in');
    final deviceId = session?.deviceId ?? '—';
    final homeserverUrl = session?.homeserverUrl ?? c.defaultHomeserverUrl;
    final initials = _extractUserInitials(session?.userId);
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final avatarUrl = c.myProfile?.avatarUrl;
    final cacheMatches = _cachedDevicesSessionKey == _sessionCacheKey(session);
    final cachedCount = cacheMatches ? _cachedDevices?.length : null;
    final cardBg = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.045), p.sidebarBg)
        : Colors.white;
    final borderCol = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    _syncProfileControllersIfNeeded();
    final hasUnsaved = _profileNameCtrl.text.trim() != (c.myProfile?.displayName ?? '').trim() ||
        _profileBioCtrl.text.trim() != c.presenceStore.myBio.trim();
    final bioRemaining = (_kMaxBioChars - _profileBioCtrl.text.characters.length).clamp(0, _kMaxBioChars);

    return ListenableBuilder(
      listenable: c.presenceStore,
      builder: (_, _) {
        final myStatus = [c.presenceStore.myStatusEmoji.trim(), c.presenceStore.myStatusText.trim()]
            .where((t) => t.isNotEmpty)
            .join(' ');
        final myActivity = c.presenceStore.myProfile != null
            ? formatActivitySubtitle(c.presenceStore.myProfile!, isRtl: s.isRtl)
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Card 1: Avatar with camera overlay + inline Display Name
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol, width: 0.7),
              ),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: (_updatingProfile || session == null) ? null : _pickAndUploadAvatar,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          BriskAvatar(
                            initials: initials,
                            color: p.accent,
                            size: 62,
                            fontSize: 22,
                            imageBytes: c.cachedAvatarBytes(avatarUrl),
                            imageKey: avatarUrl,
                            imageLoader: avatarUrl != null ? () => c.getAvatarBytes(avatarUrl) : null,
                          ),
                          Container(
                            width: 62,
                            height: 62,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black.withValues(alpha: avatarUrl != null ? 0.34 : 0.16),
                            ),
                            child: _updatingProfile
                                ? const Center(
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    ),
                                  )
                                : const Icon(
                                    Icons.photo_camera_outlined,
                                    color: Colors.white,
                                    size: 23,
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
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: _profileNameCtrl,
                          enabled: session != null && !_updatingProfile,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => _saveProfileInline(),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: s.isRtl ? 'نام نمایشی' : 'Display Name',
                            hintStyle: TextStyle(fontSize: 14, color: p.mutedText),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          ),
                        ),
                        Divider(height: 1, thickness: 0.7, color: p.divider),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (avatarUrl != null && session != null)
                              GestureDetector(
                                onTap: _updatingProfile ? null : _removeAvatar,
                                child: Text(
                                  s.isRtl ? 'حذف تصویر' : 'Remove photo',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFFFF5F6D),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              )
                            else
                              Text(
                                s.isRtl ? 'برای تغییر عکس کلیک کنید' : 'Click photo to upload',
                                style: TextStyle(fontSize: 12, color: p.mutedText),
                              ),
                            const Spacer(),
                            if (hasUnsaved && session != null)
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: p.accent,
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _updatingProfile ? null : _saveProfileInline,
                                child: Text(
                                  s.isRtl ? 'ذخیره' : 'Done',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 14, 18),
              child: Text(
                s.isRtl
                    ? 'نام خود را وارد کنید و در صورت تمایل یک تصویر پروفایل انتخاب نمایید.'
                    : 'Enter your name and add a profile photo.',
                style: TextStyle(fontSize: 11.8, color: p.mutedText),
              ),
            ),

            // Card 2: BIO with live character counter
            _SectionHeader(title: s.isRtl ? 'بیوگرافی' : 'BIO', palette: p, isRtl: s.isRtl),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol, width: 0.7),
              ),
              padding: const EdgeInsets.fromLTRB(16, 6, 14, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _profileBioCtrl,
                      maxLines: 3,
                      minLines: 1,
                      maxLength: _kMaxBioChars,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _saveProfileInline(),
                      style: TextStyle(fontSize: 13.8, color: primaryText, height: 1.35),
                      decoration: InputDecoration(
                        counterText: '',
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: s.isRtl ? 'چند کلمه درباره خودتان…' : 'A few words about yourself…',
                        hintStyle: TextStyle(fontSize: 13.5, color: p.mutedText),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, left: 8, right: 4),
                    child: Text(
                      '$bioRemaining',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: bioRemaining < 20 ? const Color(0xFFFF5F6D) : p.mutedText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 14, 18),
              child: Text(
                s.isRtl
                    ? 'جزئیاتی مثل سن، شغل یا شهر. مثال: طراح ۲۳ ساله از تهران'
                    : 'Any details such as age, occupation or city. Example: 23 y.o. designer from Tehran.',
                style: TextStyle(fontSize: 11.8, color: p.mutedText, height: 1.35),
              ),
            ),

            // Card 3: Status & Current Activity
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol, width: 0.7),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _ProfileFormValueRow(
                    label: s.isRtl ? 'وضعیت' : 'Status',
                    value: myStatus.isNotEmpty ? myStatus : (s.isRtl ? 'افزودن' : 'Add'),
                    valueColor: myStatus.isNotEmpty ? primaryText : p.mutedText,
                    palette: p,
                    isDark: isDark,
                    onTap: () {
                      final uid = session?.userId;
                      if (uid == null) return;
                      showUserProfileModal(
                        context: context,
                        userId: uid,
                        displayName: c.myProfile?.displayName ?? uid.split(':').first.replaceFirst('@', ''),
                        avatarUrl: avatarUrl,
                        presence: c.presenceStore.myProfile,
                        lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
                        isOwnProfile: true,
                        strings: s,
                        avatarLoader: c.getAvatarBytes,
                        onBioSaved: c.updateMyBio,
                        onStatusSaved: c.updateMyStatus,
                        onActivitySaved: c.updateMyActivity,
                      );
                    },
                  ),
                  _SettingsDivider(isDark: isDark, indent: 16),
                  _ProfileFormValueRow(
                    label: s.isRtl ? 'فعالیت فعلی' : 'Current Activity',
                    value: myActivity ?? (s.isRtl ? 'افزودن' : 'Add'),
                    valueColor: myActivity != null ? p.accent : p.mutedText,
                    palette: p,
                    isDark: isDark,
                    onTap: () {
                      final uid = session?.userId;
                      if (uid == null) return;
                      showUserProfileModal(
                        context: context,
                        userId: uid,
                        displayName: c.myProfile?.displayName ?? uid.split(':').first.replaceFirst('@', ''),
                        avatarUrl: avatarUrl,
                        presence: c.presenceStore.myProfile,
                        lastSeenPrivacy: c.presenceStore.lastSeenPrivacy,
                        isOwnProfile: true,
                        strings: s,
                        avatarLoader: c.getAvatarBytes,
                        onBioSaved: c.updateMyBio,
                        onStatusSaved: c.updateMyStatus,
                        onActivitySaved: c.updateMyActivity,
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Card 4: Username, Device ID, Homeserver, Active Sessions
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol, width: 0.7),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _ProfileFormValueRow(
                    label: s.isRtl ? 'نام کاربری' : 'Username',
                    value: userId,
                    ltrValue: true,
                    palette: p,
                    isDark: isDark,
                    onTap: session != null
                        ? () => _copyText(session.userId, s.isRtl ? 'شناسه کاربری' : 'Username')
                        : null,
                  ),
                  _SettingsDivider(isDark: isDark, indent: 16),
                  _ProfileFormValueRow(
                    label: s.isRtl ? 'شناسه دستگاه' : 'Device ID',
                    value: deviceId,
                    ltrValue: true,
                    palette: p,
                    isDark: isDark,
                    onTap: session != null
                        ? () => _copyText(session.deviceId, s.isRtl ? 'شناسه دستگاه' : 'Device ID')
                        : null,
                  ),
                  _SettingsDivider(isDark: isDark, indent: 16),
                  _ProfileFormValueRow(
                    label: s.homeserverLabel,
                    value: homeserverUrl,
                    ltrValue: true,
                    palette: p,
                    isDark: isDark,
                    onTap: () => _copyText(homeserverUrl, s.homeserverLabel),
                  ),
                  _SettingsDivider(isDark: isDark, indent: 16),
                  _ProfileFormValueRow(
                    label: s.isRtl ? 'نشست‌های فعال' : 'Active Sessions',
                    value: cachedCount != null ? '$cachedCount' : (s.isRtl ? 'مدیریت' : 'Manage'),
                    palette: p,
                    isDark: isDark,
                    onTap: () => _selectCategory(SettingsCategory.privacy),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Card 5: Add Account & Log Out
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol, width: 0.7),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: c.startAddAccount,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      child: Text(
                        s.isRtl ? 'افزودن حساب کاربری' : 'Add Account',
                        style: TextStyle(
                          fontSize: 13.8,
                          fontWeight: FontWeight.w500,
                          color: p.accent,
                        ),
                      ),
                    ),
                  ),
                  _SettingsDivider(isDark: isDark, indent: 16),
                  InkWell(
                    onTap: session == null ? null : _confirmSignOut,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      child: Text(
                        s.signOut,
                        style: const TextStyle(
                          fontSize: 13.8,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFFF5F6D),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 2. Appearance
  // ---------------------------------------------------------------------------
  Widget _buildAppearancePane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'پیش‌نمایش زنده' : 'LIVE PREVIEW', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _LiveChatPreview(
          palette: p,
          wallpaper: c.wallpaper,
          fontSize: c.messageFontSize,
          bubbleRadius: c.bubbleRadius,
          isDark: isDark,
          strings: s,
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? s.themes : s.themes.toUpperCase(), palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final crossCount = constraints.maxWidth >= 420 ? 4 : 2;
            final gap = 10.0;
            final itemWidth = (constraints.maxWidth - gap * (crossCount - 1)) / crossCount;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final preset in BriskThemePreset.values)
                  SizedBox(
                    width: itemWidth,
                    child: _ThemePresetCard(
                      preset: preset,
                      accentColor: c.accent.color,
                      selected: c.themePreset == preset,
                      activePalette: p,
                      isDark: isDark,
                      onTap: () => c.setThemePreset(preset),
                    ),
                  ),
              ],
            );
          },
        ),
        if (!_isNonMacDesktop) ...[
          const SizedBox(height: 18),
          _SectionHeader(
            title: s.isRtl ? 'آیکون برنامه (شیشه مایع)' : 'APP ICON',
            palette: p,
            isRtl: s.isRtl,
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            palette: p,
            isDark: isDark,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final spec in const [
                  ('glass_light', 'Glass', 'شیشه روشن'),
                  ('glass_dark', 'Midnight', 'نیمه‌شب'),
                  ('azure', 'Azure', 'لاجوردی'),
                  ('clear', 'Clear', 'شفاف'),
                  ('obsidian', 'Obsidian', 'گرافیت'),
                  ('aurora', 'Aurora', 'شفق'),
                ])
                  Builder(
                    builder: (_) {
                      final selected = c.appIconStyle == spec.$1;
                      return MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () {
                            c.setAppIconStyle(spec.$1);
                            _showSnack(
                              s.isRtl
                                  ? 'آیکون برنامه تغییر کرد'
                                  : 'App icon updated to ${spec.$2}',
                            );
                          },
                          child: SizedBox(
                            width: 72,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(17),
                                    border: Border.all(
                                      color: selected ? p.accent : Colors.transparent,
                                      width: 2.2,
                                    ),
                                  ),
                                  child: Image.asset(
                                    'assets/icons/brisk_${spec.$1}.png',
                                    width: 58,
                                    height: 58,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  s.isRtl ? spec.$3 : spec.$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                    color: selected ? p.accent : p.mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'رنگ تاکیدی' : 'ACCENT COLOR', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final accent in BriskAccent.values)
                _AccentSwatch(
                  accent: accent,
                  selected: c.accent == accent,
                  palette: p,
                  isDark: isDark,
                  onTap: () => c.setAccent(accent),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? s.wallpaper : s.wallpaper.toUpperCase(), palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final wp in ChatWallpaper.values)
              _WallpaperChip(
                wallpaper: wp,
                selected: c.wallpaper == wp,
                palette: p,
                isDark: isDark,
                onTap: () => c.setWallpaper(wp),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'تایپوگرافی و چیدمان' : 'TYPOGRAPHY & LAYOUT', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 6),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          s.fontSizeLabel,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: primaryText),
                        ),
                        const Spacer(),
                        _ValuePill(
                          text: '${c.messageFontSize.toStringAsFixed(1)} px',
                          palette: p,
                        ),
                      ],
                    ),
                    Slider(
                      value: c.messageFontSize.clamp(11.5, 18.0),
                      min: 11.5,
                      max: 18.0,
                      divisions: 13,
                      activeColor: p.accent,
                      onChanged: c.setMessageFontSize,
                    ),
                  ],
                ),
              ),
              _SettingsDivider(isDark: isDark, indent: 14, endIndent: 14),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 6),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          s.bubbleRadiusLabel,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: primaryText),
                        ),
                        const Spacer(),
                        _ValuePill(
                          text: '${c.bubbleRadius.round()} px',
                          palette: p,
                        ),
                      ],
                    ),
                    Slider(
                      value: c.bubbleRadius.clamp(6.0, 22.0),
                      min: 6.0,
                      max: 22.0,
                      divisions: 16,
                      activeColor: p.accent,
                      onChanged: c.setBubbleRadius,
                    ),
                  ],
                ),
              ),
              _SettingsDivider(isDark: isDark, indent: 14, endIndent: 14),
              _SwitchRow(
                icon: Icons.density_small_rounded,
                title: s.compactRowsLabel,
                subtitle: s.isRtl
                    ? 'نمایش گفتگوهای بیشتر در نوار کناری.'
                    : 'Fit more conversations in the sidebar list.',
                value: c.compactRows,
                palette: p,
                isDark: isDark,
                onChanged: c.setCompactRows,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.motion_photos_on_outlined,
                title: s.animationsLabel,
                subtitle: s.isRtl
                    ? 'گذارهای نرم بین پنل‌ها و پنجره‌ها.'
                    : 'Smooth transitions between dialogs and panes.',
                value: c.animationsEnabled,
                palette: p,
                isDark: isDark,
                onChanged: c.setAnimationsEnabled,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Chat Settings
  // ---------------------------------------------------------------------------
  Widget _buildChatPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final mod = _isNonMacDesktop ? 'Ctrl+' : '⌘';
    final shortcuts = <(String, String)>[
      ('${mod}K', s.isRtl ? 'جستجو در فهرست گفتگوها' : 'Focus chat search'),
      ('${mod}F', s.isRtl ? 'جستجو در گفتگوی فعلی' : 'Search in current chat'),
      ('${mod}N', s.isRtl ? 'شروع گفتگوی جدید' : 'Start new chat'),
      ('${mod}I', s.isRtl ? 'نمایش یا پنهان‌کردن پنل اطلاعات' : 'Toggle room info panel'),
      ('$mod,', s.isRtl ? 'بازکردن تنظیمات' : 'Open Settings'),
      ('Esc', s.isRtl ? 'بستن جستجو، پاسخ یا پنجره' : 'Close dialog, search, or reply'),
    ];
    final sendOnEnterHint = _isNonMacDesktop
        ? (s.isRtl
            ? 'وقتی خاموش است، ارسال با Ctrl+Enter انجام می‌شود.'
            : 'When off, press Ctrl+Enter to send.')
        : s.sendOnCmdEnterHint;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'رفتار پیام‌رسان' : 'COMPOSER', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: _SwitchRow(
            icon: Icons.keyboard_return_rounded,
            title: s.sendOnEnterLabel,
            subtitle: sendOnEnterHint,
            value: c.sendOnEnter,
            palette: p,
            isDark: isDark,
            onChanged: c.setSendOnEnter,
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'میان‌برهای صفحه‌کلید' : 'KEYBOARD SHORTCUTS', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              for (int i = 0; i < shortcuts.length; i++) ...[
                _ShortcutRow(
                  keys: shortcuts[i].$1,
                  description: shortcuts[i].$2,
                  palette: p,
                  isDark: isDark,
                ),
                if (i < shortcuts.length - 1)
                  _SettingsDivider(isDark: isDark, indent: 14, endIndent: 14),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 4. Notifications
  // ---------------------------------------------------------------------------
  Widget _buildNotificationsPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final mutedCount = c.allRooms.where((r) => c.isMuted(r.id)).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'هشدارها' : 'ALERTS', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              _SwitchRow(
                icon: Icons.notifications_active_outlined,
                title: s.desktopNotificationsLabel,
                subtitle: s.isRtl
                    ? 'نمایش اعلان دسکتاپ برای پیام‌های جدید در گفتگوهای غیربی‌صدا.'
                    : 'Show desktop banners for new messages in unmuted chats.',
                value: c.notificationsEnabled,
                palette: p,
                isDark: isDark,
                onChanged: c.setNotificationsEnabled,
              ),
              _SettingsDivider(isDark: isDark),
              _SwitchRow(
                icon: Icons.volume_up_outlined,
                title: s.soundEffectsLabel,
                subtitle: s.isRtl
                    ? 'پخش صدای ملایم هنگام دریافت یا ارسال پیام.'
                    : 'Play subtle chime cues for incoming and outgoing messages.',
                value: c.soundEnabled,
                palette: p,
                isDark: isDark,
                onChanged: c.setSoundEnabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'صدای اعلان پیام' : 'NOTIFICATION SOUND', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              for (int i = 0; i < BriskNotifSound.values.length; i++) ...[
                _AudioOptionRow(
                  icon: BriskNotifSound.values[i] == BriskNotifSound.silent
                      ? Icons.notifications_off_outlined
                      : Icons.music_note_rounded,
                  label: BriskNotifSound.values[i].label,
                  subtitle: BriskNotifSound.values[i] == BriskNotifSound.silent
                      ? (s.isRtl ? 'بدون صدا' : 'Muted')
                      : null,
                  active: c.notifSound == BriskNotifSound.values[i],
                  showPreview: BriskNotifSound.values[i] != BriskNotifSound.silent,
                  previewLabel: s.isRtl ? 'پخش' : 'Preview',
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: c.animationsEnabled,
                  onSelect: () {
                    final sound = BriskNotifSound.values[i];
                    c.setNotifSound(sound);
                    if (sound != BriskNotifSound.silent) {
                      c.previewNotifSound(sound);
                    }
                  },
                  onPreview: () => c.previewNotifSound(BriskNotifSound.values[i]),
                ),
                if (i < BriskNotifSound.values.length - 1)
                  _SettingsDivider(isDark: isDark),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'آهنگ تماس ورودی' : 'CALL RINGTONE', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              for (int i = 0; i < BriskRingtone.values.length; i++) ...[
                _AudioOptionRow(
                  icon: Icons.graphic_eq_rounded,
                  label: BriskRingtone.values[i].label,
                  active: c.callRingtone == BriskRingtone.values[i],
                  showPreview: true,
                  previewLabel: s.isRtl ? 'پخش' : 'Preview',
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: c.animationsEnabled,
                  onSelect: () {
                    final tone = BriskRingtone.values[i];
                    c.setCallRingtone(tone);
                    c.previewCallRingtone(tone);
                  },
                  onPreview: () => c.previewCallRingtone(BriskRingtone.values[i]),
                ),
                if (i < BriskRingtone.values.length - 1)
                  _SettingsDivider(isDark: isDark),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'وضعیت بی‌صدا' : 'MUTED CHATS', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              _LeadingIconBadge(
                icon: Icons.notifications_off_outlined,
                palette: p,
                isDark: isDark,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.isRtl ? 'گفتگوهای بی‌صدا شده' : 'Muted conversations',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : const Color(0xFF1A1F24),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      s.isRtl
                          ? 'برای تغییر، گفتگو را از پنل اطلاعات بی‌صدا یا باصدا کنید.'
                          : 'Toggle mute per chat from the room info panel.',
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _ValuePill(
                text: '$mutedCount',
                palette: p,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 5. Privacy & Security
  // ---------------------------------------------------------------------------
  Widget _buildPrivacyPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final e2ee = c.encryptionStatus;
    final deviceId = e2ee?.deviceId ?? c.session?.deviceId ?? '—';
    final recovery = e2ee?.recoveryState ?? (s.isRtl ? 'نامشخص' : 'Unknown');
    final backup = e2ee?.backupState ?? (s.isRtl ? 'نامشخص' : 'Unknown');
    final crossSigning = e2ee == null
        ? (s.isRtl ? 'در حال بررسی' : 'Not loaded')
        : (e2ee.isCrossSigningReady
            ? (s.isRtl ? 'آماده' : 'Ready')
            : (s.isRtl ? 'نیاز به تنظیم' : 'Not ready'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AppLockSettingsCard(
          controller: c,
          palette: p,
          isDark: isDark,
          strings: s,
          onShowSnack: _showSnack,
        ),
        const SizedBox(height: 16),
        _LastSeenAndProfileCard(
          controller: c,
          palette: p,
          isDark: isDark,
          strings: s,
        ),
        const SizedBox(height: 20),
        _ActiveSessionsSection(
          session: c.session,
          devicesService: _devicesService,
          initialDevices: _cachedDevicesSessionKey == _sessionCacheKey(c.session)
              ? _cachedDevices
              : null,
          onDevicesUpdated: _handleDevicesUpdated,
          onShowSnack: _showSnack,
          palette: p,
          isDark: isDark,
          strings: s,
          animationsEnabled: c.animationsEnabled,
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: _SectionHeader(
                title: s.isRtl ? 'رمزنگاری سرتاسری (E2EE)' : 'END-TO-END ENCRYPTION',
                palette: p,
                isRtl: s.isRtl,
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: p.accent,
              ),
              onPressed: _refreshingEncryption ? null : _refreshEncryption,
              icon: _refreshingEncryption
                  ? SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                    )
                  : const Icon(Icons.refresh_rounded, size: 15),
              label: Text(
                s.isRtl ? 'به‌روزرسانی وضعیت' : 'Refresh status',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              _InfoTile(
                icon: Icons.devices_rounded,
                label: s.isRtl ? 'شناسه دستگاه' : 'Device ID',
                value: deviceId,
                palette: p,
                isDark: isDark,
                monospace: true,
                ltrValue: true,
              ),
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.restore_rounded,
                label: s.isRtl ? 'بازیابی' : 'Recovery',
                value: recovery,
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.backup_outlined,
                label: s.isRtl ? 'پشتیبان کلید' : 'Backup',
                value: backup,
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.verified_user_outlined,
                label: s.isRtl ? 'امضای متقابل' : 'Cross-signing',
                value: crossSigning,
                palette: p,
                isDark: isDark,
                trailing: e2ee == null
                    ? null
                    : _StatusBadge(
                        label: crossSigning,
                        positive: e2ee.isCrossSigningReady,
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _EncryptionBackupCard(
          controller: c,
          palette: p,
          isDark: isDark,
          strings: s,
          onShowSnack: _showSnack,
          onCopyText: _copyText,
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'معماری ذخیره‌سازی امن' : 'LOCAL STORAGE SECURITY', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _BulletInfoRow(
                icon: Icons.key_rounded,
                title: s.isRtl
                    ? (!kIsWeb && Platform.isAndroid
                        ? 'نگهداری امن کلید در Android Keystore'
                        : (!kIsWeb && Platform.isWindows
                            ? 'نگهداری امن کلید در Windows Credential Manager'
                            : (!kIsWeb && Platform.isIOS
                                ? 'نگهداری امن کلید در iOS Keychain'
                                : 'نگهداری امن کلید در macOS Keychain')))
                    : (!kIsWeb && Platform.isAndroid
                        ? 'Android Keystore protection'
                        : (!kIsWeb && Platform.isWindows
                            ? 'Windows Credential Manager protection'
                            : (!kIsWeb && Platform.isIOS
                                ? 'iOS Keychain protection'
                                : 'macOS Keychain protection'))),
                body: s.isRtl
                    ? (!kIsWeb && Platform.isAndroid
                        ? 'نشست شما و رمز عبور پایگاه داده محلی به‌صورت امن در Android Keystore ذخیره می‌شوند.'
                        : (!kIsWeb && Platform.isWindows
                            ? 'نشست شما و رمز عبور پایگاه داده محلی به‌صورت امن در Windows Credential Manager ذخیره می‌شوند.'
                            : (!kIsWeb && Platform.isIOS
                                ? 'نشست شما و رمز عبور پایگاه داده محلی به‌صورت امن در iOS Keychain ذخیره می‌شوند.'
                                : 'نشست شما و رمز عبور پایگاه داده محلی به‌صورت امن در Keychain سیستم ذخیره می‌شوند.')))
                    : (!kIsWeb && Platform.isAndroid
                        ? 'Your session credentials and database passphrase are stored securely inside the Android Keystore.'
                        : (!kIsWeb && Platform.isWindows
                            ? 'Your session credentials and database passphrase are stored securely inside Windows Credential Manager.'
                            : (!kIsWeb && Platform.isIOS
                                ? 'Your session credentials and database passphrase are stored securely inside the iOS Keychain.'
                                : 'Your session credentials and database passphrase are stored securely inside the macOS Keychain.'))),
                palette: p,
                isDark: isDark,
              ),
              const SizedBox(height: 13),
              _BulletInfoRow(
                icon: Icons.lock_outline_rounded,
                title: s.isRtl ? 'پایگاه داده محلی رمزنگاری‌شده' : 'Encrypted local SQLite store',
                body: s.isRtl
                    ? 'کلیدهای رمزنگاری و کش پیام‌های Matrix در یک پایگاه داده محلی رمزنگاری‌شده نگهداری می‌شوند.'
                    : 'Matrix cryptographic keys and synced room state are stored inside a local encrypted SQLite database.',
                palette: p,
                isDark: isDark,
              ),
              const SizedBox(height: 13),
              _BulletInfoRow(
                icon: Icons.visibility_off_outlined,
                title: s.isRtl ? 'عدم واکشی خودکار پیش‌نمایش لینک' : 'No automatic link previews',
                body: s.isRtl
                    ? 'برای حفظ حریم خصوصی، Brisk از واکشی خودکار لینک‌ها توسط سرور خودداری می‌کند.'
                    : 'Brisk does not fetch remote URL previews automatically, preventing metadata leakage.',
                palette: p,
                isDark: isDark,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Calls & Video
  // ---------------------------------------------------------------------------
  Widget _buildCallsPane(BriskPalette p, AppStrings s, bool isDark) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'موتور رسانه' : 'MEDIA ENGINE', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(15),
          child: Column(
            children: [
              _BulletInfoRow(
                icon: Icons.memory_rounded,
                title: s.isRtl ? 'کدگذاری و رمزگشایی سخت‌افزاری' : 'Hardware encode & decode',
                body: s.isRtl
                    ? (!kIsWeb && Platform.isWindows
                        ? 'از شتاب سخت‌افزاری WebRTC برای تماس‌های صوتی و تصویری کم‌مصرف روی ویندوز استفاده می‌شود.'
                        : 'از شتاب سخت‌افزاری WebRTC برای تماس‌های صوتی و تصویری کم‌مصرف روی macOS استفاده می‌شود.')
                    : (!kIsWeb && Platform.isWindows
                        ? 'Leverages native WebRTC hardware acceleration on Windows for smooth, low-CPU calls.'
                        : 'Leverages native WebRTC hardware acceleration on macOS for smooth, low-CPU calls.'),
                palette: p,
                isDark: isDark,
              ),
              const SizedBox(height: 13),
              _BulletInfoRow(
                icon: Icons.auto_awesome_motion_rounded,
                title: s.isRtl ? 'پخش تطبیقی هوشمند' : 'Adaptive streaming',
                body: s.isRtl
                    ? 'کیفیت ویدیو بر اساس اندازه هر کاشی و نمایشگر، از خاموش تا بالا تنظیم می‌شود.'
                    : 'Adjusts decode tiers automatically per tile visibility and size to save bandwidth and RAM.',
                palette: p,
                isDark: isDark,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(title: s.isRtl ? 'بررسی شبکه و تماس' : 'DIAGNOSTICS', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.checkTurnServer,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: primaryText),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.isRtl
                              ? 'فقط تعداد آدرس‌ها و TTL نمایش داده می‌شود.'
                              : 'Reports endpoint count and TTL only; credentials are never shown.',
                          style: TextStyle(fontSize: 11.5, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonalIcon(
                    onPressed: _checkingTurn ? null : _checkTurnServer,
                    icon: _checkingTurn
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.router_outlined, size: 16),
                    label: Text(s.isRtl ? 'بررسی' : 'Check', style: const TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              if (_turnSummary != null) ...[
                const SizedBox(height: 10),
                _DiagnosticBox(
                  palette: p,
                  positive: _turnSummary!.uriCount > 0,
                  lines: [
                    'URI count: ${_turnSummary!.uriCount}',
                    'TTL: ${_turnSummary!.ttlSeconds} s',
                    'Protocols: ${[
                      if (_turnSummary!.hasStun) 'STUN',
                      if (_turnSummary!.hasTurn) 'TURN',
                      if (_turnSummary!.hasTurns) 'TURNS',
                    ].join(', ').ifEmpty('None')}',
                  ],
                ),
              ],
              if (_turnError != null) ...[
                const SizedBox(height: 10),
                _DiagnosticBox(
                  palette: p,
                  positive: false,
                  lines: [_turnError!],
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: _SettingsDivider(isDark: isDark, indent: 0, endIndent: 0),
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.checkRtcSupport,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: primaryText),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.isRtl
                              ? 'پشتیبانی سرور از تماس‌های گروهی MatrixRTC را بررسی می‌کند.'
                              : 'Probes the homeserver for MatrixRTC group-call discovery.',
                          style: TextStyle(fontSize: 11.5, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonalIcon(
                    onPressed: _checkingRtc ? null : _checkRtcSupport,
                    icon: _checkingRtc
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.groups_outlined, size: 16),
                    label: Text(s.isRtl ? 'بررسی' : 'Check', style: const TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              if (_rtcResult != null) ...[
                const SizedBox(height: 10),
                _DiagnosticBox(
                  palette: p,
                  positive: _rtcResult!.supported,
                  lines: [
                    'supported: ${_rtcResult!.supported}',
                    'source: ${_rtcResult!.source}',
                    'detail: ${_rtcResult!.detail}',
                  ],
                ),
              ],
              if (_rtcError != null) ...[
                const SizedBox(height: 10),
                _DiagnosticBox(
                  palette: p,
                  positive: false,
                  lines: [_rtcError!],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 7. Data & Storage
  // ---------------------------------------------------------------------------
  Widget _buildStoragePane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final count = c.mediaCacheCount;
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'حافظه موقت رسانه' : 'MEDIA CACHE', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: isDark ? 0.16 : 0.11),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: p.accent.withValues(alpha: isDark ? 0.25 : 0.18),
                  ),
                ),
                child: Icon(Icons.photo_library_outlined, color: p.accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.isRtl ? '$count مورد در حافظه موقت' : '$count cached media ${count == 1 ? 'item' : 'items'}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: primaryText),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s.isRtl
                          ? 'پاک‌سازی فقط فایل‌های موقت داخل حافظه را حذف می‌کند و پیام‌ها حفظ می‌شوند.'
                          : 'Clears in-memory decrypted media previews. Your messages remain intact.',
                      style: TextStyle(fontSize: 11.5, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: count == 0
                    ? null
                    : () {
                        c.clearMediaCache();
                        _showSnack(s.cacheCleared, icon: Icons.cleaning_services_rounded);
                      },
                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                label: Text(s.clearCache, style: const TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Language
  // ---------------------------------------------------------------------------
  Widget _buildLanguagePane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final current = c.language;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(title: s.isRtl ? 'زبان و جهت نمایش' : 'INTERFACE LANGUAGE', palette: p, isRtl: s.isRtl),
        const SizedBox(height: 8),
        _LanguageCard(
          title: 'English',
          subtitle: 'Left-to-Right (LTR)',
          code: 'EN',
          selected: current == AppLanguage.en,
          palette: p,
          isDark: isDark,
          onTap: () {
            if (current != AppLanguage.en) c.toggleLanguage();
          },
        ),
        const SizedBox(height: 10),
        _LanguageCard(
          title: 'فارسی (Persian)',
          subtitle: 'راست‌به‌چپ (RTL)',
          code: 'FA',
          selected: current == AppLanguage.fa,
          palette: p,
          isDark: isDark,
          onTap: () {
            if (current != AppLanguage.fa) c.toggleLanguage();
          },
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 9. About Brisk
  // ---------------------------------------------------------------------------
  Widget _buildAboutPane(BriskPalette p, AppStrings s, bool isDark) {
    final c = widget.controller;
    final session = c.session;
    final serverUrl = session?.homeserverUrl ?? c.defaultHomeserverUrl;
    final parsedHost = Uri.tryParse(serverUrl)?.host;
    final serverName = session?.serverName ??
        (parsedHost != null && parsedHost.isNotEmpty ? parsedHost : null);
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final bodyText = isDark ? const Color(0xFFC9D1D9) : const Color(0xFF3E4852);
    final subtleBorder =
        isDark ? const Color(0x1EFFFFFF) : const Color(0x140F172A);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: subtleBorder),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: Image.asset(
                    'assets/logo/brisk_logo.png',
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            p.accent,
                            Color.lerp(
                              p.accent,
                              const Color(0xFF0F2942),
                              0.42,
                            )!,
                          ],
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.bolt_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.appName,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s.isRtl
                          ? 'پیام‌رسانی سریع و خصوصی و تماس‌های شفاف.'
                          : 'Fast, private messaging and crystal-clear calls.',
                      style: TextStyle(fontSize: 12.5, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _ValuePill(text: 'v1.2.0+4', palette: p),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(
          title: s.isRtl ? 'درباره بریسک' : 'ABOUT',
          palette: p,
          isRtl: s.isRtl,
        ),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Text(
            s.isRtl
                ? 'بریسک برای پیام‌رسانی روزمره آرام و پاسخ‌گو، تماس‌های صوتی و تصویری باکیفیت همراه با اشتراک‌گذاری صفحه، و جابه‌جایی روان بین چند حساب ساخته شده است — و همه با رمزگذاری سرتاسری محافظت می‌شوند.'
                : 'Brisk is built for quiet, responsive everyday messaging, crisp voice and video calls with screen sharing, and seamless switching across multiple accounts — all protected by end-to-end encryption.',
            style: TextStyle(
              fontSize: 13.2,
              height: 1.55,
              color: bodyText,
            ),
          ),
        ),
        const SizedBox(height: 18),
        _SectionHeader(
          title: s.isRtl ? 'ویژگی‌ها' : 'HIGHLIGHTS',
          palette: p,
          isRtl: s.isRtl,
        ),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          child: Column(
            children: [
              _InfoTile(
                icon: Icons.lock_outline_rounded,
                label: s.isRtl ? 'حریم خصوصی' : 'Privacy',
                value: s.isRtl ? 'رمزگذاری سرتاسری' : 'End-to-end encrypted',
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.call_outlined,
                label: s.isRtl ? 'تماس‌ها' : 'Calls',
                value: s.isRtl
                    ? 'صوتی، تصویری و اشتراک صفحه'
                    : 'Voice, video & screen sharing',
                palette: p,
                isDark: isDark,
              ),
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.language_rounded,
                label: s.isRtl ? 'زبان‌ها' : 'Languages',
                value: s.isRtl
                    ? 'انگلیسی و فارسی (راست‌به‌چپ)'
                    : 'English & Persian (RTL)',
                palette: p,
                isDark: isDark,
              ),
              if (serverName != null) ...[
                _SettingsDivider(isDark: isDark),
                _InfoTile(
                  icon: Icons.dns_outlined,
                  label: s.isRtl ? 'سرور متصل' : 'Connected server',
                  value: serverName,
                  palette: p,
                  isDark: isDark,
                  ltrValue: true,
                  onCopy: () => _copyText(
                    serverName,
                    s.isRtl ? 'سرور متصل' : 'Connected server',
                  ),
                ),
              ],
              _SettingsDivider(isDark: isDark),
              _InfoTile(
                icon: Icons.sync_rounded,
                label: s.isRtl ? 'وضعیت همگام‌سازی' : 'Sync status',
                value: _syncLabel(c.syncState, s),
                palette: p,
                isDark: isDark,
                trailing: _StatusDot(color: _syncColor(c.syncState)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _extractUserInitials(String? userId) {
    if (userId == null || userId.trim().isEmpty) return 'BR';
    var local = userId.trim();
    if (local.startsWith('@')) local = local.substring(1);
    final colon = local.indexOf(':');
    if (colon > 0) local = local.substring(0, colon);
    final parts = local.split(RegExp(r'[\s._-]+')).where((e) => e.isNotEmpty).toList();
    if (parts.length >= 2) {
      final a = String.fromCharCode(parts[0].runes.first);
      final b = String.fromCharCode(parts[1].runes.first);
      return '$a$b'.toUpperCase();
    }
    if (local.isEmpty) return 'BR';
    return String.fromCharCodes(local.runes.take(2)).toUpperCase();
  }

  static Color _syncColor(SyncConnectionState state) => switch (state) {
        SyncConnectionState.syncing => const Color(0xFF34C759),
        SyncConnectionState.connecting => const Color(0xFFE59738),
        SyncConnectionState.error => const Color(0xFFE05D63),
        SyncConnectionState.disconnected => const Color(0xFF8E99A4),
      };

  static String _syncLabel(SyncConnectionState state, AppStrings s) => switch (state) {
        SyncConnectionState.syncing => s.syncConnected,
        SyncConnectionState.connecting => s.syncConnecting,
        SyncConnectionState.error => s.syncError,
        SyncConnectionState.disconnected => s.isRtl ? 'قطع' : 'Offline',
      };
}

// =============================================================================
// Private UI primitives
// =============================================================================

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

class _SettingsRowTile extends StatefulWidget {
  const _SettingsRowTile({
    required this.icon,
    required this.badgeColor,
    required this.label,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.onTap,
    this.trailingValue,
    this.trailingColor,
    this.showChevron = true,
  });

  final IconData icon;
  final Color badgeColor;
  final String label;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onTap;
  final String? trailingValue;
  final Color? trailingColor;
  final bool showChevron;

  @override
  State<_SettingsRowTile> createState() => _SettingsRowTileState();
}

class _SettingsRowTileState extends State<_SettingsRowTile> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final bg = widget.selected
        ? p.accent
        : (_hovering
            ? (widget.isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04))
            : Colors.transparent);
    final fg = widget.selected
        ? Colors.white
        : (widget.isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141C24));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: widget.selected
                      ? Colors.white.withValues(alpha: 0.22)
                      : widget.badgeColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(widget.icon, size: 17, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.8,
                    fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              if (widget.trailingValue != null && widget.trailingValue!.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  widget.trailingValue!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: widget.selected
                        ? Colors.white.withValues(alpha: 0.9)
                        : (widget.trailingColor ?? p.mutedText),
                  ),
                ),
              ],
              if (widget.showChevron) ...[
                const SizedBox(width: 3),
                Icon(
                  isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                  size: 18,
                  color: widget.selected
                      ? Colors.white.withValues(alpha: 0.85)
                      : p.mutedText.withValues(alpha: 0.55),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.badgeColor,
    required this.label,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final Color badgeColor;
  final String label;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Colors.white
        : (isDark ? Colors.white.withValues(alpha: 0.88) : const Color(0xFF1F2730));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected ? palette.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          hoverColor: selected ? Colors.transparent : palette.hoverChat,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: selected ? Colors.white.withValues(alpha: 0.24) : badgeColor,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(icon, size: 15, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const Color _kCoralDanger = Color(0xFFE05D63);
const Color _kOnlineGreen = Color(0xFF2EA67D);

Color _glassBorderColor(bool isDark) =>
    isDark ? Colors.white.withValues(alpha: 0.11) : Colors.black.withValues(alpha: 0.08);

Color _glassSeparatorColor(bool isDark) =>
    isDark ? Colors.white.withValues(alpha: 0.075) : Colors.black.withValues(alpha: 0.065);

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.palette,
    this.isRtl = false,
  });

  final String title;
  final BriskPalette palette;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6, end: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: isRtl ? 0.0 : 0.62,
          color: palette.mutedText,
        ),
      ),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider({
    required this.isDark,
    this.indent = 52,
    this.endIndent = 0,
  });

  final bool isDark;
  final double indent;
  final double endIndent;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 0.75,
      indent: indent,
      endIndent: endIndent,
      color: _glassSeparatorColor(isDark),
    );
  }
}

class _LeadingIconBadge extends StatelessWidget {
  const _LeadingIconBadge({
    required this.icon,
    required this.palette,
    required this.isDark,
    this.color,
    this.size = 28,
    this.iconSize = 16,
  });

  final IconData icon;
  final BriskPalette palette;
  final bool isDark;
  final Color? color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final activeColor = color ?? palette.mutedText;
    final hasAccentTint = color != null;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: hasAccentTint
            ? activeColor.withValues(alpha: isDark ? 0.16 : 0.11)
            : (isDark
                ? Colors.white.withValues(alpha: 0.065)
                : Colors.black.withValues(alpha: 0.045)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: hasAccentTint
              ? activeColor.withValues(alpha: isDark ? 0.24 : 0.18)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.04)),
          width: 0.6,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: activeColor),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.palette,
    required this.child,
    this.isDark,
    this.padding,
    this.borderColor,
  });

  final BriskPalette palette;
  final Widget child;
  final bool? isDark;
  final EdgeInsetsGeometry? padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final dark = isDark ?? Theme.of(context).brightness == Brightness.dark;
    return BriskGlassSurface(
      borderRadius: BorderRadius.circular(15),
      blurSigma: 12,
      tint: dark ? palette.surfaceElevated : Colors.white,
      opacity: dark ? 0.68 : 0.78,
      borderColor: borderColor ?? _glassBorderColor(dark),
      borderWidth: 0.9,
      showSpecularHighlight: true,
      padding: padding,
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.22 : 0.055),
          blurRadius: 14,
          spreadRadius: -2,
          offset: const Offset(0, 5),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.10 : 0.025),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ],
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.palette,
    required this.isDark,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final BriskPalette palette;
  final bool isDark;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    return InkWell(
      hoverColor: isDark
          ? Colors.white.withValues(alpha: 0.045)
          : Colors.black.withValues(alpha: 0.03),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            _LeadingIconBadge(
              icon: icon,
              palette: palette,
              isDark: isDark,
              color: value ? palette.accent : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: primaryText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11.5, color: palette.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: value,
              activeThumbColor: Colors.white,
              activeTrackColor: palette.accent,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.palette,
    required this.isDark,
    this.monospace = false,
    this.ltrValue = false,
    this.onCopy,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final BriskPalette palette;
  final bool isDark;
  final bool monospace;
  final bool ltrValue;
  final VoidCallback? onCopy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    Widget valueText = Text(
      value,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12.8,
        fontWeight: FontWeight.w500,
        fontFamily: monospace ? 'SF Mono' : null,
        fontFamilyFallback: monospace ? const ['Menlo', 'monospace'] : null,
        color: primaryText,
      ),
    );
    if (ltrValue) {
      valueText = Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: valueText,
        ),
      );
    }

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          _LeadingIconBadge(icon: icon, palette: palette, isDark: isDark),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11.2, color: palette.mutedText)),
                const SizedBox(height: 2),
                valueText,
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ] else if (onCopy != null) ...[
            const SizedBox(width: 8),
            Icon(Icons.copy_rounded, size: 15, color: palette.mutedText),
          ],
        ],
      ),
    );

    if (onCopy == null) return row;
    return InkWell(
      hoverColor: isDark
          ? Colors.white.withValues(alpha: 0.045)
          : Colors.black.withValues(alpha: 0.03),
      onTap: onCopy,
      child: row,
    );
  }
}

class _AudioOptionRow extends StatefulWidget {
  const _AudioOptionRow({
    required this.icon,
    required this.label,
    required this.active,
    required this.showPreview,
    required this.previewLabel,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onSelect,
    required this.onPreview,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool active;
  final bool showPreview;
  final String previewLabel;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onSelect;
  final VoidCallback onPreview;

  @override
  State<_AudioOptionRow> createState() => _AudioOptionRowState();
}

class _AudioOptionRowState extends State<_AudioOptionRow> {
  bool _hovered = false;
  bool _previewing = false;
  Timer? _previewTimer;

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
  }

  void _triggerPreview() {
    widget.onPreview();
    _previewTimer?.cancel();
    if (!mounted) return;
    setState(() => _previewing = true);
    _previewTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _previewing = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = widget.isDark;
    final primaryText = dark ? Colors.white : const Color(0xFF1A1F24);
    final bg = widget.active
        ? p.accent.withValues(alpha: _hovered ? (dark ? 0.16 : 0.11) : (dark ? 0.11 : 0.075))
        : (_hovered
            ? (dark
                ? Colors.white.withValues(alpha: 0.055)
                : Colors.black.withValues(alpha: 0.036))
            : Colors.transparent);
    final dur = widget.animationsEnabled ? BriskDurations.fast : Duration.zero;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          widget.onSelect();
          if (widget.showPreview) {
            _previewTimer?.cancel();
            setState(() => _previewing = true);
            _previewTimer = Timer(const Duration(milliseconds: 850), () {
              if (mounted) setState(() => _previewing = false);
            });
          }
        },
        child: AnimatedContainer(
          duration: dur,
          curve: BriskCurves.easeOut,
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              _LeadingIconBadge(
                icon: widget.icon,
                palette: p,
                isDark: dark,
                color: widget.active ? p.accent : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: widget.active ? FontWeight.w600 : FontWeight.w500,
                        color: widget.active ? (dark ? Colors.white : const Color(0xFF11181C)) : primaryText,
                      ),
                    ),
                    if (widget.subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        widget.subtitle!,
                        style: TextStyle(fontSize: 11, color: p.mutedText),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.showPreview) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: widget.previewLabel,
                  child: Material(
                    color: _previewing
                        ? p.accent.withValues(alpha: dark ? 0.28 : 0.18)
                        : (_hovered
                            ? p.accent.withValues(alpha: dark ? 0.18 : 0.12)
                            : (dark
                                ? Colors.white.withValues(alpha: 0.065)
                                : Colors.black.withValues(alpha: 0.045))),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: _triggerPreview,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _previewing || _hovered
                                ? p.accent.withValues(alpha: 0.40)
                                : _glassBorderColor(dark),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _previewing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                              size: 14.5,
                              color: _previewing || widget.active || _hovered
                                  ? p.accent
                                  : p.mutedText,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              widget.previewLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _previewing || widget.active || _hovered
                                    ? p.accent
                                    : p.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              AnimatedSwitcher(
                duration: dur,
                switchInCurve: BriskCurves.spring,
                transitionBuilder: (child, anim) =>
                    ScaleTransition(scale: anim, child: FadeTransition(opacity: anim, child: child)),
                child: widget.active
                    ? Icon(
                        Icons.check_circle_rounded,
                        key: const ValueKey('active'),
                        size: 18,
                        color: p.accent,
                      )
                    : Icon(
                        Icons.circle_outlined,
                        key: const ValueKey('inactive'),
                        size: 18,
                        color: p.mutedText.withValues(alpha: _hovered ? 0.68 : 0.42),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BulletInfoRow extends StatelessWidget {
  const _BulletInfoRow({
    required this.icon,
    required this.title,
    required this.body,
    required this.palette,
    required this.isDark,
  });

  final IconData icon;
  final String title;
  final String body;
  final BriskPalette palette;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: palette.accent.withValues(alpha: isDark ? 0.14 : 0.10),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: palette.accent),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: primaryText),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: TextStyle(fontSize: 11.8, color: palette.mutedText, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.positive});
  final String label;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final color = positive ? const Color(0xFF2EA67D) : const Color(0xFFE59738);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _ValuePill extends StatelessWidget {
  const _ValuePill({required this.text, required this.palette});
  final String text;
  final BriskPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: palette.accent,
        ),
      ),
    );
  }
}

class _DiagnosticBox extends StatelessWidget {
  const _DiagnosticBox({
    required this.palette,
    required this.positive,
    required this.lines,
  });

  final BriskPalette palette;
  final bool positive;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final statusColor = positive ? const Color(0xFF2EA67D) : const Color(0xFFE05D63);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.codeBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: statusColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: Text(
                line,
                style: TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'SF Mono',
                  fontFamilyFallback: const ['Menlo', 'monospace'],
                  color: positive ? palette.mutedText : statusColor,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveChatPreview extends StatelessWidget {
  const _LiveChatPreview({
    required this.palette,
    required this.wallpaper,
    required this.fontSize,
    required this.bubbleRadius,
    required this.isDark,
    required this.strings,
  });

  final BriskPalette palette;
  final ChatWallpaper wallpaper;
  final double fontSize;
  final double bubbleRadius;
  final bool isDark;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final incomingText = isDark ? const Color(0xFFF2F6FA) : const Color(0xFF1A1F24);
    final incomingMeta = palette.mutedText;
    final clampedRadius = bubbleRadius.clamp(6.0, 22.0);
    final tailRadius = (clampedRadius * 0.3).clamp(3.0, 6.0);

    return BriskGlassSurface(
      borderRadius: BorderRadius.circular(15),
      blurSigma: 8,
      tint: palette.chatBg,
      opacity: 0.96,
      borderColor: _glassBorderColor(isDark),
      borderWidth: 0.9,
      showSpecularHighlight: true,
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.06),
          blurRadius: 16,
          spreadRadius: -2,
          offset: const Offset(0, 5),
        ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 164),
        child: ChatWallpaperLayer(
        wallpaper: wallpaper,
        baseColor: palette.chatBg,
        accent: palette.accent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: palette.datePillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  strings.isRtl ? 'امروز' : 'Today',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: palette.datePillText,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  padding: const EdgeInsets.fromLTRB(12, 7, 12, 6),
                  decoration: BoxDecoration(
                    color: palette.incomingBubble,
                    border: Border.all(color: palette.incomingBorder),
                    borderRadius: BorderRadiusDirectional.only(
                      topStart: Radius.circular(clampedRadius),
                      topEnd: Radius.circular(clampedRadius),
                      bottomEnd: Radius.circular(clampedRadius),
                      bottomStart: Radius.circular(tailRadius),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          strings.isRtl ? 'تم جدید خیلی تمیز به نظر می‌رسد!' : 'New theme looks super clean!',
                          style: TextStyle(fontSize: fontSize, color: incomingText, height: 1.3),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '09:41',
                        style: TextStyle(fontSize: 10, color: incomingMeta),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 330),
                  padding: const EdgeInsets.fromLTRB(12, 7, 10, 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [palette.outgoingBubbleTop, palette.outgoingBubbleBottom],
                    ),
                    borderRadius: BorderRadiusDirectional.only(
                      topStart: Radius.circular(clampedRadius),
                      topEnd: Radius.circular(clampedRadius),
                      bottomStart: Radius.circular(clampedRadius),
                      bottomEnd: Radius.circular(tailRadius),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          !kIsWeb && Platform.isWindows
                              ? (strings.isRtl
                                  ? 'سریع، خوانا و سبک روی ویندوز.'
                                  : 'Fast, crisp, and light on Windows.')
                              : (strings.isRtl
                                  ? 'سریع، خوانا و سبک روی macOS.'
                                  : 'Fast, crisp, and light on macOS.'),
                          style: TextStyle(fontSize: fontSize, color: palette.outgoingText, height: 1.3),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '09:42',
                        style: TextStyle(fontSize: 10, color: palette.outgoingMeta),
                      ),
                      const SizedBox(width: 3),
                      Icon(Icons.done_all_rounded, size: 13, color: palette.outgoingMeta),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _ThemePresetCard extends StatelessWidget {
  const _ThemePresetCard({
    required this.preset,
    required this.accentColor,
    required this.selected,
    required this.activePalette,
    required this.isDark,
    required this.onTap,
  });

  final BriskThemePreset preset;
  final Color accentColor;
  final bool selected;
  final BriskPalette activePalette;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final preview = BriskPalette.forPreset(preset, accentColor);
    final labelColor = isDark ? Colors.white : const Color(0xFF1A1F24);

    return BriskGlassSurface(
      borderRadius: BorderRadius.circular(14),
      blurSigma: 10,
      tint: isDark ? activePalette.surfaceElevated : Colors.white,
      opacity: isDark ? 0.68 : 0.78,
      borderColor: selected ? activePalette.accent : _glassBorderColor(isDark),
      borderWidth: selected ? 1.7 : 0.9,
      showSpecularHighlight: !selected,
      shadows: const [],
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: preview.chatBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: preview.divider),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      Container(width: 24, color: preview.sidebarBg),
                      Container(width: 1, color: preview.divider),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  width: 32,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: preview.incomingBubble,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  width: 34,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [preview.outgoingBubbleTop, preview.outgoingBubbleBottom],
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        preset.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? activePalette.accent : labelColor,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_circle_rounded, size: 14, color: activePalette.accent),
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

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  final BriskAccent accent;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF334155);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: accent.color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? (isDark ? Colors.white : const Color(0xFF1A1F24))
                      : Colors.transparent,
                  width: 2.2,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: accent.color.withValues(alpha: 0.45),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: selected
                  ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 4),
            Text(
              accent.label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? palette.accent : textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WallpaperChip extends StatelessWidget {
  const _WallpaperChip({
    required this.wallpaper,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  final ChatWallpaper wallpaper;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = selected
        ? palette.accent
        : (isDark ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF28313A));

    return Material(
      color: selected
          ? palette.accent.withValues(alpha: isDark ? 0.16 : 0.11)
          : (isDark
              ? palette.surfaceElevated.withValues(alpha: 0.68)
              : Colors.white.withValues(alpha: 0.78)),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 5, 11, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? palette.accent : _glassBorderColor(isDark),
              width: selected ? 1.5 : 0.9,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 24,
                height: 20,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: palette.divider),
                ),
                clipBehavior: Clip.antiAlias,
                child: ChatWallpaperLayer(
                  wallpaper: wallpaper,
                  baseColor: palette.chatBg,
                  accent: palette.accent,
                  child: const SizedBox.expand(),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                wallpaper.label,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.keys,
    required this.description,
    required this.palette,
    required this.isDark,
  });

  final String keys;
  final String description;
  final BriskPalette palette;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? Colors.white.withValues(alpha: 0.88) : const Color(0xFF1A1F24);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              description,
              style: TextStyle(fontSize: 12.8, color: textColor),
            ),
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 42),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.codeBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.divider),
            ),
            child: Text(
              keys,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFamily: 'SF Mono',
                fontFamilyFallback: const ['Menlo', 'monospace'],
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanguageCard extends StatelessWidget {
  const _LanguageCard({
    required this.title,
    required this.subtitle,
    required this.code,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String code;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);

    return BriskGlassSurface(
      borderRadius: BorderRadius.circular(15),
      blurSigma: 12,
      tint: isDark ? palette.surfaceElevated : Colors.white,
      opacity: isDark ? 0.68 : 0.78,
      borderColor: selected ? palette.accent : _glassBorderColor(isDark),
      borderWidth: selected ? 1.6 : 0.9,
      showSpecularHighlight: !selected,
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.045),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          hoverColor: isDark
              ? Colors.white.withValues(alpha: 0.045)
              : Colors.black.withValues(alpha: 0.03),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: selected
                        ? palette.accent.withValues(alpha: isDark ? 0.22 : 0.14)
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.065)
                            : Colors.black.withValues(alpha: 0.045)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    code,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? palette.accent : palette.mutedText,
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: primaryText),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(fontSize: 11.8, color: palette.mutedText),
                      ),
                    ],
                  ),
                ),
                Icon(
                  selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  size: 20,
                  color: selected ? palette.accent : palette.mutedText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Active Sessions (DevicesService)
// =============================================================================

IconData _deviceHeuristicIcon(String? displayName, String deviceId) {
  final haystack = '${displayName ?? ''} $deviceId'.toLowerCase();
  if (haystack.contains('macos') ||
      haystack.contains('macbook') ||
      haystack.contains('imac') ||
      haystack.contains('darwin') ||
      haystack.contains('desktop') ||
      haystack.contains('windows') ||
      haystack.contains('linux') ||
      haystack.contains('brisk') ||
      haystack.contains('electron') ||
      haystack.contains('mac')) {
    return Icons.laptop_mac_rounded;
  }
  if (haystack.contains('ios') ||
      haystack.contains('iphone') ||
      haystack.contains('ipad') ||
      haystack.contains('android') ||
      haystack.contains('mobile') ||
      haystack.contains('phone') ||
      haystack.contains('element x') ||
      haystack.contains('elementx')) {
    return Icons.phone_iphone_rounded;
  }
  if (haystack.contains('web') ||
      haystack.contains('browser') ||
      haystack.contains('chrome') ||
      haystack.contains('safari') ||
      haystack.contains('firefox') ||
      haystack.contains('edge') ||
      haystack.contains('brave') ||
      haystack.contains('opera') ||
      haystack.contains('arc')) {
    return Icons.language_rounded;
  }
  return Icons.devices_rounded;
}

String _formatLastSeen(DateTime? lastSeenAt, AppStrings s) {
  if (lastSeenAt == null) {
    return s.isRtl ? 'زمان نامشخص' : 'Unknown';
  }
  final now = DateTime.now();
  final diff = now.difference(lastSeenAt);
  if (diff.inSeconds < 60 && !diff.isNegative) {
    return s.isRtl ? 'لحظاتی پیش' : 'Just now';
  }
  if (diff.inMinutes < 60 && !diff.isNegative) {
    final m = diff.inMinutes;
    return s.isRtl ? '$m دقیقه پیش' : '${m}m ago';
  }
  if (diff.inHours < 24 && !diff.isNegative) {
    final h = diff.inHours;
    return s.isRtl ? '$h ساعت پیش' : '${h}h ago';
  }
  if (diff.inDays < 7 && !diff.isNegative) {
    final d = diff.inDays;
    return s.isRtl ? '$d روز پیش' : '${d}d ago';
  }

  const enMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  const faMonths = [
    'ژانویه', 'فوریه', 'مارس', 'آوریل', 'مه', 'ژوئن',
    'ژوئیه', 'اوت', 'سپتامبر', 'اکتبر', 'نوامبر', 'دسامبر',
  ];
  final monthName = s.isRtl
      ? faMonths[lastSeenAt.month - 1]
      : enMonths[lastSeenAt.month - 1];
  final day = lastSeenAt.day;
  if (lastSeenAt.year == now.year) {
    return s.isRtl ? '$day $monthName' : '$monthName $day';
  }
  return s.isRtl
      ? '$day $monthName ${lastSeenAt.year}'
      : '$monthName $day, ${lastSeenAt.year}';
}

class _ActiveSessionsSummaryCard extends StatelessWidget {
  const _ActiveSessionsSummaryCard({
    required this.session,
    required this.activeCount,
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.animationsEnabled,
    required this.onManage,
  });

  final SessionInfo? session;
  final int? activeCount;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final bool animationsEnabled;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final count = activeCount;
    final statusLine = session == null
        ? (strings.isRtl ? 'ابتدا وارد حساب شوید' : 'Sign in to manage devices')
        : (count == null
            ? (strings.isRtl
                ? 'مشاهده و مدیریت دستگاه‌های متصل'
                : 'View and terminate connected devices')
            : (count <= 1
                ? (strings.isRtl
                    ? 'فقط همین دستگاه متصل است'
                    : 'Only this device is signed in')
                : (strings.isRtl
                    ? '$count نشست فعال در حساب شما'
                    : '$count active sessions on this account')));

    return _SettingsCard(
      palette: palette,
      isDark: isDark,
      child: InkWell(
        hoverColor: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : Colors.black.withValues(alpha: 0.03),
        onTap: onManage,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              _LeadingIconBadge(
                icon: Icons.devices_other_rounded,
                palette: palette,
                isDark: isDark,
                color: _kOnlineGreen,
                size: 32,
                iconSize: 17,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            strings.isRtl ? 'دستگاه‌ها و نشست‌های فعال' : 'Connected devices',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.2,
                              fontWeight: FontWeight.w600,
                              color: primaryText,
                            ),
                          ),
                        ),
                        if (session != null) ...[
                          const SizedBox(width: 9),
                          BriskPulseHalo(
                            color: _kOnlineGreen,
                            animate: animationsEnabled,
                            radiusSpread: 4.5,
                            rings: 2,
                            maxOpacity: 0.30,
                            strokeWidth: 1.0,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: const BoxDecoration(
                                color: _kOnlineGreen,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      statusLine,
                      style: TextStyle(fontSize: 11.6, color: palette.mutedText),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: palette.accent.withValues(alpha: isDark ? 0.28 : 0.20),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      strings.isRtl ? 'مدیریت' : 'Manage',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      strings.isRtl
                          ? Icons.chevron_left_rounded
                          : Icons.chevron_right_rounded,
                      size: 15,
                      color: palette.accent,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActiveSessionsSection extends StatefulWidget {
  const _ActiveSessionsSection({
    required this.session,
    required this.devicesService,
    required this.onShowSnack,
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.animationsEnabled,
    this.initialDevices,
    this.onDevicesUpdated,
  });

  final SessionInfo? session;
  final DevicesService devicesService;
  final List<MatrixDeviceSession>? initialDevices;
  final void Function(SessionInfo session, List<MatrixDeviceSession> devices)? onDevicesUpdated;
  final void Function(String message, {IconData icon}) onShowSnack;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final bool animationsEnabled;

  @override
  State<_ActiveSessionsSection> createState() => _ActiveSessionsSectionState();
}

class _ActiveSessionsSectionState extends State<_ActiveSessionsSection> {
  List<MatrixDeviceSession> _devices = const [];
  bool _hasLoaded = false;
  bool _loading = false;
  String? _error;
  final Set<String> _busyDeviceIds = <String>{};
  bool _terminatingAll = false;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialDevices != null) {
      _devices = widget.initialDevices!;
      _hasLoaded = true;
    }
    if (widget.session != null) {
      _loadDevices();
    }
  }

  @override
  void didUpdateWidget(covariant _ActiveSessionsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = _keyFor(oldWidget.session);
    final newKey = _keyFor(widget.session);
    if (oldKey != newKey) {
      _devices = const [];
      _hasLoaded = false;
      _error = null;
      _busyDeviceIds.clear();
      _terminatingAll = false;
      if (widget.session != null) {
        _loadDevices();
      }
    }
  }

  String? _keyFor(SessionInfo? session) {
    if (session == null) return null;
    return '${session.homeserverUrl}|${session.userId}|${session.deviceId}';
  }

  Future<void> _loadDevices() async {
    final session = widget.session;
    if (session == null) return;
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devices = await widget.devicesService.listDevices(session: session);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _devices = devices;
        _hasLoaded = true;
        _loading = false;
        _error = null;
      });
      widget.onDevicesUpdated?.call(session, devices);
    } on DevicesServiceException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _terminateSingle(MatrixDeviceSession device) async {
    final session = widget.session;
    final s = widget.strings;
    if (session == null || _busyDeviceIds.contains(device.deviceId) || _terminatingAll) {
      return;
    }

    final confirmed = await _showConfirmDialog(
      title: s.isRtl ? 'پایان دادن به این نشست؟' : 'Terminate this session?',
      message: s.isRtl
          ? 'نشست «${device.label}» از حساب شما خارج می‌شود و برای استفاده دوباره باید وارد شود.'
          : '"${device.label}" (${device.deviceId}) will be signed out of your account immediately.',
      confirmLabel: s.isRtl ? 'پایان نشست' : 'Terminate',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyDeviceIds.add(device.deviceId));
    try {
      final ok = await _executeWithOptionalPassword(
        action: (password) => widget.devicesService.deleteDevice(
          session: session,
          deviceId: device.deviceId,
          password: password,
        ),
        promptSubtitle: s.isRtl
            ? 'برای پایان دادن به نشست «${device.label}» رمز عبور حساب خود را وارد کنید.'
            : 'Enter your account password to terminate "${device.label}".',
      );
      if (ok && mounted) {
        await _loadDevices();
        widget.onShowSnack(
          s.isRtl ? 'نشست «${device.label}» پایان یافت' : 'Terminated session "${device.label}"',
          icon: Icons.verified_user_outlined,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyDeviceIds.remove(device.deviceId));
      }
    }
  }

  Future<void> _terminateAllOther(List<MatrixDeviceSession> otherSessions) async {
    final session = widget.session;
    final s = widget.strings;
    if (session == null || otherSessions.isEmpty || _terminatingAll) return;

    final count = otherSessions.length;
    final confirmed = await _showConfirmDialog(
      title: s.isRtl ? 'پایان همه نشست‌های دیگر؟' : 'Terminate all other sessions?',
      message: s.isRtl
          ? '$count نشست دیگر از حساب شما خارج می‌شوند. فقط همین دستگاه متصل باقی می‌ماند.'
          : '$count other active ${count == 1 ? 'session' : 'sessions'} will be signed out. Only this device will remain connected.',
      confirmLabel: s.isRtl ? 'پایان همه' : 'Terminate all',
    );
    if (!confirmed || !mounted) return;

    final ids = otherSessions.map((d) => d.deviceId).toList(growable: false);
    setState(() => _terminatingAll = true);
    try {
      final ok = await _executeWithOptionalPassword(
        action: (password) => widget.devicesService.deleteDevices(
          session: session,
          deviceIds: ids,
          password: password,
        ),
        promptSubtitle: s.isRtl
            ? 'برای پایان دادن به $count نشست دیگر رمز عبور حساب خود را وارد کنید.'
            : 'Enter your account password to terminate $count other ${count == 1 ? 'session' : 'sessions'}.',
      );
      if (ok && mounted) {
        await _loadDevices();
        widget.onShowSnack(
          s.isRtl
              ? '$count نشست دیگر با موفقیت پایان یافت'
              : 'Terminated $count other ${count == 1 ? 'session' : 'sessions'}',
          icon: Icons.verified_user_outlined,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _terminatingAll = false);
      }
    }
  }

  Future<bool> _executeWithOptionalPassword({
    required Future<void> Function(String? password) action,
    required String promptSubtitle,
  }) async {
    String? password;
    String? dialogError;
    final s = widget.strings;

    while (mounted) {
      try {
        await action(password);
        return true;
      } on DevicesServiceException catch (e) {
        if (!mounted) return false;
        if (e.needsPassword) {
          dialogError = password == null ? null : e.message;
          final entered = await showDialog<String>(
            context: context,
            barrierColor: Colors.black.withValues(alpha: 0.46),
            builder: (_) => _PasswordPromptDialog(
              palette: widget.palette,
              isDark: widget.isDark,
              strings: s,
              subtitle: promptSubtitle,
              errorText: dialogError,
            ),
          );
          if (entered == null || entered.isEmpty) {
            return false;
          }
          password = entered;
          continue;
        }
        widget.onShowSnack(e.message, icon: Icons.error_outline_rounded);
        return false;
      } catch (e) {
        if (!mounted) return false;
        widget.onShowSnack(e.toString(), icon: Icons.error_outline_rounded);
        return false;
      }
    }
    return false;
  }

  Future<bool> _showConfirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final s = widget.strings;
    final p = widget.palette;
    final dark = widget.isDark;
    final primaryText = dark ? Colors.white : const Color(0xFF1A1F24);

    final result = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.46),
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: BriskGlassSurface(
              borderRadius: BorderRadius.circular(18),
              blurSigma: 24,
              tint: dark ? p.sidebarBg : Colors.white,
              opacity: dark ? 0.90 : 0.94,
              borderColor: _glassBorderColor(dark),
              borderWidth: 1.0,
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: _kCoralDanger.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _kCoralDanger.withValues(alpha: 0.30),
                            width: 0.7,
                          ),
                        ),
                        child: const Icon(
                          Icons.power_settings_new_rounded,
                          size: 18,
                          color: _kCoralDanger,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: primaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 12.8,
                      color: p.mutedText,
                      height: 1.48,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: Text(s.cancel),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: _kCoralDanger,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(confirmLabel),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = widget.isDark;
    final s = widget.strings;
    final session = widget.session;
    final primaryText = dark ? Colors.white : const Color(0xFF1A1F24);

    if (session == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            title: s.isRtl ? 'نشست‌های فعال' : 'ACTIVE SESSIONS',
            palette: p,
            isRtl: s.isRtl,
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            palette: p,
            isDark: dark,
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                _LeadingIconBadge(icon: Icons.devices_rounded, palette: p, isDark: dark),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s.isRtl
                        ? 'برای مشاهده و مدیریت نشست‌های فعال، وارد حساب کاربری شوید.'
                        : 'Sign in to inspect and manage your active sessions.',
                    style: TextStyle(fontSize: 12.5, color: p.mutedText),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    MatrixDeviceSession? currentDevice;
    final otherSessions = <MatrixDeviceSession>[];
    for (final d in _devices) {
      if (d.isCurrent) {
        currentDevice = d;
      } else {
        otherSessions.add(d);
      }
    }
    final thisDevice = currentDevice ??
        MatrixDeviceSession(
          deviceId: session.deviceId,
          displayName: s.isRtl ? 'این دستگاه' : 'This device',
          isCurrent: true,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _SectionHeader(
              title: s.isRtl ? 'نشست‌های فعال' : 'ACTIVE SESSIONS',
              palette: p,
              isRtl: s.isRtl,
            ),
            if (_hasLoaded) ...[
              const SizedBox(width: 4),
              _ValuePill(text: '${_devices.length}', palette: p),
            ],
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: p.accent,
              ),
              onPressed: _loading ? null : _loadDevices,
              icon: _loading
                  ? SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                    )
                  : const Icon(Icons.refresh_rounded, size: 15),
              label: Text(
                s.isRtl ? 'به‌روزرسانی' : 'Refresh',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_error != null) ...[
          BriskGlassSurface(
            borderRadius: BorderRadius.circular(14),
            blurSigma: 10,
            tint: _kCoralDanger,
            opacity: dark ? 0.13 : 0.08,
            borderColor: _kCoralDanger.withValues(alpha: dark ? 0.34 : 0.28),
            borderWidth: 0.9,
            showSpecularHighlight: false,
            shadows: const [],
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                const Icon(Icons.wifi_off_rounded, size: 18, color: _kCoralDanger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: dark ? const Color(0xFFFFB6B9) : const Color(0xFF9F2A30),
                      height: 1.35,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: _kCoralDanger,
                  ),
                  onPressed: _loading ? null : _loadDevices,
                  child: Text(
                    s.isRtl ? 'تلاش مجدد' : 'Retry',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        BriskSpringAppear(
          enabled: widget.animationsEnabled,
          offset: const Offset(0, 6),
          initialScale: 0.985,
          duration: BriskDurations.spring,
          child: _SettingsCard(
            palette: p,
            isDark: dark,
            borderColor: _kOnlineGreen.withValues(alpha: dark ? 0.28 : 0.24),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _kOnlineGreen.withValues(alpha: dark ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _kOnlineGreen.withValues(alpha: dark ? 0.30 : 0.22),
                      width: 0.75,
                    ),
                  ),
                  child: Icon(
                    _deviceHeuristicIcon(thisDevice.displayName, thisDevice.deviceId),
                    size: 19,
                    color: _kOnlineGreen,
                  ),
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
                              thisDevice.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: primaryText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: _kOnlineGreen.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              s.isRtl ? 'این دستگاه' : 'This device',
                              style: const TextStyle(
                                fontSize: 10.2,
                                fontWeight: FontWeight.w600,
                                color: _kOnlineGreen,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            [
                              thisDevice.deviceId,
                              if (thisDevice.lastSeenIp?.trim().isNotEmpty == true)
                                thisDevice.lastSeenIp!.trim(),
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.4,
                              fontFamily: 'SF Mono',
                              fontFamilyFallback: const ['Menlo', 'monospace'],
                              color: p.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BriskPulseHalo(
                      color: _kOnlineGreen,
                      animate: widget.animationsEnabled,
                      radiusSpread: 5.5,
                      rings: 2,
                      maxOpacity: 0.34,
                      strokeWidth: 1.1,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: _kOnlineGreen,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Text(
                      s.isRtl ? 'همین دستگاه' : 'Online now',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _kOnlineGreen,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_loading && !_hasLoaded)
          _SettingsCard(
            palette: p,
            isDark: dark,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                ),
                const SizedBox(width: 10),
                Text(
                  s.isRtl ? 'در حال دریافت فهرست نشست‌ها…' : 'Loading active sessions…',
                  style: TextStyle(fontSize: 12.2, color: p.mutedText),
                ),
              ],
            ),
          )
        else if (_hasLoaded && otherSessions.isEmpty && _error == null)
          _SettingsCard(
            palette: p,
            isDark: dark,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                _LeadingIconBadge(
                  icon: Icons.verified_user_outlined,
                  palette: p,
                  isDark: dark,
                  color: _kOnlineGreen,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.isRtl ? 'نشست فعال دیگری وجود ندارد' : 'No other active sessions',
                        style: TextStyle(
                          fontSize: 12.8,
                          fontWeight: FontWeight.w600,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      Text(
                        s.isRtl
                            ? 'در حال حاضر فقط همین دستگاه به حساب شما متصل است.'
                            : 'Only this device is currently signed in to your account.',
                        style: TextStyle(fontSize: 11.4, color: p.mutedText),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else if (otherSessions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6, end: 6, bottom: 6),
            child: Text(
              s.isRtl
                  ? 'سایر نشست‌های فعال (${otherSessions.length})'
                  : 'OTHER ACTIVE SESSIONS (${otherSessions.length})',
              style: TextStyle(
                fontSize: 10.6,
                fontWeight: FontWeight.w600,
                letterSpacing: s.isRtl ? 0.0 : 0.55,
                color: p.mutedText,
              ),
            ),
          ),
          _SettingsCard(
            palette: p,
            isDark: dark,
            child: Column(
              children: [
                for (int i = 0; i < otherSessions.length; i++) ...[
                  _DeviceSessionRow(
                    device: otherSessions[i],
                    busy: _terminatingAll || _busyDeviceIds.contains(otherSessions[i].deviceId),
                    palette: p,
                    isDark: dark,
                    strings: s,
                    onTerminate: () => _terminateSingle(otherSessions[i]),
                  ),
                  if (i < otherSessions.length - 1)
                    _SettingsDivider(isDark: dark, indent: 56),
                ],
                _SettingsDivider(isDark: dark, indent: 0),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.isRtl
                              ? 'خروج همزمان از تمام دستگاه‌های قدیمی‌تر'
                              : 'Sign out all other devices at once',
                          style: TextStyle(fontSize: 11.6, color: p.mutedText),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kCoralDanger,
                          backgroundColor: _kCoralDanger.withValues(alpha: dark ? 0.12 : 0.07),
                          side: BorderSide(color: _kCoralDanger.withValues(alpha: 0.36)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: _terminatingAll
                            ? null
                            : () => _terminateAllOther(otherSessions),
                        icon: _terminatingAll
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: _kCoralDanger,
                                ),
                              )
                            : const Icon(Icons.logout_rounded, size: 15),
                        label: Text(
                          s.isRtl ? 'پایان همه نشست‌های دیگر' : 'Terminate All Other Sessions',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _DeviceSessionRow extends StatelessWidget {
  const _DeviceSessionRow({
    required this.device,
    required this.busy,
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.onTerminate,
  });

  final MatrixDeviceSession device;
  final bool busy;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final VoidCallback onTerminate;

  @override
  Widget build(BuildContext context) {
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);
    final lastSeen = _formatLastSeen(device.lastSeenAt, strings);
    final ip = device.lastSeenIp?.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          _LeadingIconBadge(
            icon: _deviceHeuristicIcon(device.displayName, device.deviceId),
            palette: palette,
            isDark: isDark,
            size: 32,
            iconSize: 17,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.1,
                    fontWeight: FontWeight.w600,
                    color: primaryText,
                  ),
                ),
                const SizedBox(height: 2.5),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        ip != null && ip.isNotEmpty
                            ? '${device.deviceId} · $ip'
                            : device.deviceId,
                        style: TextStyle(
                          fontSize: 11.2,
                          fontFamily: 'SF Mono',
                          fontFamilyFallback: const ['Menlo', 'monospace'],
                          color: palette.mutedText,
                        ),
                      ),
                    ),
                    Text(
                      '· $lastSeen',
                      style: TextStyle(
                        fontSize: 11.2,
                        color: palette.mutedText.withValues(alpha: 0.88),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: _kCoralDanger,
              side: BorderSide(color: _kCoralDanger.withValues(alpha: 0.34)),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: busy ? null : onTerminate,
            child: busy
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: _kCoralDanger,
                    ),
                  )
                : Text(
                    strings.isRtl ? 'پایان نشست' : 'Terminate',
                    style: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PasswordPromptDialog extends StatefulWidget {
  const _PasswordPromptDialog({
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.subtitle,
    this.errorText,
  });

  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final String subtitle;
  final String? errorText;

  @override
  State<_PasswordPromptDialog> createState() => _PasswordPromptDialogState();
}

class _PasswordPromptDialogState extends State<_PasswordPromptDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text;
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = widget.isDark;
    final s = widget.strings;
    final primaryText = dark ? Colors.white : const Color(0xFF1A1F24);

    return Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 410),
          child: BriskGlassSurface(
            borderRadius: BorderRadius.circular(18),
            blurSigma: 24,
            tint: dark ? p.sidebarBg : Colors.white,
            opacity: dark ? 0.90 : 0.94,
            borderColor: _glassBorderColor(dark),
            borderWidth: 1.0,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: p.accent.withValues(alpha: 0.28),
                          width: 0.7,
                        ),
                      ),
                      child: Icon(Icons.lock_outline_rounded, size: 18, color: p.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.isRtl ? 'تایید رمز عبور لازم است' : 'Password Required',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 11),
                Text(
                  widget.subtitle,
                  style: TextStyle(fontSize: 12.6, color: p.mutedText, height: 1.45),
                ),
                if (widget.errorText != null && widget.errorText!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _kCoralDanger.withValues(alpha: dark ? 0.14 : 0.08),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _kCoralDanger.withValues(alpha: 0.32)),
                    ),
                    child: Text(
                      widget.errorText!,
                      style: TextStyle(
                        fontSize: 11.8,
                        color: dark ? const Color(0xFFFFB6B9) : const Color(0xFF9F2A30),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: _controller,
                  obscureText: _obscure,
                  autofocus: true,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: s.isRtl ? 'رمز عبور حساب کاربری' : 'Account password',
                    filled: true,
                    fillColor: dark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.black.withValues(alpha: 0.045),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: _glassBorderColor(dark)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: _glassBorderColor(dark)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: p.accent.withValues(alpha: 0.65), width: 1.2),
                    ),
                    suffixIcon: IconButton(
                      tooltip: _obscure
                          ? (s.isRtl ? 'نمایش رمز' : 'Show password')
                          : (s.isRtl ? 'پنهان کردن رمز' : 'Hide password'),
                      icon: Icon(
                        _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        size: 18,
                        color: p.mutedText,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(s.cancel),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _kCoralDanger,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _submit,
                      child: Text(s.isRtl ? 'تایید و پایان نشست' : 'Confirm'),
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

class _LastSeenAndProfileCard extends StatelessWidget {
  const _LastSeenAndProfileCard({
    required this.controller,
    required this.palette,
    required this.isDark,
    required this.strings,
  });

  final AppController controller;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = strings;
    final p = palette;
    return ListenableBuilder(
      listenable: c.presenceStore,
      builder: (_, _) {
        final privacy = c.presenceStore.lastSeenPrivacy;
        final label = switch (privacy) {
          LastSeenPrivacy.everybody => s.isRtl ? 'همه' : 'Everybody',
          LastSeenPrivacy.contacts => s.isRtl ? 'مخاطبین' : 'Contacts',
          LastSeenPrivacy.nobody => s.isRtl ? 'هیچ‌کس' : 'Nobody',
        };
        final actSub = c.presenceStore.myProfile != null
            ? formatActivitySubtitle(c.presenceStore.myProfile!, isRtl: s.isRtl)
            : null;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.incomingBubble,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _LeadingIconBadge(
                    icon: Icons.visibility_outlined,
                    color: const Color(0xFF34C759),
                    palette: p,
                    isDark: isDark,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isRtl ? 'آخرین بازدید و وضعیت آنلاین' : 'Last Seen & Online',
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          s.isRtl ? 'چه کسانی زمان آنلاین بودن شما را ببینند' : 'Who can see when you were last online',
                          style: TextStyle(fontSize: 11.5, color: p.mutedText),
                        ),
                      ],
                    ),
                  ),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<LastSeenPrivacy>(
                      value: privacy,
                      borderRadius: BorderRadius.circular(10),
                      style: TextStyle(fontSize: 12.5, color: p.accent, fontWeight: FontWeight.w600),
                      items: [
                        DropdownMenuItem(
                          value: LastSeenPrivacy.everybody,
                          child: Text(s.isRtl ? 'همه' : 'Everybody'),
                        ),
                        DropdownMenuItem(
                          value: LastSeenPrivacy.contacts,
                          child: Text(s.isRtl ? 'مخاطبین' : 'Contacts'),
                        ),
                        DropdownMenuItem(
                          value: LastSeenPrivacy.nobody,
                          child: Text(s.isRtl ? 'هیچ‌کس' : 'Nobody'),
                        ),
                      ],
                      onChanged: (next) {
                        if (next != null) unawaited(c.updateLastSeenPrivacy(next));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 0),
            ],
          ),
        );
      },
    );
  }
}
class _ProfileFormValueRow extends StatelessWidget {
  const _ProfileFormValueRow({
    required this.label,
    required this.value,
    required this.palette,
    required this.isDark,
    this.valueColor,
    this.ltrValue = false,
    this.onTap,
  });

  final String label;
  final String value;
  final BriskPalette palette;
  final bool isDark;
  final Color? valueColor;
  final bool ltrValue;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final fg = isDark ? const Color(0xFFF0F4F8) : const Color(0xFF141C24);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w500, color: fg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Directionality(
                textDirection: ltrValue ? TextDirection.ltr : Directionality.of(context),
                child: Text(
                  value,
                  textAlign: isRtl && !ltrValue ? TextAlign.left : TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.2,
                    color: valueColor ?? palette.mutedText,
                  ),
                ),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                size: 18,
                color: palette.mutedText.withValues(alpha: 0.55),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AppLockSettingsCard extends StatelessWidget {
  const _AppLockSettingsCard({
    required this.controller,
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.onShowSnack,
  });

  final AppController controller;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final void Function(String message, {IconData icon}) onShowSnack;

  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> _showMobilePinSetupSheet(
    BuildContext context, {
    required bool isChange,
  }) async {
    final s = strings;
    final initialLen =
        controller.appLockService.passcodeLength == 6 ? 6 : 4;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MobilePinSetupSheet(
        palette: palette,
        isDark: isDark,
        strings: s,
        isChange: isChange,
        initialLength: initialLen,
      ),
    );
    if (result == null || !AppLockService.isValidPin(result)) return;
    await controller.appLockService.setPasscode(result);
    onShowSnack(
      s.isRtl ? 'پین ذخیره شد' : 'PIN saved',
      icon: Icons.lock_rounded,
    );
  }

  Future<void> _showSetPasscodeDialog(BuildContext context, {required bool isChange}) async {
    final p = palette;
    final s = strings;
    final first = TextEditingController();
    final confirm = TextEditingController();
    String? err;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: s.direction,
          child: AlertDialog(
            backgroundColor: p.sidebarBg,
            title: Text(
              isChange
                  ? (s.isRtl ? 'تغییر رمز عبور برنامه' : 'Change App Passcode')
                  : (s.isRtl ? 'تنظیم رمز عبور برنامه' : 'Set App Passcode'),
            ),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: first,
                    obscureText: true,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: s.isRtl ? 'پین یا رمز عبور جدید' : 'New PIN or password',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirm,
                    obscureText: true,
                    decoration: InputDecoration(
                      hintText: s.isRtl ? 'تکرار رمز عبور' : 'Confirm passcode',
                      errorText: err,
                    ),
                    onSubmitted: (_) {
                      final a = first.text;
                      if (a.isEmpty) {
                        setDlg(() => err = s.isRtl ? 'رمز نمی‌تواند خالی باشد' : 'Passcode cannot be empty');
                      } else if (a != confirm.text) {
                        setDlg(() => err = s.isRtl ? 'رمزها مطابقت ندارند' : 'Passcodes do not match');
                      } else {
                        Navigator.of(ctx).pop(a);
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(s.cancel)),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: p.accent),
                onPressed: () {
                  final a = first.text;
                  if (a.isEmpty) {
                    setDlg(() => err = s.isRtl ? 'رمز نمی‌تواند خالی باشد' : 'Passcode cannot be empty');
                  } else if (a != confirm.text) {
                    setDlg(() => err = s.isRtl ? 'رمزها مطابقت ندارند' : 'Passcodes do not match');
                  } else {
                    Navigator.of(ctx).pop(a);
                  }
                },
                child: Text(s.isRtl ? 'ذخیره' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
    first.dispose();
    confirm.dispose();
    if (result == null) return;
    await controller.appLockService.setPasscode(result);
    onShowSnack(
      s.isRtl ? 'رمز عبور برنامه ذخیره شد' : 'App passcode saved',
      icon: Icons.lock_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final s = strings;
    final lock = controller.appLockService;
    final isMobile = _isMobile;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final isWindows = !kIsWeb && Platform.isWindows;
    final isIos = !kIsWeb && Platform.isIOS;
    final storageLabel = isAndroid
        ? 'Android Keystore'
        : (isWindows
            ? 'Windows Credential Manager'
            : (isIos ? 'iOS Keychain' : 'macOS Keychain'));

    return ListenableBuilder(
      listenable: lock,
      builder: (_, _) {
        final options = const <(int, String, String)>[
          (0, 'Manual', 'دستی'),
          (1, '1 min', '۱ دقیقه'),
          (5, '5 min', '۵ دقیقه'),
          (15, '15 min', '۱۵ دقیقه'),
          (60, '1 hour', '۱ ساعت'),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionHeader(
              title: isMobile
                  ? (s.isRtl ? 'قفل پین و اثر انگشت' : 'PIN LOCK & BIOMETRICS')
                  : (isWindows && !lock.biometricsAvailable
                      ? (s.isRtl ? 'قفل برنامه و رمز عبور' : 'APP LOCK & PASSCODE')
                      : (s.isRtl ? 'قفل برنامه و اثر انگشت' : 'APP LOCK & PASSCODE')),
              palette: p,
              isRtl: s.isRtl,
            ),
            const SizedBox(height: 8),
            _SettingsCard(
              palette: p,
              isDark: isDark,
              child: Column(
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 540;
                      final iconBadge = _LeadingIconBadge(
                        icon: lock.isEnabled ? Icons.lock_rounded : Icons.lock_open_rounded,
                        color: lock.isEnabled ? const Color(0xFF2EA67D) : p.accent,
                        palette: p,
                        isDark: isDark,
                      );
                      final titleWidget = Text(
                        isMobile
                            ? (lock.isEnabled
                                ? (s.isRtl ? 'قفل پین فعال است' : 'PIN lock enabled')
                                : (s.isRtl ? 'قفل پین غیرفعال است' : 'PIN lock disabled'))
                            : (lock.isEnabled
                                ? (s.isRtl ? 'قفل برنامه فعال است' : 'Passcode lock enabled')
                                : (s.isRtl ? 'قفل برنامه غیرفعال است' : 'Passcode lock disabled')),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      );
                      final subtitleWidget = Text(
                        isMobile
                            ? (s.isRtl
                                ? 'پین عددی امن در $storageLabel ذخیره می‌شود'
                                : 'Numeric PIN stored securely in $storageLabel')
                            : (s.isRtl
                                ? 'پین/رمز عبور امن در $storageLabel ذخیره می‌شود'
                                : 'Stored securely in $storageLabel'),
                        style: TextStyle(fontSize: 11.5, color: p.mutedText),
                      );
                      final actionButtons = <Widget>[
                        if (lock.isEnabled) ...[
                          TextButton(
                            onPressed: () {
                              lock.lockNow();
                            },
                            child: Text(s.isRtl ? 'قفل الآن' : 'Lock Now'),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: _kCoralDanger),
                            onPressed: () async {
                              final confirmed = await showBriskDeleteConfirmDialog(
                                context,
                                title: isMobile
                                    ? (s.isRtl ? 'حذف قفل پین؟' : 'Remove PIN lock?')
                                    : (s.isRtl ? 'حذف قفل برنامه؟' : 'Remove passcode lock?'),
                                message: isMobile
                                    ? (s.isRtl
                                        ? 'پین و قفل برنامه از این دستگاه حذف می‌شود.'
                                        : 'Brisk will no longer require a PIN to open on this device.')
                                    : (s.isRtl
                                        ? 'رمز عبور و قفل برنامه از این دستگاه حذف می‌شود.'
                                        : 'Brisk will no longer require a passcode to open on this device.'),
                                confirmLabel: s.isRtl ? 'حذف' : 'Remove',
                                cancelLabel: s.isRtl ? 'لغو' : 'Cancel',
                                destructive: true,
                                isRtl: s.isRtl,
                              );
                              if (!confirmed || !context.mounted) return;
                              await lock.removePasscode();
                              onShowSnack(
                                isMobile
                                    ? (s.isRtl ? 'قفل پین حذف شد' : 'PIN lock removed')
                                    : (s.isRtl ? 'قفل برنامه حذف شد' : 'Passcode removed'),
                                icon: Icons.lock_open_rounded,
                              );
                            },
                            child: Text(s.isRtl ? 'حذف' : 'Remove'),
                          ),
                        ],
                        FilledButton.tonal(
                          onPressed: () => isMobile
                              ? _showMobilePinSetupSheet(
                                  context,
                                  isChange: lock.isEnabled,
                                )
                              : _showSetPasscodeDialog(
                                  context,
                                  isChange: lock.isEnabled,
                                ),
                          child: Text(
                            isMobile
                                ? (lock.isEnabled
                                    ? (s.isRtl ? 'تغییر پین' : 'Change PIN')
                                    : (s.isRtl ? 'تنظیم پین' : 'Set PIN'))
                                : (lock.isEnabled
                                    ? (s.isRtl ? 'تغییر' : 'Change')
                                    : (s.isRtl ? 'تنظیم رمز' : 'Set Passcode')),
                          ),
                        ),
                      ];

                      if (compact) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  iconBadge,
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        titleWidget,
                                        const SizedBox(height: 2),
                                        subtitleWidget,
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: actionButtons,
                              ),
                            ],
                          ),
                        );
                      }

                      return ListTile(
                        leading: iconBadge,
                        title: titleWidget,
                        subtitle: subtitleWidget,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: actionButtons,
                        ),
                      );
                    },
                  ),
                  if (lock.isEnabled) ...[
                    if (!isWindows || lock.biometricsAvailable) ...[
                      _SettingsDivider(isDark: isDark),
                      SwitchListTile(
                        secondary: _LeadingIconBadge(
                          icon: Icons.fingerprint_rounded,
                          color: p.accent,
                          palette: p,
                          isDark: isDark,
                        ),
                        title: Text(
                          isMobile
                              ? (s.isRtl
                                  ? 'بازگشایی با اثر انگشت / چهره'
                                  : 'Unlock with Fingerprint / Face')
                              : (isWindows
                                  ? (s.isRtl
                                      ? 'بازگشایی با Windows Hello'
                                      : 'Unlock with Windows Hello')
                                  : (s.isRtl ? 'بازگشایی با Touch ID' : 'Unlock with Touch ID')),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(
                          lock.biometricsAvailable
                              ? (isMobile
                                  ? (s.isRtl
                                      ? 'استفاده از بیومتریک دستگاه'
                                      : 'Use device biometrics')
                                  : (isWindows
                                      ? (s.isRtl
                                          ? 'استفاده از Windows Hello'
                                          : 'Use Windows Hello biometrics')
                                      : (s.isRtl
                                          ? 'استفاده از اثر انگشت مک'
                                          : 'Use macOS Touch ID fingerprint')))
                              : (isMobile
                                  ? (s.isRtl
                                      ? 'بیومتریک در این دستگاه در دسترس نیست'
                                      : 'Biometrics unavailable on this device')
                                  : (isWindows
                                      ? (s.isRtl
                                          ? 'Windows Hello در این دستگاه در دسترس نیست'
                                          : 'Windows Hello unavailable on this device')
                                      : (s.isRtl
                                          ? 'Touch ID در این دستگاه در دسترس نیست'
                                          : 'Touch ID unavailable on this device'))),
                          style: TextStyle(fontSize: 11.5, color: p.mutedText),
                        ),
                        value: lock.useTouchId && lock.biometricsAvailable,
                        onChanged: lock.biometricsAvailable
                            ? (v) => lock.setUseTouchId(v)
                            : null,
                      ),
                    ],
                    _SettingsDivider(isDark: isDark),
                    SwitchListTile(
                      secondary: _LeadingIconBadge(
                        icon: Icons.visibility_off_outlined,
                        color: const Color(0xFFE59738),
                        palette: p,
                        isDark: isDark,
                      ),
                      title: Text(
                        s.isRtl
                            ? 'پنهان کردن محتوای اعلان‌ها در حالت قفل'
                            : 'Hide notification previews when locked',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                      subtitle: Text(
                        s.isRtl
                            ? 'نام فرستنده و متن پیام در اعلان‌ها نمایش داده نمی‌شود'
                            : 'Masks sender name and message text on banners',
                        style: TextStyle(fontSize: 11.5, color: p.mutedText),
                      ),
                      value: lock.hideNotificationsWhenLocked,
                      onChanged: (v) => lock.setHideNotificationsWhenLocked(v),
                    ),
                    _SettingsDivider(isDark: isDark),
                    ListTile(
                      leading: _LeadingIconBadge(
                        icon: Icons.timer_outlined,
                        color: const Color(0xFF6B7FF2),
                        palette: p,
                        isDark: isDark,
                      ),
                      title: Text(
                        s.isRtl ? 'قفل خودکار' : 'Auto-lock timer',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                      trailing: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          value: lock.autoLockMinutes,
                          dropdownColor: p.sidebarBg,
                          items: [
                            for (final opt in options)
                              DropdownMenuItem(
                                value: opt.$1,
                                child: Text(s.isRtl ? opt.$3 : opt.$2),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) lock.setAutoLockMinutes(v);
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MobilePinSetupSheet extends StatefulWidget {
  const _MobilePinSetupSheet({
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.isChange,
    this.initialLength = 4,
  });

  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final bool isChange;
  final int initialLength;

  @override
  State<_MobilePinSetupSheet> createState() => _MobilePinSetupSheetState();
}

class _MobilePinSetupSheetState extends State<_MobilePinSetupSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeCtrl;
  Timer? _stepTimer;
  Timer? _clearTimer;

  late int _pinLength;
  bool _confirming = false;
  String _firstPin = '';
  String _digits = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _pinLength = widget.initialLength == 6 ? 6 : 4;
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _clearTimer?.cancel();
    _shakeCtrl.dispose();
    super.dispose();
  }

  void _selectLength(int length) {
    if (_confirming || _pinLength == length) return;
    HapticFeedback.selectionClick();
    _stepTimer?.cancel();
    setState(() {
      _pinLength = length;
      _digits = '';
      _errorText = null;
    });
  }

  void _onDigitTap(int digit) {
    if (_digits.length >= _pinLength) return;
    _clearTimer?.cancel();
    HapticFeedback.lightImpact();

    final next = '$_digits$digit';
    setState(() {
      _digits = next;
      _errorText = null;
    });

    if (next.length != _pinLength) return;

    if (!_confirming) {
      if (!AppLockService.isValidPin(next)) return;
      _stepTimer?.cancel();
      _stepTimer = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        setState(() {
          _firstPin = next;
          _digits = '';
          _confirming = true;
          _errorText = null;
        });
      });
      return;
    }

    if (next == _firstPin) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(next);
      return;
    }

    HapticFeedback.heavyImpact();
    setState(() {
      _errorText = widget.strings.isRtl
          ? 'پین‌ها مطابقت ندارند. دوباره تلاش کنید.'
          : "PINs don't match. Try again.";
    });
    _shakeCtrl.forward(from: 0);
    _clearTimer = Timer(const Duration(milliseconds: 260), () {
      if (!mounted) return;
      setState(() => _digits = '');
    });
  }

  void _onBackspace() {
    if (_digits.isEmpty) return;
    _clearTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _digits = _digits.substring(0, _digits.length - 1);
      _errorText = null;
    });
  }

  void _goBackToStepOne() {
    _stepTimer?.cancel();
    _clearTimer?.cancel();
    setState(() {
      _confirming = false;
      _firstPin = '';
      _digits = '';
      _errorText = null;
    });
  }

  Widget _lengthChip({
    required int length,
    required String label,
    required BriskPalette p,
    required bool isDark,
  }) {
    final selected = _pinLength == length;
    final activeBg = isDark ? const Color(0x26FFFFFF) : Colors.white;
    final activeText = isDark ? Colors.white : const Color(0xFF11181C);
    final inactiveText = p.mutedText;
    return Expanded(
      child: GestureDetector(
        onTap: () => _selectLength(length),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected && !isDark
                ? const [
                    BoxShadow(
                      color: Color(0x120F172A),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? activeText : inactiveText,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final p = widget.palette;
    final isDark = widget.isDark;
    const errorColor = Color(0xFFE0626E);

    final sheetBg = isDark ? const Color(0xFF12171F) : const Color(0xFFF6F7F9);
    final border = isDark ? const Color(0x1EFFFFFF) : const Color(0x140F172A);
    final primaryText =
        isDark ? const Color(0xFFF0F3F6) : const Color(0xFF11181C);
    final dotBorder = isDark ? const Color(0x47FFFFFF) : const Color(0x380F172A);
    final keyBg = isDark ? const Color(0x0DFFFFFF) : Colors.white;
    final keyBorder = isDark ? const Color(0x18FFFFFF) : const Color(0x140F172A);
    final keySplash =
        isDark ? const Color(0x1FFFFFFF) : p.accent.withValues(alpha: 0.12);
    final segBg = isDark ? const Color(0x0EFFFFFF) : const Color(0x100F172A);

    final title = _confirming
        ? (s.isRtl ? 'پین را دوباره وارد کنید' : 'Confirm your PIN')
        : (widget.isChange
            ? (s.isRtl ? 'پین جدید را وارد کنید' : 'Enter new PIN')
            : (s.isRtl ? 'پین خود را ایجاد کنید' : 'Create a PIN'));

    return Directionality(
      textDirection: s.direction,
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.mutedText.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: _confirming
                          ? TextButton(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                alignment: AlignmentDirectional.centerStart,
                              ),
                              onPressed: _goBackToStepOne,
                              child: Text(s.isRtl ? 'بازگشت' : 'Back'),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          color: primaryText,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 64,
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: IconButton(
                          tooltip: s.cancel,
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: p.mutedText,
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 36,
                  child: Center(
                    child: _confirming
                        ? Text(
                            s.isRtl
                                ? 'برای تأیید، همان پین $_pinLength رقمی را وارد کنید'
                                : 'Re-enter your $_pinLength-digit PIN',
                            style: TextStyle(fontSize: 12.5, color: p.mutedText),
                          )
                        : Container(
                            width: 196,
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: segBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: keyBorder),
                            ),
                            child: Row(
                              children: [
                                _lengthChip(
                                  length: 4,
                                  label: s.isRtl ? '۴ رقمی' : '4 digits',
                                  p: p,
                                  isDark: isDark,
                                ),
                                _lengthChip(
                                  length: 6,
                                  label: s.isRtl ? '۶ رقمی' : '6 digits',
                                  p: p,
                                  isDark: isDark,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 20),
                AnimatedBuilder(
                  animation: _shakeCtrl,
                  builder: (context, child) {
                    final t = _shakeCtrl.value;
                    final dx = t == 0.0
                        ? 0.0
                        : math.sin(t * math.pi * 6) * (1.0 - t) * 9.0;
                    return Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    );
                  },
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(_pinLength, (i) {
                        final filled = i < _digits.length;
                        final hasErr = _errorText != null;
                        final activeColor = hasErr ? errorColor : p.accent;
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: AnimatedScale(
                            scale: filled ? 1.12 : 1.0,
                            duration: const Duration(milliseconds: 140),
                            curve: Curves.easeOutBack,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              width: 13,
                              height: 13,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: filled
                                    ? activeColor
                                    : (hasErr
                                        ? errorColor.withValues(alpha: 0.14)
                                        : Colors.transparent),
                                border: Border.all(
                                  color: filled
                                      ? activeColor
                                      : (hasErr
                                          ? errorColor.withValues(alpha: 0.65)
                                          : dotBorder),
                                  width: 1.4,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                SizedBox(
                  height: 28,
                  child: Center(
                    child: _errorText != null
                        ? Text(
                            _errorText!,
                            style: const TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w500,
                              color: errorColor,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(height: 10),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final row in const [
                        [1, 2, 3],
                        [4, 5, 6],
                        [7, 8, 9],
                      ]) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var j = 0; j < row.length; j++) ...[
                              if (j > 0) const SizedBox(width: 24),
                              _buildDigitKey(
                                digit: row[j],
                                primaryText: primaryText,
                                keyBg: keyBg,
                                keyBorder: keyBorder,
                                keySplash: keySplash,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox.square(dimension: 68),
                          const SizedBox(width: 24),
                          _buildDigitKey(
                            digit: 0,
                            primaryText: primaryText,
                            keyBg: keyBg,
                            keyBorder: keyBorder,
                            keySplash: keySplash,
                          ),
                          const SizedBox(width: 24),
                          Tooltip(
                            message: s.isRtl ? 'حذف' : 'Delete',
                            child: Material(
                              color: Colors.transparent,
                              shape: const CircleBorder(),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _digits.isEmpty ? null : _onBackspace,
                                splashColor: keySplash,
                                child: SizedBox(
                                  width: 68,
                                  height: 68,
                                  child: Center(
                                    child: Icon(
                                      Icons.backspace_outlined,
                                      size: 23,
                                      color: _digits.isEmpty
                                          ? p.mutedText.withValues(alpha: 0.35)
                                          : primaryText.withValues(alpha: 0.85),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDigitKey({
    required int digit,
    required Color primaryText,
    required Color keyBg,
    required Color keyBorder,
    required Color keySplash,
  }) {
    return Material(
      color: keyBg,
      shape: CircleBorder(side: BorderSide(color: keyBorder)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _onDigitTap(digit),
        splashColor: keySplash,
        highlightColor: keySplash.withValues(alpha: 0.6),
        child: SizedBox(
          width: 68,
          height: 68,
          child: Center(
            child: Text(
              '$digit',
              style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w400,
                color: primaryText,
                height: 1.0,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _BackupAction { enable, restore, exportKeys, importKeys }

class _EncryptionBackupCard extends StatefulWidget {
  const _EncryptionBackupCard({
    required this.controller,
    required this.palette,
    required this.isDark,
    required this.strings,
    required this.onShowSnack,
    required this.onCopyText,
  });

  final AppController controller;
  final BriskPalette palette;
  final bool isDark;
  final AppStrings strings;
  final void Function(String message, {IconData icon}) onShowSnack;
  final Future<void> Function(String value, String label) onCopyText;

  @override
  State<_EncryptionBackupCard> createState() => _EncryptionBackupCardState();
}

class _EncryptionBackupCardState extends State<_EncryptionBackupCard> {
  _BackupAction? _busyAction;

  static const _kKeyFileTypeGroup = XTypeGroup(
    label: 'Matrix key backup',
    extensions: ['txt', 'keys'],
  );

  bool get _isBusy => _busyAction != null;

  String _cleanBackupError(Object error) {
    var msg = error.toString().trim();
    if (msg.startsWith('AnyhowException(') && msg.endsWith(')')) {
      msg = msg.substring('AnyhowException('.length, msg.length - 1).trim();
    }
    return msg;
  }

  Future<void> _showBackupErrorDialog({
    required String title,
    required Object error,
  }) async {
    final s = widget.strings;
    final p = widget.palette;
    final isDark = widget.isDark;
    final fg = isDark ? Colors.white : const Color(0xFF1A1F24);
    var message = _cleanBackupError(error);
    String? badgeLabel;
    final knownPrefixes = <String, String>{
      'BACKUP_EXISTS_ON_SERVER:':
          s.isRtl ? 'پشتیبان موجود است' : 'Backup Exists on Server',
      'NO_SECRET_STORAGE:':
          s.isRtl ? 'کلید بازیابی تنظیم نشده' : 'No Secret Storage',
      'MISSING_SECRET_STORAGE_KEY:':
          s.isRtl ? 'اطلاعات کلید ناقص است' : 'Missing Key Info',
      'INVALID_RECOVERY_KEY:':
          s.isRtl ? 'کلید بازیابی نامعتبر' : 'Invalid Recovery Key',
      'INCONSISTENT_BACKUP_KEY:':
          s.isRtl ? 'کلید پشتیبان ناسازگار' : 'Backup Key Mismatch',
      'MISSING_BACKUP_KEY:':
          s.isRtl ? 'کلید پشتیبان یافت نشد' : 'Backup Key Missing',
      'BACKUP_KEY_NOT_LOADED:':
          s.isRtl ? 'پشتیبان فعال نشد' : 'Backup Not Activated',
      'SECRET_IMPORT_FAILED:':
          s.isRtl ? 'ورود کلید ناموفق بود' : 'Secret Import Failed',
    };
    for (final entry in knownPrefixes.entries) {
      if (message.startsWith(entry.key)) {
        badgeLabel = entry.value;
        message = message.substring(entry.key.length).trim();
        break;
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: AlertDialog(
          backgroundColor: p.sidebarBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Color(0xFFE0626E),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (badgeLabel != null) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0626E)
                              .withValues(alpha: isDark ? 0.16 : 0.10),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: const Color(0xFFE0626E)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          badgeLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFE0626E),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.black.withValues(alpha: 0.25)
                          : Colors.black.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.divider),
                    ),
                    child: SelectableText(
                      message,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => widget.onCopyText(
                message,
                s.isRtl ? 'جزئیات خطا' : 'Error details',
              ),
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(s.isRtl ? 'کپی' : 'Copy'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(s.isRtl ? 'باشه' : 'OK'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onEnableKeyBackup() async {
    if (_isBusy) return;
    final s = widget.strings;
    setState(() => _busyAction = _BackupAction.enable);
    try {
      final recoveryKey = await widget.controller.enableKeyBackup();
      if (!mounted) return;
      if (recoveryKey.trim().isEmpty) {
        widget.onShowSnack(
          s.isRtl
              ? 'پشتیبان کلید فعال شد، اما کلید بازیابی برگردانده نشد'
              : 'Key backup enabled, but no recovery key was returned',
          icon: Icons.warning_amber_rounded,
        );
        return;
      }
      await _showRecoveryKeyDialog(recoveryKey);
    } catch (e) {
      if (!mounted) return;
      await _showBackupErrorDialog(
        title: s.isRtl
            ? 'فعال‌سازی پشتیبان کلید ناموفق بود'
            : 'Failed to Enable Key Backup',
        error: e,
      );
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> _showRecoveryKeyDialog(String recoveryKey) async {
    final s = widget.strings;
    final p = widget.palette;
    final isDark = widget.isDark;
    final fg = isDark ? Colors.white : const Color(0xFF1A1F24);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Directionality(
        textDirection: s.direction,
        child: AlertDialog(
          backgroundColor: p.sidebarBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          title: Row(
            children: [
              Icon(Icons.key_rounded, color: p.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.isRtl ? 'کلید بازیابی شما' : 'Your Recovery Key',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE59738).withValues(alpha: isDark ? 0.14 : 0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFE59738).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 17, color: Color(0xFFE59738)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.isRtl
                              ? 'این کلید را در جای امنی ذخیره کنید. برای بازیابی پیام‌های رمزگذاری‌شده روی دستگاه‌های جدید به آن نیاز دارید.'
                              : 'Save this key somewhere safe. You will need it to restore encrypted messages on new devices.',
                          style: TextStyle(fontSize: 12, height: 1.4, color: fg),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.black.withValues(alpha: 0.28)
                        : Colors.black.withValues(alpha: 0.045),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.divider),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: SelectableText(
                      recoveryKey,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                        height: 1.45,
                        color: fg,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => widget.onCopyText(
                recoveryKey,
                s.isRtl ? 'کلید بازیابی' : 'Recovery key',
              ),
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(s.isRtl ? 'کپی کلید' : 'Copy key'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(s.isRtl ? 'ذخیره کردم' : 'I saved it'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onRestoreKeyBackup() async {
    if (_isBusy) return;
    final s = widget.strings;
    final key = await _promptRecoveryKeyDialog();
    if (key == null || key.trim().isEmpty || !mounted) return;

    setState(() => _busyAction = _BackupAction.restore);
    try {
      final ok = await widget.controller.restoreKeyBackup(key.trim());
      if (!mounted) return;
      if (ok) {
        widget.onShowSnack(
          s.isRtl
              ? 'پشتیبان کلید بازیابی شد و گفتگوها به‌روزرسانی شدند'
              : 'Key backup restored and chats refreshed',
          icon: Icons.verified_user_outlined,
        );
      } else {
        await _showBackupErrorDialog(
          title: s.isRtl ? 'پشتیبان کلید یافت نشد' : 'No Key Backup Found',
          error: s.isRtl
              ? 'کلید بازیابی فضای ذخیره امن را باز کرد، اما هیچ پشتیبان کلید اتاقی روی سرور برای این حساب یافت نشد.'
              : 'Your recovery key unlocked secret storage, but no server-side room key backup was found on this account.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      await _showBackupErrorDialog(
        title: s.isRtl
            ? 'بازیابی کلیدها ناموفق بود'
            : 'Failed to Restore Key Backup',
        error: e,
      );
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<String?> _promptRecoveryKeyDialog() async {
    final s = widget.strings;
    final p = widget.palette;
    final fg = widget.isDark ? Colors.white : const Color(0xFF1A1F24);
    final ctrl = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: s.direction,
          child: AlertDialog(
            backgroundColor: p.sidebarBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: p.divider),
            ),
            title: Text(
              s.isRtl ? 'بازیابی با کلید بازیابی' : 'Restore with Recovery Key',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.isRtl
                        ? 'کلید بازیابی خود را با یا بدون فاصله، یا عبارت عبور پشتیبان را وارد کنید تا پیام‌های قدیمی دانلود و رمزگشایی شوند.'
                        : 'Paste your recovery key with or without spaces, or your backup passphrase.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
                  ),
                  const SizedBox(height: 12),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(
                      controller: ctrl,
                      autofocus: true,
                      maxLines: 3,
                      minLines: 2,
                      style: TextStyle(fontSize: 13, fontFamily: 'monospace', color: fg),
                      decoration: InputDecoration(
                        hintText: 'EsTc ...',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(ctrl.text),
                child: Text(s.isRtl ? 'بازیابی' : 'Restore'),
              ),
            ],
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<String?> _promptPassphraseDialog({
    required String title,
    required String description,
    required String confirmLabel,
    bool confirmTwice = false,
  }) async {
    final s = widget.strings;
    final p = widget.palette;
    final fg = widget.isDark ? Colors.white : const Color(0xFF1A1F24);
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var obscure = true;
    String? errorText;

    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => Directionality(
            textDirection: s.direction,
            child: AlertDialog(
              backgroundColor: p.sidebarBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: p.divider),
              ),
              title: Text(
                title,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      description,
                      style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: passCtrl,
                      autofocus: true,
                      obscureText: obscure,
                      style: TextStyle(fontSize: 13.5, color: fg),
                      decoration: InputDecoration(
                        labelText: s.isRtl ? 'عبارت عبور' : 'Passphrase',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          onPressed: () => setDialogState(() => obscure = !obscure),
                        ),
                      ),
                    ),
                    if (confirmTwice) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: confirmCtrl,
                        obscureText: obscure,
                        style: TextStyle(fontSize: 13.5, color: fg),
                        decoration: InputDecoration(
                          labelText: s.isRtl ? 'تکرار عبارت عبور' : 'Confirm passphrase',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: const TextStyle(fontSize: 12, color: Color(0xFFE0626E)),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: () {
                    final pw = passCtrl.text;
                    if (pw.trim().isEmpty) {
                      setDialogState(() {
                        errorText = s.isRtl
                            ? 'عبارت عبور نمی‌تواند خالی باشد'
                            : 'Passphrase cannot be empty';
                      });
                      return;
                    }
                    if (confirmTwice && pw != confirmCtrl.text) {
                      setDialogState(() {
                        errorText = s.isRtl
                            ? 'عبارت‌های عبور مطابقت ندارند'
                            : 'Passphrases do not match';
                      });
                      return;
                    }
                    Navigator.of(ctx).pop(pw);
                  },
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      passCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _onExportRoomKeys() async {
    if (_isBusy) return;
    final s = widget.strings;
    final passphrase = await _promptPassphraseDialog(
      title: s.isRtl ? 'خروجی گرفتن از کلیدهای اتاق' : 'Export Room Keys',
      description: s.isRtl
          ? 'یک عبارت عبور برای رمزنگاری فایل Megolm انتخاب کنید.'
          : 'Choose a passphrase to encrypt your exported Megolm key file.',
      confirmLabel: s.isRtl ? 'ادامه' : 'Continue',
      confirmTwice: true,
    );
    if (passphrase == null || !mounted) return;

    final location = await getSaveLocation(
      suggestedName: 'brisk-room-keys.txt',
      acceptedTypeGroups: const [_kKeyFileTypeGroup],
    );
    if (location == null || !mounted) return;

    setState(() => _busyAction = _BackupAction.exportKeys);
    try {
      await widget.controller.exportRoomKeys(
        path: location.path,
        passphrase: passphrase,
      );
      if (!mounted) return;
      widget.onShowSnack(
        s.isRtl ? 'فایل کلیدهای اتاق با موفقیت ذخیره شد' : 'Room keys exported successfully',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (e) {
      if (!mounted) return;
      await _showBackupErrorDialog(
        title: s.isRtl
            ? 'خروجی کلیدهای اتاق ناموفق بود'
            : 'Failed to Export Room Keys',
        error: e,
      );
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> _onImportRoomKeys() async {
    if (_isBusy) return;
    final s = widget.strings;
    final file = await openFile(
      acceptedTypeGroups: const [_kKeyFileTypeGroup],
    );
    if (file == null || !mounted) return;

    final passphrase = await _promptPassphraseDialog(
      title: s.isRtl ? 'ورود کلیدهای اتاق' : 'Import Room Keys',
      description: s.isRtl
          ? 'عبارت عبور فایل کلید انتخاب‌شده را وارد کنید.'
          : 'Enter the passphrase used to encrypt the selected key file.',
      confirmLabel: s.isRtl ? 'ورود کلیدها' : 'Import',
    );
    if (passphrase == null || !mounted) return;

    setState(() => _busyAction = _BackupAction.importKeys);
    try {
      final count = await widget.controller.importRoomKeys(
        path: file.path,
        passphrase: passphrase,
      );
      if (!mounted) return;
      widget.onShowSnack(
        s.isRtl
            ? '$count کلید اتاق با موفقیت وارد شد'
            : 'Imported $count room ${count == 1 ? 'key' : 'keys'}',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (e) {
      if (!mounted) return;
      await _showBackupErrorDialog(
        title: s.isRtl
            ? 'ورود کلیدهای اتاق ناموفق بود'
            : 'Failed to Import Room Keys',
        error: e,
      );
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isDark = widget.isDark;
    final s = widget.strings;
    final primaryText = isDark ? Colors.white : const Color(0xFF1A1F24);

    final actions = <_BackupActionSpec>[
      _BackupActionSpec(
        action: _BackupAction.enable,
        icon: Icons.cloud_upload_outlined,
        label: s.isRtl ? 'فعال‌سازی پشتیبان کلید' : 'Enable Key Backup',
        accent: p.accent,
        primary: true,
        onPressed: _onEnableKeyBackup,
      ),
      _BackupActionSpec(
        action: _BackupAction.restore,
        icon: Icons.vpn_key_outlined,
        label: s.isRtl ? 'بازیابی با کلید بازیابی' : 'Restore with Recovery Key',
        accent: const Color(0xFF2EA67D),
        primary: false,
        onPressed: _onRestoreKeyBackup,
      ),
      _BackupActionSpec(
        action: _BackupAction.exportKeys,
        icon: Icons.download_rounded,
        label: s.isRtl ? 'خروجی کلیدهای اتاق' : 'Export Room Keys',
        accent: const Color(0xFF6B7FF2),
        primary: false,
        onPressed: _onExportRoomKeys,
      ),
      _BackupActionSpec(
        action: _BackupAction.importKeys,
        icon: Icons.upload_file_rounded,
        label: s.isRtl ? 'ورود کلیدهای اتاق' : 'Import Room Keys',
        accent: const Color(0xFFE59738),
        primary: false,
        onPressed: _onImportRoomKeys,
      ),
    ];

    Widget buildButton(_BackupActionSpec spec) {
      final loading = _busyAction == spec.action;
      final iconWidget = loading
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: spec.primary ? Colors.white : spec.accent,
              ),
            )
          : Icon(spec.icon, size: 16);

      if (spec.primary) {
        return SizedBox(
          height: 40,
          child: FilledButton.icon(
            onPressed: _isBusy ? null : spec.onPressed,
            icon: iconWidget,
            label: Text(
              spec.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: spec.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        );
      }

      return SizedBox(
        height: 40,
        child: FilledButton.tonalIcon(
          onPressed: _isBusy ? null : spec.onPressed,
          icon: iconWidget,
          label: Text(
            spec.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            foregroundColor: primaryText,
            backgroundColor: spec.accent.withValues(alpha: isDark ? 0.14 : 0.10),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: spec.accent.withValues(alpha: isDark ? 0.28 : 0.20),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          title: s.isRtl ? 'رمزنگاری و تاریخچه گفتگو' : 'ENCRYPTION & CHAT HISTORY',
          palette: p,
          isRtl: s.isRtl,
        ),
        const SizedBox(height: 8),
        _SettingsCard(
          palette: p,
          isDark: isDark,
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LeadingIconBadge(
                    icon: Icons.enhanced_encryption_outlined,
                    color: p.accent,
                    palette: p,
                    isDark: isDark,
                    size: 32,
                    iconSize: 17,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isRtl
                              ? 'پشتیبان کلید و انتقال امن پیام‌ها'
                              : 'Key backup & portable Megolm keys',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          s.isRtl
                              ? 'از کلیدهای رمزنگاری خود پشتیبان بگیرید تا پیام‌های قدیمی روی همه دستگاه‌های شما قابل خواندن بمانند.'
                              : 'Back up your encryption keys or export an encrypted Megolm file so older messages stay readable across devices.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: p.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final stacked = constraints.maxWidth < 540;
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          buildButton(actions[i]),
                        ],
                      ],
                    );
                  }
                  const gap = 10.0;
                  final halfW = (constraints.maxWidth - gap) / 2;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final spec in actions)
                        SizedBox(width: halfW, child: buildButton(spec)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BackupActionSpec {
  const _BackupActionSpec({
    required this.action,
    required this.icon,
    required this.label,
    required this.accent,
    required this.primary,
    required this.onPressed,
  });

  final _BackupAction action;
  final IconData icon;
  final String label;
  final Color accent;
  final bool primary;
  final VoidCallback onPressed;
}
