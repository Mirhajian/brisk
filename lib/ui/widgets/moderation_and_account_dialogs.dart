import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/models.dart';
import '../../services/moderation_account_service.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Shows a dialog to report an inappropriate message to the homeserver's
/// administrators via Matrix `POST /_matrix/client/v3/rooms/{roomId}/report/{eventId}`.
Future<bool> showReportMessageDialog(
  BuildContext context, {
  required AppController controller,
  required String roomId,
  required ChatMessage message,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (ctx) => _ReportDialog(
      controller: controller,
      isUserReport: false,
      targetLabel: message.senderName.isNotEmpty
          ? message.senderName
          : message.senderId,
      targetDetail: message.body.trim().isNotEmpty
          ? message.body.trim()
          : (message.mediaKind ?? ''),
      onSubmit: (reason) => controller.reportMessage(
        roomId: roomId,
        eventId: message.id,
        reason: reason,
      ),
    ),
  );
  return result == true;
}

/// Shows a dialog to report a Matrix user to homeserver administrators via
/// Matrix v1.13 `POST /_matrix/client/v3/users/{userId}/report`.
Future<bool> showReportUserDialog(
  BuildContext context, {
  required AppController controller,
  required String userId,
  required String displayName,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (ctx) => _ReportDialog(
      controller: controller,
      isUserReport: true,
      targetLabel: displayName.trim().isNotEmpty ? displayName.trim() : userId,
      targetDetail: userId,
      onSubmit: (reason) => controller.reportUser(
        userId: userId,
        reason: reason,
      ),
    ),
  );
  return result == true;
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({
    required this.controller,
    required this.isUserReport,
    required this.targetLabel,
    required this.targetDetail,
    required this.onSubmit,
  });

  final AppController controller;
  final bool isUserReport;
  final String targetLabel;
  final String targetDetail;
  final Future<void> Function(String reason) onSubmit;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final TextEditingController _reasonCtrl = TextEditingController();
  String? _selectedPreset;
  bool _submitting = false;
  String? _error;

  static const _presetsEn = <String>[
    'Spam',
    'Harassment or abuse',
    'Scam or impersonation',
    'Illegal or harmful content',
  ];

  static const _presetsFa = <String>[
    'هرزنامه (اسپم)',
    'آزار یا توهین',
    'کلاهبرداری یا جعل هویت',
    'محتوای غیرقانونی یا مضر',
  ];

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  String _composeReason() {
    final custom = _reasonCtrl.text.trim();
    final preset = _selectedPreset;
    if (preset != null && custom.isNotEmpty) {
      return '$preset: $custom';
    }
    if (custom.isNotEmpty) return custom;
    return preset ?? '';
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final isRtl = widget.controller.strings.isRtl;
    final combined = _composeReason().trim();
    if (combined.isEmpty) {
      setState(() {
        _error = isRtl
            ? 'لطفاً یک دلیل انتخاب یا وارد کنید.'
            : 'Please select or enter a reason.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await widget.onSubmit(combined);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ModerationAccountException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        if (e.unsupportedByServer) {
          _error = isRtl
              ? 'این سرور از گزارش مستقیم کاربر پشتیبانی نمی‌کند. برای گزارش این شخص، روی یکی از پیام‌های او بزنید و «گزارش پیام» را انتخاب کنید.'
              : 'This server does not support reporting users directly. Long-press or right-click one of their messages and choose "Report message" instead.';
        } else {
          _error = e.message;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = isRtl
            ? 'ارسال گزارش ناموفق بود. لطفاً دوباره تلاش کنید.'
            : 'Could not send report. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller.strings;
    final isRtl = s.isRtl;
    final colors = context.briskColors;
    final presets = isRtl ? _presetsFa : _presetsEn;
    final composedLen = _composeReason().runes.length;
    final maxLen = ModerationAccountService.maxReportReasonLength;

    return Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: colors.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: colors.borderSubtle),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      LucideIcons.flag,
                      size: 19,
                      color: colors.statusDanger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.isUserReport
                            ? (isRtl ? 'گزارش کاربر' : 'Report user')
                            : (isRtl ? 'گزارش پیام' : 'Report message'),
                        style: BriskType.sectionTitle(
                          isPersian: isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surface2,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.targetLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.bodyCompact(
                          isPersian: isRtl,
                          color: colors.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                      if (widget.targetDetail.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          widget.targetDetail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  isRtl
                      ? 'این گزارش برای مدیران سرور ماتریکس شما ارسال می‌شود. در گفتگوهای رمزگذاری‌شده، مدیران فقط شناسه پیام، فرستنده و توضیح شما را می‌بینند (نه متن رمزگشایی‌شده).'
                      : 'This report is sent to your homeserver administrators. In encrypted chats, admins only receive the event ID, sender, and your reason — not decrypted content.',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in presets)
                      ChoiceChip(
                        label: Text(
                          preset,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: _selectedPreset == preset
                                ? colors.brandOnPrimary
                                : colors.textPrimary,
                          ),
                        ),
                        selected: _selectedPreset == preset,
                        selectedColor: colors.brandPrimary,
                        backgroundColor: colors.surface2,
                        side: BorderSide(
                          color: _selectedPreset == preset
                              ? colors.brandPrimary
                              : colors.borderSubtle,
                        ),
                        onSelected: _submitting
                            ? null
                            : (sel) => setState(() {
                                  _selectedPreset = sel ? preset : null;
                                  _error = null;
                                }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reasonCtrl,
                  enabled: !_submitting,
                  maxLines: 3,
                  maxLength: maxLen,
                  onChanged: (_) => setState(() => _error = null),
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: colors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: isRtl
                        ? 'توضیحات بیشتر (اختیاری)...'
                        : 'Additional details (optional)…',
                    counterText: BriskDigits.localize(
                      '$composedLen / $maxLen',
                      isPersian: isRtl,
                    ),
                    filled: true,
                    fillColor: colors.surface2,
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.statusDangerSubtle,
                      borderRadius: BriskRadius.md,
                      border: Border.all(color: colors.statusDangerBorder),
                    ),
                    child: Text(
                      _error!,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: colors.statusDangerText,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: BriskButton(
                        label: s.cancel,
                        variant: BriskButtonVariant.secondary,
                        isPersian: isRtl,
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: BriskButton(
                        label: _submitting
                            ? (isRtl ? 'در حال ارسال...' : 'Sending…')
                            : (isRtl ? 'ارسال گزارش' : 'Send report'),
                        variant: BriskButtonVariant.destructive,
                        isPersian: isRtl,
                        onPressed: _submitting ? null : _submit,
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
}

/// High-friction confirmation dialog for permanent Matrix account deactivation
/// (`POST /_matrix/client/v3/account/deactivate` with password UIAA).
///
/// Clearly explains what IS erased (login, sessions, room memberships, local
/// device data) and what is NOT guaranteed to be erased (already-sent messages
/// in shared rooms, uploaded media, federated server copies).
Future<bool> showDeactivateAccountDialog(
  BuildContext context, {
  required AppController controller,
  bool popParentOnSuccess = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: context.briskColors.scrim,
    barrierDismissible: false,
    builder: (ctx) => _DeactivateAccountDialog(
      controller: controller,
    ),
  );
  if (result == true && popParentOnSuccess && context.mounted) {
    Navigator.of(context).maybePop();
  }
  return result == true;
}

class _DeactivateAccountDialog extends StatefulWidget {
  const _DeactivateAccountDialog({required this.controller});

  final AppController controller;

  @override
  State<_DeactivateAccountDialog> createState() =>
      _DeactivateAccountDialogState();
}

class _DeactivateAccountDialogState extends State<_DeactivateAccountDialog> {
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _showPassword = false;
  bool _requestServerErase = false;
  bool _acknowledged = false;
  bool _submitting = false;
  String? _inlineError;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final isRtl = widget.controller.strings.isRtl;
    final password = _passwordCtrl.text;
    if (password.isEmpty) {
      setState(() {
        _inlineError = isRtl
            ? 'برای تأیید، رمز عبور فعلی خود را وارد کنید.'
            : 'Enter your current password to confirm.';
      });
      return;
    }
    if (!_acknowledged) {
      setState(() {
        _inlineError = isRtl
            ? 'لطفاً تأیید کنید که از دائمی بودن این عملیات آگاه هستید.'
            : 'Please confirm that you understand this action is permanent.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _inlineError = null;
    });

    try {
      await widget.controller.deactivateCurrentAccount(
        password: password,
        erase: _requestServerErase,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ModerationAccountException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _inlineError = e.wrongPassword
            ? (isRtl
                ? 'رمز عبور اشتباه است. حساب شما حذف نشد.'
                : 'Incorrect password. Your account was not deleted.')
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _inlineError = isRtl
            ? 'حذف حساب ناموفق بود. لطفاً اتصال را بررسی کرده و دوباره تلاش کنید.'
            : 'Could not deactivate account. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final colors = context.briskColors;
    final userId = c.session?.userId ?? '';
    final canSubmit = !_submitting &&
        _acknowledged &&
        _passwordCtrl.text.isNotEmpty;

    return Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: colors.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: colors.statusDangerBorder),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      LucideIcons.triangleAlert,
                      size: 20,
                      color: colors.statusDanger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        isRtl
                            ? 'حذف (غیرفعال‌سازی) دائمی حساب'
                            : 'Delete (deactivate) account permanently',
                        style: BriskType.sectionTitle(
                          isPersian: isRtl,
                          color: colors.statusDangerText,
                        ).copyWith(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                if (userId.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    userId,
                    textDirection: TextDirection.ltr,
                    style: BriskType.caption(
                      isPersian: false,
                      color: colors.textSecondary,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                // What IS erased / revoked
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.statusDangerSubtle,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: colors.statusDangerBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isRtl ? 'مواردی که حذف و قطع می‌شوند:' : 'What IS removed:',
                        style: BriskType.bodyCompact(
                          isPersian: isRtl,
                          color: colors.statusDangerText,
                          weight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isRtl
                            ? '• حساب شما به‌طور دائمی غیرفعال می‌شود و دیگر نمی‌توانید وارد شوید یا دوباره با این شناسه ثبت‌نام کنید.\n• تمام نشست‌ها و دستگاه‌های فعال فوراً قطع می‌شوند و از همه گفتگوها خارج می‌شوید.\n• تمام داده‌های محلی، حافظه نهان، پیش‌نویس‌ها و پایگاه داده رمزنگاری‌شده روی این دستگاه پاک می‌شوند.'
                            : '• Your account is permanently deactivated — you cannot sign back in or re-register this Matrix ID.\n• All active sessions/devices are revoked immediately and you leave all rooms.\n• All local data, encrypted store, drafts, and cached media on this device are erased.',
                        style: BriskType.caption(
                          isPersian: isRtl,
                          color: colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // What is NOT erased
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.statusWarningSubtle,
                    borderRadius: BriskRadius.md,
                    border: Border.all(color: colors.statusWarningBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isRtl
                            ? 'مواردی که ممکن است پاک نشوند:'
                            : 'What is NOT automatically erased:',
                        style: BriskType.bodyCompact(
                          isPersian: isRtl,
                          color: colors.textPrimary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isRtl
                            ? '• پیام‌ها و فایل‌هایی که قبلاً در گفتگوها و گروه‌ها ارسال کرده‌اید همچنان ممکن است برای دیگر اعضا باقی بمانند (سرورهای Conduit تاریخچه گفتگوهای قبلی را به‌طور خودکار پاک نمی‌کنند).\n• نسخه‌های کپی‌شده روی سرورهای فدرال دیگر ممکن است باقی بمانند.'
                            : '• Messages and media you already sent in shared chats and groups may remain visible to other participants (Conduit servers do not automatically delete past room history).\n• Copies already replicated to federated servers are not guaranteed to be removed.',
                        style: BriskType.caption(
                          isPersian: isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: _requestServerErase,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _requestServerErase = v ?? false),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    isRtl
                        ? 'درخواست پاک‌سازی داده‌ها از سرور (در سرورهای پشتیبان مانند Synapse/Tuwunel)'
                        : 'Also ask server to erase account data where supported (e.g. Synapse / Tuwunel)',
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _passwordCtrl,
                  enabled: !_submitting,
                  obscureText: !_showPassword,
                  onChanged: (_) => setState(() => _inlineError = null),
                  onSubmitted: (_) {
                    if (canSubmit) _submit();
                  },
                  style: BriskType.bodyCompact(
                    isPersian: isRtl,
                    color: colors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: isRtl ? 'رمز عبور فعلی' : 'Current password',
                    hintText: isRtl
                        ? 'برای تأیید، رمز عبور خود را وارد کنید'
                        : 'Enter your password to confirm',
                    filled: true,
                    fillColor: colors.surface2,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _showPassword ? LucideIcons.eyeOff : LucideIcons.eye,
                        size: 17,
                        color: colors.textSecondary,
                      ),
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BriskRadius.md,
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: _acknowledged,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() {
                            _acknowledged = v ?? false;
                            _inlineError = null;
                          }),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    isRtl
                        ? 'متوجهم که این عمل دائمی و غیرقابل بازگشت است.'
                        : 'I understand that deactivating this account is permanent and cannot be undone.',
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: colors.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_inlineError != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.statusDangerSubtle,
                      borderRadius: BriskRadius.md,
                      border: Border.all(color: colors.statusDangerBorder),
                    ),
                    child: Text(
                      _inlineError!,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: colors.statusDangerText,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: BriskButton(
                        label: s.cancel,
                        variant: BriskButtonVariant.secondary,
                        isPersian: isRtl,
                        onPressed: _submitting
                            ? null
                            : () => Navigator.of(context).pop(false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: BriskButton(
                        label: _submitting
                            ? (isRtl ? 'در حال حذف...' : 'Deleting…')
                            : (isRtl ? 'حذف دائمی حساب' : 'Delete account'),
                        variant: BriskButtonVariant.destructive,
                        isPersian: isRtl,
                        onPressed: canSubmit ? _submit : null,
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
}
