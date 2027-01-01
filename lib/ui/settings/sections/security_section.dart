import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/app_lock_service.dart';
import '../../../services/devices_service.dart';
import '../../../services/models.dart';
import '../../../services/presence_store.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../../widgets/link_preview_card.dart';
import '../../widgets/moderation_and_account_dialogs.dart';
import '../../widgets/sas_verification_dialog.dart';
import '../settings_dialogs.dart';
import '../settings_primitives.dart';

/// Privacy & Security section:
/// - Device Verification & Cross-Signing (honest BUG-015 status)
/// - Key Backup & Recovery (gated by server capabilities) + Portable Megolm keys
/// - Active Sessions / Devices (rename, terminate single/all w/ UIAA password)
/// - App Lock (mobile PIN pad, desktop passcode, biometrics, auto-lock timeout)
/// - Last Seen & Presence Privacy (ONLY shown when server supports presence!)
/// - Safe Sign Out (E2EE key-loss warning + unsent messages warning)
class SecuritySettingsSection extends StatefulWidget {
  const SecuritySettingsSection({
    super.key,
    required this.controller,
    required this.devicesService,
    required this.onShowToast,
    this.initialDevices,
    this.onDevicesUpdated,
    this.popParentOnSignOut = false,
  });

  final AppController controller;
  final DevicesService devicesService;
  final void Function(String message, {bool isError}) onShowToast;
  final List<MatrixDeviceSession>? initialDevices;
  final void Function(SessionInfo session, List<MatrixDeviceSession> devices)?
      onDevicesUpdated;
  final bool popParentOnSignOut;

  @override
  State<SecuritySettingsSection> createState() =>
      _SecuritySettingsSectionState();
}

enum _BackupAction { enable, rotate, restore, exportKeys, importKeys }

class _SecuritySettingsSectionState extends State<SecuritySettingsSection> {
  static const _kKeyFileTypeGroup = XTypeGroup(
    label: 'Matrix key backup',
    extensions: ['txt', 'keys'],
  );

  bool _refreshingE2ee = false;
  _BackupAction? _busyBackup;

  List<MatrixDeviceSession> _devices = const [];
  bool _loadingDevices = false;
  bool _devicesLoaded = false;
  String? _devicesError;
  final Set<String> _busyDeviceIds = <String>{};
  bool _terminatingAll = false;
  int _devicesSeq = 0;

  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    if (widget.initialDevices != null) {
      _devices = widget.initialDevices!;
      _devicesLoaded = true;
    }
    if (widget.controller.session != null &&
        widget.controller.serverCapabilities.canUseDevicesApi) {
      _loadDevices();
    }
  }

  @override
  void didUpdateWidget(covariant SecuritySettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.session?.userId !=
            widget.controller.session?.userId ||
        oldWidget.controller.session?.deviceId !=
            widget.controller.session?.deviceId) {
      _devices = const [];
      _devicesLoaded = false;
      _devicesError = null;
      _busyDeviceIds.clear();
      _terminatingAll = false;
      if (widget.controller.session != null &&
          widget.controller.serverCapabilities.canUseDevicesApi) {
        _loadDevices();
      }
    }
  }

  Future<void> _refreshEncryption() async {
    if (_refreshingE2ee) return;
    setState(() => _refreshingE2ee = true);
    try {
      await widget.controller.refreshEncryptionStatus();
      if (mounted) {
        widget.onShowToast(
          widget.controller.strings.isRtl
              ? 'وضعیت رمزنگاری به‌روزرسانی شد'
              : 'Encryption status refreshed',
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingE2ee = false);
    }
  }

  static SasVerificationSnapshot _toSasSnapshot(SasVerificationState state) {
    final phase = switch (state.phase) {
      'requested' => state.isIncoming
          ? SasVerificationPhase.incoming
          : SasVerificationPhase.waitingForPeer,
      'ready' || 'started' => SasVerificationPhase.waitingForPeer,
      'emojis' => SasVerificationPhase.comparingEmojis,
      'confirmed' => SasVerificationPhase.confirming,
      'done' => SasVerificationPhase.verified,
      'cancelled' => SasVerificationPhase.cancelled,
      _ => SasVerificationPhase.waitingForPeer,
    };
    return SasVerificationSnapshot(
      flowId: state.flowId,
      phase: phase,
      emojis: [
        for (final e in state.emojis)
          SasEmojiItem(symbol: e.symbol, description: e.description),
      ],
      cancelReason: state.cancelReason,
    );
  }

  Future<void> _onVerifyDeviceWithEmojis({
    String? targetUserId,
    String? targetDeviceId,
    String? targetDisplayName,
  }) async {
    final c = widget.controller;
    final s = c.strings;
    final ownUserId = c.session?.userId ?? '';

    SasVerificationState? incoming;
    if (targetUserId == null && targetDeviceId == null) {
      try {
        final pending = await c.listPendingVerifications();
        for (final req in pending) {
          if (req.canAccept) {
            incoming = req;
            break;
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    final peerUserId = (incoming?.otherUserId ?? targetUserId ?? ownUserId).trim();
    if (peerUserId.isEmpty) return;
    final peerDeviceId = incoming?.otherDeviceId ?? targetDeviceId;
    final isIncoming = incoming != null;

    final verified = await showSasVerificationDialog(
      context,
      peerUserId: peerUserId,
      peerDisplayName: targetDisplayName ??
          (peerUserId == ownUserId
              ? (c.myProfile?.displayName ?? ownUserId)
              : peerUserId),
      peerDeviceId: peerDeviceId,
      isIncoming: isIncoming,
      initialFlowId: incoming?.flowId,
      isPersian: s.isRtl,
      onStart: isIncoming
          ? null
          : () async => _toSasSnapshot(
                await c.startSasVerification(
                  userId: peerUserId,
                  deviceId: peerDeviceId,
                ),
              ),
      onAccept: isIncoming
          ? (flowId) async => _toSasSnapshot(
                await c.acceptSasVerification(
                  userId: peerUserId,
                  flowId: flowId,
                ),
              )
          : null,
      onPollState: (flowId) async {
        final next = await c.getSasVerificationState(
          userId: peerUserId,
          flowId: flowId,
        );
        return next != null ? _toSasSnapshot(next) : null;
      },
      onConfirm: (flowId) async => _toSasSnapshot(
        await c.confirmSasVerification(userId: peerUserId, flowId: flowId),
      ),
      onCancel: (flowId, {required mismatch}) => c.cancelSasVerification(
        userId: peerUserId,
        flowId: flowId,
        mismatch: mismatch,
      ),
    );
    if (verified == true && mounted) {
      await c.refreshEncryptionStatus();
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'دستگاه با موفقیت تأیید شد' : 'Device verified successfully',
        );
      }
    }
  }

  Future<void> _loadDevices() async {
    final session = widget.controller.session;
    if (session == null) return;
    final seq = ++_devicesSeq;
    setState(() {
      _loadingDevices = true;
      _devicesError = null;
    });
    try {
      final list = await widget.devicesService.listDevices(session: session);
      if (!mounted || seq != _devicesSeq) return;
      setState(() {
        _devices = list;
        _devicesLoaded = true;
        _loadingDevices = false;
      });
      widget.onDevicesUpdated?.call(session, list);
    } on DevicesServiceException catch (e) {
      if (!mounted || seq != _devicesSeq) return;
      setState(() {
        _loadingDevices = false;
        _devicesError = e.message;
      });
    } catch (e) {
      if (!mounted || seq != _devicesSeq) return;
      setState(() {
        _loadingDevices = false;
        _devicesError = e.toString();
      });
    }
  }

  Future<void> _renameDevice(MatrixDeviceSession device) async {
    final c = widget.controller;
    final s = c.strings;
    final session = c.session;
    if (session == null) return;
    final ctrl = TextEditingController(text: device.displayName ?? '');
    String? nextName;
    try {
      nextName = await showDialog<String>(
        context: context,
        barrierColor: context.briskColors.scrim,
        builder: (ctx) {
          final colors = ctx.briskColors;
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
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.isRtl ? 'تغییر نام دستگاه' : 'Rename session',
                        style: BriskType.sectionTitle(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: ctrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText:
                              s.isRtl ? 'نام دستگاه…' : 'Device display name…',
                          filled: true,
                          fillColor: colors.surface2,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BriskRadius.sm,
                            borderSide: BorderSide(color: colors.borderSubtle),
                          ),
                        ),
                        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          BriskButton(
                            label: s.cancel,
                            variant: BriskButtonVariant.secondary,
                            isPersian: s.isRtl,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                          const SizedBox(width: 8),
                          BriskButton(
                            label: s.isRtl ? 'ذخیره' : 'Save',
                            isPersian: s.isRtl,
                            onPressed: () =>
                                Navigator.of(ctx).pop(ctrl.text.trim()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
    if (nextName == null || nextName.isEmpty || !mounted) return;
    setState(() => _busyDeviceIds.add(device.deviceId));
    try {
      await widget.devicesService.renameDevice(
        session: session,
        deviceId: device.deviceId,
        displayName: nextName,
      );
      await _loadDevices();
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'نام دستگاه به‌روزرسانی شد' : 'Session renamed',
        );
      }
    } on DevicesServiceException catch (e) {
      if (mounted) widget.onShowToast(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyDeviceIds.remove(device.deviceId));
    }
  }

  Future<void> _terminateDevice(MatrixDeviceSession device) async {
    final s = widget.controller.strings;
    final session = widget.controller.session;
    if (session == null || _busyDeviceIds.contains(device.deviceId)) return;
    final confirmed = await showSettingsConfirmDialog(
      context,
      title: s.isRtl ? 'پایان دادن به این نشست؟' : 'Terminate this session?',
      message: s.isRtl
          ? 'نشست «${device.label}» از حساب شما خارج می‌شود و باید دوباره وارد شود.'
          : '"${device.label}" (${device.deviceId}) will be signed out immediately.',
      confirmLabel: s.isRtl ? 'پایان نشست' : 'Terminate',
      cancelLabel: s.cancel,
      isPersian: s.isRtl,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyDeviceIds.add(device.deviceId));
    try {
      final ok = await _runWithOptionalPassword(
        action: (pw) => widget.devicesService.deleteDevice(
          session: session,
          deviceId: device.deviceId,
          password: pw,
        ),
        subtitle: s.isRtl
            ? 'برای پایان دادن به «${device.label}» رمز عبور حساب را وارد کنید.'
            : 'Enter your account password to terminate "${device.label}".',
      );
      if (ok && mounted) {
        await _loadDevices();
        widget.onShowToast(
          s.isRtl
              ? 'نشست «${device.label}» پایان یافت'
              : 'Terminated "${device.label}"',
        );
      }
    } finally {
      if (mounted) setState(() => _busyDeviceIds.remove(device.deviceId));
    }
  }

  Future<void> _terminateAllOther(List<MatrixDeviceSession> others) async {
    final s = widget.controller.strings;
    final session = widget.controller.session;
    if (session == null || others.isEmpty || _terminatingAll) return;
    final count = others.length;
    final confirmed = await showSettingsConfirmDialog(
      context,
      title: s.isRtl
          ? 'پایان دادن به سایر نشست‌ها؟'
          : 'Terminate all other sessions?',
      message: BriskDigits.localize(
        s.isRtl
            ? '$count نشست دیگر از حساب شما خارج می‌شوند و فقط همین دستگاه متصل می‌ماند.'
            : '$count other active ${count == 1 ? 'session' : 'sessions'} will be signed out. Only this device will remain connected.',
        isPersian: s.isRtl,
      ),
      confirmLabel: s.isRtl ? 'پایان همه' : 'Terminate all',
      cancelLabel: s.cancel,
      isPersian: s.isRtl,
    );
    if (!confirmed || !mounted) return;

    setState(() => _terminatingAll = true);
    try {
      final ok = await _runWithOptionalPassword(
        action: (pw) => widget.devicesService.deleteDevices(
          session: session,
          deviceIds: others.map((d) => d.deviceId).toList(growable: false),
          password: pw,
        ),
        subtitle: BriskDigits.localize(
          s.isRtl
              ? 'برای پایان دادن به $count نشست دیگر رمز عبور خود را وارد کنید.'
              : 'Enter your account password to terminate $count other ${count == 1 ? 'session' : 'sessions'}.',
          isPersian: s.isRtl,
        ),
      );
      if (ok && mounted) {
        await _loadDevices();
        widget.onShowToast(
          BriskDigits.localize(
            s.isRtl
                ? '$count نشست دیگر پایان یافت'
                : 'Terminated $count other ${count == 1 ? 'session' : 'sessions'}',
            isPersian: s.isRtl,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _terminatingAll = false);
    }
  }

  Future<bool> _runWithOptionalPassword({
    required Future<void> Function(String? password) action,
    required String subtitle,
  }) async {
    String? password;
    String? error;
    while (mounted) {
      try {
        await action(password);
        return true;
      } on DevicesServiceException catch (e) {
        if (!mounted) return false;
        if (e.needsPassword) {
          error = password == null ? null : e.message;
          final entered = await _promptPassword(subtitle: subtitle, error: error);
          if (entered == null || entered.isEmpty) return false;
          password = entered;
          continue;
        }
        widget.onShowToast(e.message, isError: true);
        return false;
      } catch (e) {
        if (!mounted) return false;
        widget.onShowToast(e.toString(), isError: true);
        return false;
      }
    }
    return false;
  }

  Future<String?> _promptPassword({
    required String subtitle,
    String? error,
  }) async {
    final s = widget.controller.strings;
    final ctrl = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        barrierColor: context.briskColors.scrim,
        builder: (ctx) {
          final colors = ctx.briskColors;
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
                constraints: const BoxConstraints(maxWidth: 400),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.isRtl ? 'تأیید رمز عبور' : 'Confirm password',
                        style: BriskType.sectionTitle(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        style: BriskType.bodyCompact(
                          isPersian: s.isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: ctrl,
                        obscureText: true,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: s.passwordLabel,
                          errorText: error,
                          filled: true,
                          fillColor: colors.surface2,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BriskRadius.sm,
                            borderSide: BorderSide(color: colors.borderSubtle),
                          ),
                        ),
                        onSubmitted: (v) => Navigator.of(ctx).pop(v),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          BriskButton(
                            label: s.cancel,
                            variant: BriskButtonVariant.secondary,
                            isPersian: s.isRtl,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                          const SizedBox(width: 8),
                          BriskButton(
                            label: s.isRtl ? 'تأیید' : 'Confirm',
                            variant: BriskButtonVariant.destructive,
                            isPersian: s.isRtl,
                            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
  }

  // --- Backup & Portable Keys ---

  String _cleanError(Object error) {
    var msg = error.toString().trim();
    if (msg.startsWith('AnyhowException(') && msg.endsWith(')')) {
      msg = msg.substring('AnyhowException('.length, msg.length - 1).trim();
    }
    for (final prefix in const [
      'MISSING_SECRETS_CROSS_SIGNING:',
      'MISSING_SECRETS_BACKUP_KEY:',
      'NO_ACTIVE_BACKUP:',
      'BACKUP_EXISTS_ON_SERVER:',
      'NO_SECRET_STORAGE:',
      'MISSING_SECRET_STORAGE_KEY:',
      'INVALID_RECOVERY_KEY:',
      'INCONSISTENT_BACKUP_KEY:',
      'MISSING_BACKUP_KEY:',
      'BACKUP_KEY_NOT_LOADED:',
      'SECRET_IMPORT_FAILED:',
    ]) {
      if (msg.startsWith(prefix)) {
        msg = msg.substring(prefix.length).trim();
        break;
      }
    }
    return msg;
  }

  /// Formats a Matrix recovery key into clean 4-character grouped blocks.
  static String formatRecoveryKeyBlocks(String raw) {
    final compact = raw.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < compact.length; i += 4) {
      if (i > 0) buf.write(' ');
      final end = (i + 4 < compact.length) ? i + 4 : compact.length;
      buf.write(compact.substring(i, end));
    }
    return buf.toString();
  }

  Future<void> _showBackupError(String title, Object error) async {
    final s = widget.controller.strings;
    final clean = _cleanError(error);
    final colors = context.briskColors;
    await showDialog<void>(
      context: context,
      barrierColor: colors.scrim,
      builder: (ctx) => Directionality(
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
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const SettingsIconTile(
                        icon: LucideIcons.circleAlert,
                        tone: SettingsIconTone.danger,
                        size: 36,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          style: BriskType.sectionTitle(
                            isPersian: s.isRtl,
                            color: colors.textPrimary,
                          ).copyWith(fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surface2,
                      borderRadius: BriskRadius.sm,
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: SelectableText(
                      clean,
                      style: BriskType.caption(
                        isPersian: s.isRtl,
                        color: colors.textPrimary,
                      ).copyWith(height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      BriskButton(
                        label: s.copy,
                        variant: BriskButtonVariant.secondary,
                        leadingIcon: LucideIcons.copy,
                        isPersian: s.isRtl,
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: clean));
                          widget.onShowToast(s.copied);
                        },
                      ),
                      const SizedBox(width: 8),
                      BriskButton(
                        label: s.isRtl ? 'باشه' : 'OK',
                        isPersian: s.isRtl,
                        onPressed: () => Navigator.of(ctx).pop(),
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
  }

  Future<void> _onEnableBackup() async {
    if (_busyBackup != null) return;
    final s = widget.controller.strings;
    setState(() => _busyBackup = _BackupAction.enable);
    try {
      final key = await widget.controller.enableKeyBackup();
      if (!mounted) return;
      if (key.trim().isEmpty) {
        widget.onShowToast(
          s.isRtl
              ? 'پشتیبان فعال شد اما کلید بازیابی برگردانده نشد'
              : 'Key backup enabled, but no recovery key was returned',
        );
        return;
      }
      await _showRecoveryKeyDialog(key);
    } catch (e) {
      if (mounted) {
        await _showBackupError(
          s.isRtl
              ? 'فعال‌سازی پشتیبان کلید ناموفق بود'
              : 'Could not enable key backup',
          e,
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = null);
    }
  }

  Future<void> _onRotateRecoveryKey() async {
    if (_busyBackup != null) return;
    final s = widget.controller.strings;
    final confirmed = await showSettingsConfirmDialog(
      context,
      title: s.isRtl
          ? 'ساخت کلید بازیابی جدید؟'
          : 'Create new recovery key?',
      message: s.isRtl
          ? 'با ساخت کلید بازیابی جدید، کلید قبلی شما برای همیشه از کار می‌افتد. پشتیبان پیام‌های روی سرور حذف یا بازسازی نمی‌شود، بنابراین پیام‌های قدیمی قابل بازیابی باقی می‌مانند.'
          : 'Creating a new recovery key will make your old recovery key stop working permanently. Your existing server key backup will NOT be deleted or recreated, so old messages stay recoverable.',
      confirmLabel: s.isRtl ? 'ساخت کلید جدید' : 'Create new key',
      cancelLabel: s.cancel,
      isPersian: s.isRtl,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyBackup = _BackupAction.rotate);
    try {
      final newKey = await widget.controller.resetRecoveryKey();
      if (!mounted) return;
      if (newKey.trim().isEmpty) {
        widget.onShowToast(
          s.isRtl
              ? 'کلید جدیدی برگردانده نشد'
              : 'No new recovery key was returned',
          isError: true,
        );
        return;
      }
      await _showRecoveryKeyDialog(newKey, isRotated: true);
    } catch (e) {
      if (mounted) {
        await _showBackupError(
          s.isRtl
              ? 'تغییر کلید بازیابی انجام نشد'
              : 'Could not create new recovery key',
          e,
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = null);
    }
  }

  Future<void> _showRecoveryKeyDialog(
    String recoveryKey, {
    bool isRotated = false,
  }) async {
    final s = widget.controller.strings;
    final colors = context.briskColors;
    final grouped = formatRecoveryKeyBlocks(recoveryKey);
    var savedConfirmed = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: colors.scrim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => PopScope(
          canPop: savedConfirmed,
          child: Directionality(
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
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const SettingsIconTile(
                            icon: LucideIcons.keyRound,
                            tone: SettingsIconTone.brand,
                            size: 36,
                            iconSize: 18,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isRotated
                                  ? (s.isRtl
                                      ? 'کلید بازیابی جدید شما'
                                      : 'Your new recovery key')
                                  : (s.isRtl
                                      ? 'کلید بازیابی شما'
                                      : 'Your recovery key'),
                              style: BriskType.sectionTitle(
                                isPersian: s.isRtl,
                                color: colors.textPrimary,
                              ).copyWith(fontSize: 16),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      BriskStatusBanner(
                        variant: BriskStatusBannerVariant.warning,
                        isPersian: s.isRtl,
                        message: isRotated
                            ? (s.isRtl
                                ? 'کلید قبلی دیگر کار نمی‌کند. این کلید جدید را در جای امنی ذخیره کنید.'
                                : 'Your old recovery key no longer works. Save this new key somewhere safe.')
                            : (s.isRtl
                                ? 'این کلید را در جای امنی نگهداری کنید؛ برای بازیابی پیام‌های قدیمی لازم است.'
                                : 'Store this key safely. You need it to restore encrypted messages on new devices.'),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colors.surface2,
                          borderRadius: BriskRadius.sm,
                          border: Border.all(color: colors.borderSubtle),
                        ),
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: SelectableText(
                            grouped,
                            textAlign: TextAlign.center,
                            style: BriskType.mono(color: colors.textPrimary)
                                .copyWith(
                                  fontSize: 14,
                                  height: 1.65,
                                  letterSpacing: 0.4,
                                ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        borderRadius: BriskRadius.sm,
                        onTap: () =>
                            setDlg(() => savedConfirmed = !savedConfirmed),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Checkbox(
                                value: savedConfirmed,
                                activeColor: colors.brandPrimary,
                                onChanged: (v) =>
                                    setDlg(() => savedConfirmed = v == true),
                              ),
                              Expanded(
                                child: Text(
                                  s.isRtl
                                      ? 'این کلید بازیابی را در جای امنی ذخیره کرده‌ام.'
                                      : 'I have saved this recovery key in a safe place.',
                                  style: BriskType.caption(
                                    isPersian: s.isRtl,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: BriskButton(
                              label: s.isRtl ? 'کپی کلید' : 'Copy',
                              leadingIcon: LucideIcons.copy,
                              variant: BriskButtonVariant.secondary,
                              expand: true,
                              isPersian: s.isRtl,
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: grouped),
                                );
                                widget.onShowToast(s.copied);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: BriskButton(
                              label: s.isRtl ? 'ذخیره کردم' : 'Done',
                              expand: true,
                              isPersian: s.isRtl,
                              onPressed: savedConfirmed
                                  ? () => Navigator.of(ctx).pop()
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _onRestoreBackup() async {
    if (_busyBackup != null) return;
    final s = widget.controller.strings;
    final ctrl = TextEditingController();
    String? key;
    try {
      key = await showDialog<String>(
        context: context,
        barrierColor: context.briskColors.scrim,
        builder: (ctx) {
          final colors = ctx.briskColors;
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
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.isRtl
                            ? 'بازیابی با کلید بازیابی'
                            : 'Restore with recovery key',
                        style: BriskType.sectionTitle(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.isRtl
                            ? 'کلید بازیابی یا عبارت عبور پشتیبان خود را وارد کنید.'
                            : 'Enter your recovery key or backup passphrase.',
                        style: BriskType.bodyCompact(
                          isPersian: s.isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: ctrl,
                          autofocus: true,
                          maxLines: 3,
                          minLines: 2,
                          style: BriskType.mono(color: colors.textPrimary),
                          decoration: InputDecoration(
                            hintText: 'EsTc ...',
                            filled: true,
                            fillColor: colors.surface2,
                            border: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: colors.borderSubtle),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          BriskButton(
                            label: s.cancel,
                            variant: BriskButtonVariant.secondary,
                            isPersian: s.isRtl,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                          const SizedBox(width: 8),
                          BriskButton(
                            label: s.isRtl ? 'بازیابی' : 'Restore',
                            isPersian: s.isRtl,
                            onPressed: () =>
                                Navigator.of(ctx).pop(ctrl.text.trim()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
    if (key == null || key.isEmpty || !mounted) return;
    setState(() => _busyBackup = _BackupAction.restore);
    try {
      final ok = await widget.controller.restoreKeyBackup(key);
      if (!mounted) return;
      if (ok) {
        widget.onShowToast(
          s.isRtl ? 'پشتیبان کلید بازیابی شد' : 'Key backup restored',
        );
      } else {
        await _showBackupError(
          s.isRtl ? 'پشتیبان کلید یافت نشد' : 'No key backup found',
          s.isRtl
              ? 'هیچ پشتیبان کلید اتاقی روی سرور برای این حساب یافت نشد.'
              : 'No server-side room key backup was found for this account.',
        );
      }
    } catch (e) {
      if (mounted) {
        await _showBackupError(
          s.isRtl ? 'بازیابی ناموفق بود' : 'Failed to restore key backup',
          e,
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = null);
    }
  }

  Future<String?> _promptPassphrase({
    required String title,
    required String description,
    required String confirmLabel,
    bool confirmTwice = false,
  }) async {
    final s = widget.controller.strings;
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? error;
    try {
      return await showDialog<String>(
        context: context,
        barrierColor: context.briskColors.scrim,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final colors = ctx.briskColors;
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
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
                          style: BriskType.sectionTitle(
                            isPersian: s.isRtl,
                            color: colors.textPrimary,
                          ).copyWith(fontSize: 16),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          description,
                          style: BriskType.bodyCompact(
                            isPersian: s.isRtl,
                            color: colors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: passCtrl,
                          obscureText: true,
                          autofocus: true,
                          decoration: InputDecoration(
                            hintText: s.isRtl ? 'عبارت عبور' : 'Passphrase',
                            filled: true,
                            fillColor: colors.surface2,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: colors.borderSubtle),
                            ),
                          ),
                        ),
                        if (confirmTwice) ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: confirmCtrl,
                            obscureText: true,
                            decoration: InputDecoration(
                              hintText: s.isRtl
                                  ? 'تکرار عبارت عبور'
                                  : 'Confirm passphrase',
                              errorText: error,
                              filled: true,
                              fillColor: colors.surface2,
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BriskRadius.sm,
                                borderSide:
                                    BorderSide(color: colors.borderSubtle),
                              ),
                            ),
                          ),
                        ] else if (error != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            error!,
                            style: BriskType.caption(
                              isPersian: s.isRtl,
                              color: colors.statusDangerText,
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            BriskButton(
                              label: s.cancel,
                              variant: BriskButtonVariant.secondary,
                              isPersian: s.isRtl,
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                            const SizedBox(width: 8),
                            BriskButton(
                              label: confirmLabel,
                              isPersian: s.isRtl,
                              onPressed: () {
                                final pw = passCtrl.text;
                                if (pw.trim().isEmpty) {
                                  setDlg(() => error = s.isRtl
                                      ? 'عبارت عبور خالی است'
                                      : 'Passphrase cannot be empty');
                                  return;
                                }
                                if (confirmTwice && pw != confirmCtrl.text) {
                                  setDlg(() => error = s.isRtl
                                      ? 'عبارت‌ها مطابقت ندارند'
                                      : 'Passphrases do not match');
                                  return;
                                }
                                Navigator.of(ctx).pop(pw);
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
          },
        ),
      );
    } finally {
      passCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _onExportKeys() async {
    if (_busyBackup != null) return;
    final s = widget.controller.strings;
    final pw = await _promptPassphrase(
      title: s.isRtl ? 'خروجی کلیدهای اتاق' : 'Export room keys',
      description: s.isRtl
          ? 'یک عبارت عبور برای رمزنگاری فایل کلید انتخاب کنید.'
          : 'Choose a passphrase to encrypt your exported Megolm key file.',
      confirmLabel: s.isRtl ? 'ادامه' : 'Continue',
      confirmTwice: true,
    );
    if (pw == null || !mounted) return;
    final location = await getSaveLocation(
      suggestedName: 'brisk-room-keys.txt',
      acceptedTypeGroups: const [_kKeyFileTypeGroup],
    );
    if (location == null || !mounted) return;
    setState(() => _busyBackup = _BackupAction.exportKeys);
    try {
      await widget.controller.exportRoomKeys(
        path: location.path,
        passphrase: pw,
      );
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'کلیدهای اتاق ذخیره شدند' : 'Room keys exported',
        );
      }
    } catch (e) {
      if (mounted) {
        await _showBackupError(
          s.isRtl ? 'خروجی کلیدها ناموفق بود' : 'Failed to export room keys',
          e,
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = null);
    }
  }

  Future<void> _onImportKeys() async {
    if (_busyBackup != null) return;
    final s = widget.controller.strings;
    final file = await openFile(acceptedTypeGroups: const [_kKeyFileTypeGroup]);
    if (file == null || !mounted) return;
    final pw = await _promptPassphrase(
      title: s.isRtl ? 'ورود کلیدهای اتاق' : 'Import room keys',
      description: s.isRtl
          ? 'عبارت عبور فایل انتخاب‌شده را وارد کنید.'
          : 'Enter the passphrase for the selected key file.',
      confirmLabel: s.isRtl ? 'ورود' : 'Import',
    );
    if (pw == null || !mounted) return;
    setState(() => _busyBackup = _BackupAction.importKeys);
    try {
      final count = await widget.controller.importRoomKeys(
        path: file.path,
        passphrase: pw,
      );
      if (mounted) {
        widget.onShowToast(
          BriskDigits.localize(
            s.isRtl
                ? '$count کلید اتاق وارد شد'
                : 'Imported $count room ${count == 1 ? 'key' : 'keys'}',
            isPersian: s.isRtl,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        await _showBackupError(
          s.isRtl ? 'ورود کلیدها ناموفق بود' : 'Failed to import room keys',
          e,
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = null);
    }
  }

  // --- Change Password ---

  Future<void> _onChangePassword() async {
    final c = widget.controller;
    final s = c.strings;
    final hasBackup =
        (c.encryptionStatus?.backupState ?? '').toLowerCase() == 'enabled';

    final changedWithLogout = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: context.briskColors.scrim,
      builder: (_) => _ChangePasswordDialog(
        controller: c,
        hasBackup: hasBackup,
      ),
    );

    if (changedWithLogout == null || !mounted) return;
    if (changedWithLogout && c.serverCapabilities.canUseDevicesApi) {
      await _loadDevices();
    }
    if (!mounted) return;
    widget.onShowToast(
      changedWithLogout
          ? (s.isRtl
              ? 'رمز عبور تغییر کرد و سایر دستگاه‌ها خارج شدند'
              : 'Password updated and other devices signed out')
          : (s.isRtl ? 'رمز عبور با موفقیت تغییر کرد' : 'Password updated'),
    );
  }

  // --- App Lock ---

  Future<void> _configureAppLock({required bool isChange}) async {
    final c = widget.controller;
    final s = c.strings;
    if (_isMobile) {
      final initialLen = c.appLockService.passcodeLength == 6 ? 6 : 4;
      final pin = await showMobilePinSetupSheet(
        context,
        strings: s,
        isChange: isChange,
        initialLength: initialLen,
      );
      if (pin == null || !AppLockService.isValidPin(pin)) return;
      await c.appLockService.setPasscode(pin);
      if (mounted) {
        widget.onShowToast(s.isRtl ? 'پین ذخیره شد' : 'PIN saved');
      }
      return;
    }

    final first = TextEditingController();
    final confirm = TextEditingController();
    String? err;
    String? passcode;
    try {
      passcode = await showDialog<String>(
        context: context,
        barrierColor: context.briskColors.scrim,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final colors = ctx.briskColors;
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
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          isChange
                              ? (s.isRtl ? 'تغییر رمز برنامه' : 'Change passcode')
                              : (s.isRtl ? 'تنظیم رمز برنامه' : 'Set passcode'),
                          style: BriskType.sectionTitle(
                            isPersian: s.isRtl,
                            color: colors.textPrimary,
                          ).copyWith(fontSize: 16),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: first,
                          obscureText: true,
                          autofocus: true,
                          decoration: InputDecoration(
                            hintText: s.isRtl
                                ? 'رمز عبور یا پین جدید'
                                : 'New passcode or PIN',
                            filled: true,
                            fillColor: colors.surface2,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: colors.borderSubtle),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: confirm,
                          obscureText: true,
                          decoration: InputDecoration(
                            hintText: s.isRtl
                                ? 'تکرار رمز عبور'
                                : 'Confirm passcode',
                            errorText: err,
                            filled: true,
                            fillColor: colors.surface2,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: colors.borderSubtle),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            BriskButton(
                              label: s.cancel,
                              variant: BriskButtonVariant.secondary,
                              isPersian: s.isRtl,
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                            const SizedBox(width: 8),
                            BriskButton(
                              label: s.isRtl ? 'ذخیره' : 'Save',
                              isPersian: s.isRtl,
                              onPressed: () {
                                final a = first.text;
                                if (a.isEmpty) {
                                  setDlg(() => err = s.isRtl
                                      ? 'رمز نمی‌تواند خالی باشد'
                                      : 'Passcode cannot be empty');
                                } else if (a != confirm.text) {
                                  setDlg(() => err = s.isRtl
                                      ? 'رمزها مطابقت ندارند'
                                      : 'Passcodes do not match');
                                } else {
                                  Navigator.of(ctx).pop(a);
                                }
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
          },
        ),
      );
    } finally {
      first.dispose();
      confirm.dispose();
    }
    if (passcode == null || !mounted) return;
    await c.appLockService.setPasscode(passcode);
    if (mounted) {
      widget.onShowToast(
        s.isRtl ? 'رمز عبور برنامه ذخیره شد' : 'App passcode saved',
      );
    }
  }

  static String _formatE2eeState(String raw, bool isRtl) {
    final lower = raw.trim().toLowerCase();
    return switch (lower) {
      'enabled' => isRtl ? 'فعال' : 'Enabled',
      'disabled' => isRtl ? 'غیرفعال' : 'Disabled',
      'incomplete' => isRtl ? 'ناقص' : 'Incomplete',
      'creating' || 'enabling' => isRtl ? 'در حال فعال‌سازی' : 'Enabling',
      'unknown' || '' => isRtl ? 'نامشخص' : 'Unknown',
      _ => raw,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final caps = c.serverCapabilities;
    final e2ee = c.encryptionStatus;
    final colors = context.briskColors;
    final lock = c.appLockService;

    final deviceId = e2ee?.deviceId ?? c.session?.deviceId ?? '—';
    final crossReady = e2ee?.isCrossSigningReady ?? false;
    final rawBackupState = e2ee?.backupState ?? '';
    final rawRecoveryState = e2ee?.recoveryState ?? '';
    final backupActive = rawBackupState.toLowerCase() == 'enabled';
    final backupExistsOnServer = e2ee?.backupExistsOnServer ?? false;
    final backupState = _formatE2eeState(rawBackupState, s.isRtl);
    final recoveryState = _formatE2eeState(rawRecoveryState, s.isRtl);
    final otherDevices =
        _devices.where((d) => !d.isCurrent).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Device Verification & Cross-Signing
        SettingsGroupHeading(
          title: s.isRtl
              ? 'تأیید دستگاه و رمزنگاری'
              : 'Device verification & encryption',
          isPersian: s.isRtl,
          trailing: BriskButton(
            label: s.isRtl ? 'بررسی مجدد' : 'Refresh',
            leadingIcon: LucideIcons.refreshCw,
            variant: BriskButtonVariant.ghost,
            compact: true,
            isPersian: s.isRtl,
            onPressed: _refreshingE2ee ? null : _refreshEncryption,
          ),
        ),
        SettingsGroupCard(
          children: [
            SettingsKeyValueRow(
              icon: LucideIcons.shieldCheck,
              label: s.isRtl ? 'امضای متقابل' : 'Cross-signing',
              value: '',
              isPersian: s.isRtl,
              trailing: e2ee == null
                  ? SettingsPill(
                      label: s.isRtl ? 'در حال بررسی' : 'Not loaded',
                      isPersian: s.isRtl,
                    )
                  : SettingsPill(
                      label: crossReady
                          ? (s.isRtl ? 'آماده' : 'Ready')
                          : (s.isRtl ? 'نیاز به تنظیم' : 'Not ready'),
                      isPersian: s.isRtl,
                      tone: crossReady
                          ? SettingsIconTone.success
                          : SettingsIconTone.warning,
                      icon: crossReady
                          ? LucideIcons.check
                          : LucideIcons.triangleAlert,
                    ),
            ),
            const SettingsDivider(indent: 42),
            SettingsKeyValueRow(
              icon: LucideIcons.smartphone,
              label: s.isRtl ? 'شناسه دستگاه' : 'Device ID',
              value: deviceId,
              isPersian: s.isRtl,
              ltrValue: true,
              monospace: true,
            ),
            const SettingsDivider(indent: 42),
            SettingsKeyValueRow(
              icon: LucideIcons.keyRound,
              label: s.isRtl ? 'وضعیت بازیابی' : 'Recovery state',
              value: recoveryState,
              isPersian: s.isRtl,
            ),
            const SettingsDivider(indent: 42),
            SettingsKeyValueRow(
              icon: LucideIcons.cloud,
              label: s.isRtl ? 'پشتیبان کلید' : 'Key backup',
              value: backupState,
              isPersian: s.isRtl,
            ),
            const SettingsDivider(indent: 42),
            SettingsActionRow(
              key: const ValueKey<String>('settings_verify_sas_row'),
              icon: LucideIcons.shieldCheck,
              tone: SettingsIconTone.brand,
              title: s.isRtl
                  ? 'تأیید دستگاه با ایموجی (SAS)'
                  : 'Verify device with emojis (SAS)',
              subtitle: s.isRtl
                  ? 'مقایسه ۷ ایموجی با دستگاه دیگر برای تأیید رمزنگاری سرتاسری'
                  : 'Compare 7 emojis with another device to verify end-to-end encryption',
              showChevron: true,
              isPersian: s.isRtl,
              onTap: c.session != null ? () => _onVerifyDeviceWithEmojis() : null,
            ),
          ],
        ),

        // 2. Key Backup & Recovery (server backup gated by ServerCapabilities)
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'پشتیبان کلید و انتقال امن' : 'Key backup & recovery',
          isPersian: s.isRtl,
          trailing: backupActive
              ? SettingsPill(
                  label: s.isRtl ? 'پشتیبان فعال' : 'Backup active',
                  isPersian: s.isRtl,
                  tone: SettingsIconTone.success,
                  icon: LucideIcons.check,
                )
              : null,
        ),
        SettingsGroupCard(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              caps.canUseKeyBackup
                  ? (backupActive
                      ? (s.isRtl
                          ? 'کلیدهای رمزنگاری شما روی سرور پشتیبان‌گیری می‌شوند. می‌توانید کلیدها را بازیابی کرده یا یک فایل محلی رمزنگاری‌شده ذخیره کنید.'
                          : 'Your encryption keys are actively backed up. You can restore keys on this device or save an encrypted local Megolm copy.')
                      : (s.isRtl
                          ? 'کلیدهای رمزنگاری را پشتیبان‌گیری کنید تا پیام‌های قدیمی روی دستگاه‌های جدید قابل خواندن بمانند.'
                          : 'Back up encryption keys to the server or export an encrypted Megolm file so older messages remain readable across devices.'))
                  : (s.isRtl
                      ? 'این سرور از پشتیبان‌گیری ابری کلید پشتیبانی نمی‌کند؛ می‌توانید از خروجی/ورود محلی Megolm استفاده کنید.'
                      : 'This server does not advertise server-side key backup. You can still export and import encrypted Megolm key files locally.'),
              style: BriskType.caption(
                isPersian: s.isRtl,
                color: colors.textSecondary,
              ).copyWith(height: 1.5),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final primaryButtons = <Widget>[
                  if (caps.canUseKeyBackup && backupActive)
                    BriskButton(
                      label: s.isRtl
                          ? 'ساخت کلید بازیابی جدید'
                          : 'Create new recovery key',
                      leadingIcon: LucideIcons.refreshCw,
                      expand: true,
                      isPersian: s.isRtl,
                      onPressed:
                          _busyBackup == null ? _onRotateRecoveryKey : null,
                    )
                  else if (caps.canUseKeyBackup && !backupExistsOnServer)
                    BriskButton(
                      label: s.isRtl
                          ? 'فعال‌سازی پشتیبان'
                          : 'Enable key backup',
                      leadingIcon: LucideIcons.cloudUpload,
                      expand: true,
                      isPersian: s.isRtl,
                      onPressed: _busyBackup == null ? _onEnableBackup : null,
                    ),
                  if (caps.canUseKeyBackup)
                    BriskButton(
                      label: s.isRtl
                          ? 'بازیابی با کلید'
                          : 'Restore with key',
                      leadingIcon: LucideIcons.keyRound,
                      variant: (backupExistsOnServer && !backupActive)
                          ? BriskButtonVariant.primary
                          : BriskButtonVariant.secondary,
                      expand: true,
                      isPersian: s.isRtl,
                      onPressed: _busyBackup == null ? _onRestoreBackup : null,
                    ),
                ];

                final fileButtons = <Widget>[
                  BriskButton(
                    label: s.isRtl ? 'خروجی کلیدها' : 'Export room keys',
                    leadingIcon: LucideIcons.download,
                    variant: BriskButtonVariant.ghost,
                    compact: true,
                    expand: true,
                    isPersian: s.isRtl,
                    onPressed: _busyBackup == null ? _onExportKeys : null,
                  ),
                  BriskButton(
                    label: s.isRtl ? 'ورود کلیدها' : 'Import room keys',
                    leadingIcon: LucideIcons.upload,
                    variant: BriskButtonVariant.ghost,
                    compact: true,
                    expand: true,
                    isPersian: s.isRtl,
                    onPressed: _busyBackup == null ? _onImportKeys : null,
                  ),
                ];

                final useTwoCol = constraints.maxWidth >= 460;
                Widget layoutButtons(List<Widget> btns) {
                  if (btns.isEmpty) return const SizedBox.shrink();
                  if (!useTwoCol || btns.length == 1) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < btns.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          btns[i],
                        ],
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: btns[0]),
                      const SizedBox(width: 10),
                      Expanded(child: btns[1]),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (primaryButtons.isNotEmpty) ...[
                      layoutButtons(primaryButtons),
                      const SizedBox(height: 14),
                      const SettingsDivider(indent: 0),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      s.isRtl
                          ? 'فایل محلی کلیدها (اختیاری)'
                          : 'Local key file backup (optional)',
                      style: BriskType.micro(
                        isPersian: s.isRtl,
                        color: colors.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    layoutButtons(fileButtons),
                  ],
                );
              },
            ),
          ],
        ),

        // 3. Active Sessions / Devices
        if (caps.canUseDevicesApi) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: BriskDigits.localize(
              s.isRtl
                  ? 'نشست‌های فعال${_devicesLoaded ? ' (${_devices.length})' : ''}'
                  : 'Active sessions${_devicesLoaded ? ' (${_devices.length})' : ''}',
              isPersian: s.isRtl,
            ),
            isPersian: s.isRtl,
            trailing: BriskButton(
              label: s.isRtl ? 'به‌روزرسانی' : 'Refresh',
              leadingIcon: LucideIcons.refreshCw,
              variant: BriskButtonVariant.ghost,
              compact: true,
              isPersian: s.isRtl,
              onPressed: _loadingDevices ? null : _loadDevices,
            ),
          ),
          SettingsGroupCard(
            children: [
              if (_loadingDevices && !_devicesLoaded)
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        s.isRtl
                            ? 'در حال دریافت نشست‌ها…'
                            : 'Loading active sessions…',
                        style: BriskType.caption(
                          isPersian: s.isRtl,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                )
              else if (_devicesError != null)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    _devicesError!,
                    style: BriskType.caption(
                      isPersian: s.isRtl,
                      color: colors.statusDangerText,
                    ),
                  ),
                )
              else if (_devices.isEmpty)
                SettingsActionRow(
                  icon: LucideIcons.monitorSmartphone,
                  title: s.isRtl ? 'نشستی یافت نشد' : 'No active sessions',
                  isPersian: s.isRtl,
                )
              else ...[
                for (var i = 0; i < _devices.length; i++) ...[
                  () {
                    final d = _devices[i];
                    final busy = _busyDeviceIds.contains(d.deviceId);
                    final sub = [
                      d.deviceId,
                      if (d.lastSeenIp != null && d.lastSeenIp!.isNotEmpty)
                        d.lastSeenIp!,
                    ].join(' · ');
                    return SettingsActionRow(
                      icon: d.isCurrent
                          ? LucideIcons.laptop
                          : LucideIcons.smartphone,
                      tone: d.isCurrent
                          ? SettingsIconTone.brand
                          : SettingsIconTone.neutral,
                      title: d.label,
                      subtitle: sub,
                      isPersian: s.isRtl,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (d.isCurrent)
                            SettingsPill(
                              label: s.isRtl ? 'این دستگاه' : 'This device',
                              isPersian: s.isRtl,
                              tone: SettingsIconTone.success,
                            ),
                          IconButton(
                            tooltip: s.isRtl ? 'تغییر نام' : 'Rename',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              LucideIcons.pencil,
                              size: 15,
                              color: colors.textMuted,
                            ),
                            onPressed: busy ? null : () => _renameDevice(d),
                          ),
                          if (!d.isCurrent)
                            IconButton(
                              tooltip: s.isRtl ? 'پایان نشست' : 'Terminate',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                LucideIcons.logOut,
                                size: 15,
                                color: colors.statusDangerText,
                              ),
                              onPressed: busy || _terminatingAll
                                  ? null
                                  : () => _terminateDevice(d),
                            ),
                        ],
                      ),
                    );
                  }(),
                  if (i < _devices.length - 1)
                    const SettingsDivider(indent: 58),
                ],
                if (otherDevices.isNotEmpty) ...[
                  const SettingsDivider(indent: 16),
                  SettingsActionRow(
                    icon: LucideIcons.shieldX,
                    title: s.isRtl
                        ? 'پایان دادن به همه نشست‌های دیگر'
                        : 'Terminate all other sessions',
                    destructive: true,
                    isPersian: s.isRtl,
                    onTap: _terminatingAll
                        ? null
                        : () => _terminateAllOther(otherDevices),
                  ),
                ],
              ],
            ],
          ),
        ],

        // 4. Account Password (visible unless server explicitly disables m.change_password)
        if (caps.supportsChangePassword != false) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: s.isRtl ? 'رمز عبور حساب' : 'Account password',
            isPersian: s.isRtl,
          ),
          SettingsGroupCard(
            children: [
              SettingsActionRow(
                key: const ValueKey('settings_change_password_row'),
                icon: LucideIcons.keyRound,
                tone: SettingsIconTone.brand,
                title: s.isRtl ? 'تغییر رمز عبور' : 'Change password',
                subtitle: s.isRtl
                    ? 'رمز عبور حساب ماتریکس را تغییر دهید و وضعیت سایر دستگاه‌ها را انتخاب کنید.'
                    : 'Update your Matrix account password and choose whether to sign out other devices.',
                showChevron: true,
                isPersian: s.isRtl,
                onTap: _onChangePassword,
              ),
            ],
          ),
        ],

        // 5. App Lock
        const SizedBox(height: 22),
        ListenableBuilder(
          listenable: lock,
          builder: (context, _) {
            final timeoutOptions = const <(int, String, String)>[
              (0, 'Manual', 'دستی'),
              (1, '1 min', '۱ دقیقه'),
              (5, '5 min', '۵ دقیقه'),
              (15, '15 min', '۱۵ دقیقه'),
              (60, '1 hour', '۱ ساعت'),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroupHeading(
                  title: _isMobile
                      ? (s.isRtl ? 'قفل پین و بیومتریک' : 'PIN lock & biometrics')
                      : (s.isRtl ? 'قفل برنامه' : 'App lock'),
                  isPersian: s.isRtl,
                ),
                SettingsGroupCard(
                  children: [
                    SettingsSwitchRow(
                      icon: LucideIcons.lock,
                      title: s.isRtl ? 'فعال‌سازی قفل برنامه' : 'Enable app lock',
                      subtitle: lock.isEnabled
                          ? (s.isRtl
                              ? 'محافظت‌شده با رمز محلی'
                              : 'Protected with local passcode')
                          : (s.isRtl
                              ? 'برای قفل کردن بی\u200cریسک یک پین یا رمز تنظیم کنید.'
                              : 'Set a PIN or passcode to lock Brisk.'),
                      value: lock.isEnabled,
                      isPersian: s.isRtl,
                      onChanged: (next) async {
                        if (next && !lock.isEnabled) {
                          await _configureAppLock(isChange: false);
                        } else if (!next && lock.isEnabled) {
                          final ok = await showSettingsConfirmDialog(
                            context,
                            title: s.isRtl
                                ? 'غیرفعال‌سازی قفل برنامه؟'
                                : 'Disable app lock?',
                            message: s.isRtl
                                ? 'پین یا رمز عبور محلی حذف می‌شود و برنامه بدون قفل باز خواهد شد.'
                                : 'Your local PIN or passcode will be removed and Brisk will open unlocked.',
                            confirmLabel: s.isRtl ? 'غیرفعال‌سازی' : 'Disable',
                            cancelLabel: s.cancel,
                            isPersian: s.isRtl,
                          );
                          if (ok) {
                            await lock.removePasscode();
                            if (mounted) {
                              widget.onShowToast(
                                s.isRtl ? 'قفل برنامه خاموش شد' : 'App lock disabled',
                              );
                            }
                          }
                        }
                      },
                    ),
                    if (lock.isEnabled) ...[
                      const SettingsDivider(indent: 58),
                      SettingsActionRow(
                        icon: LucideIcons.keyRound,
                        title: _isMobile
                            ? (s.isRtl ? 'تغییر پین' : 'Change PIN')
                            : (s.isRtl ? 'تغییر رمز عبور' : 'Change passcode'),
                        showChevron: true,
                        isPersian: s.isRtl,
                        onTap: () => _configureAppLock(isChange: true),
                      ),
                      if (lock.biometricsAvailable) ...[
                        const SettingsDivider(indent: 58),
                        SettingsSwitchRow(
                          icon: LucideIcons.fingerprint,
                          title: s.isRtl
                              ? 'بازگشایی با اثر انگشت / چهره'
                              : 'Unlock with biometrics',
                          value: lock.useTouchId,
                          isPersian: s.isRtl,
                          onChanged: lock.setUseTouchId,
                        ),
                      ],
                      const SettingsDivider(indent: 58),
                      SettingsSwitchRow(
                        icon: LucideIcons.eyeOff,
                        title: s.isRtl
                            ? 'پنهان‌کردن محتوای اعلان در حالت قفل'
                            : 'Hide notification content while locked',
                        value: lock.hideNotificationsWhenLocked,
                        isPersian: s.isRtl,
                        onChanged: lock.setHideNotificationsWhenLocked,
                      ),
                      const SettingsDivider(indent: 58),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.isRtl ? 'قفل خودکار' : 'Auto-lock timeout',
                              style: BriskType.caption(
                                isPersian: s.isRtl,
                                color: colors.textSecondary,
                              ).copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final opt in timeoutOptions)
                                  SettingsChoiceChip(
                                    label: s.isRtl ? opt.$3 : opt.$2,
                                    selected: lock.autoLockMinutes == opt.$1,
                                    isPersian: s.isRtl,
                                    onTap: () =>
                                        lock.setAutoLockMinutes(opt.$1),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SettingsDivider(indent: 16),
                      SettingsActionRow(
                        icon: LucideIcons.lockKeyhole,
                        title: s.isRtl ? 'قفل کردن همین الان' : 'Lock now',
                        isPersian: s.isRtl,
                        onTap: lock.lockNow,
                      ),
                    ],
                  ],
                ),
              ],
            );
          },
        ),

        // 5. Presence & Last Seen Privacy (STRICTLY gated by ServerCapabilities!)
        if (caps.canUsePresence) ...[
          const SizedBox(height: 22),
          ListenableBuilder(
            listenable: c.presenceStore,
            builder: (context, _) {
              final current = c.presenceStore.lastSeenPrivacy;
              final options = const <(LastSeenPrivacy, String, String)>[
                (LastSeenPrivacy.everybody, 'Everybody', 'همه'),
                (LastSeenPrivacy.contacts, 'Contacts', 'مخاطبین'),
                (LastSeenPrivacy.nobody, 'Nobody', 'هیچ‌کس'),
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsGroupHeading(
                    title: s.isRtl
                        ? 'آخرین بازدید و وضعیت آنلاین'
                        : 'Last seen & online',
                    isPersian: s.isRtl,
                  ),
                  SettingsGroupCard(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        s.isRtl
                            ? 'مشخص کنید چه کسانی وضعیت آنلاین و آخرین بازدید شما را ببینند.'
                            : 'Choose who can see your online status and last seen time.',
                        style: BriskType.caption(
                          isPersian: s.isRtl,
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final opt in options)
                            SettingsChoiceChip(
                              label: s.isRtl ? opt.$3 : opt.$2,
                              selected: current == opt.$1,
                              isPersian: s.isRtl,
                              onTap: () => c.updateLastSeenPrivacy(opt.$1),
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],

        // 5b. Opt-In Link Previews (strictly OFF by default; E2EE gated by warning)
        const SizedBox(height: 22),
        ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[c, c.linkPreviewService]),
          builder: (context, _) {
            final previewsOn = c.linkPreviewsEnabled;
            final encryptedAllowed = c.linkPreviewsInEncryptedRooms;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroupHeading(
                  title: s.isRtl ? 'پیش‌نمایش لینک‌ها' : 'Link previews',
                  isPersian: s.isRtl,
                ),
                SettingsGroupCard(
                  children: [
                    SettingsSwitchRow(
                      key: const ValueKey<String>(
                        'settings_link_previews_toggle',
                      ),
                      icon: LucideIcons.globe,
                      title: s.isRtl ? 'پیش‌نمایش لینک‌ها' : 'Link previews',
                      subtitle: s.isRtl
                          ? 'نمایش عنوان و توضیح وب‌سایت برای لینک‌ها در گفتگوها (پیش‌فرض خاموش)'
                          : 'Fetch webpage title and description for links in chats (off by default)',
                      value: previewsOn,
                      isPersian: s.isRtl,
                      onChanged: (next) async {
                        await c.setLinkPreviewsEnabled(next);
                      },
                    ),
                    const SettingsDivider(indent: 58),
                    SettingsSwitchRow(
                      key: const ValueKey<String>(
                        'settings_link_previews_encrypted_toggle',
                      ),
                      icon: LucideIcons.shieldAlert,
                      title: s.isRtl
                          ? 'اجازه در گفتگوهای رمزنگاری‌شده'
                          : 'Allow in encrypted chats',
                      subtitle: s.isRtl
                          ? 'هشدار حریم خصوصی: نشانی IP شما و آدرس لینک خارج از E2EE به وب‌سایت مقصد ارسال می‌شود.'
                          : 'Privacy warning: exposes your IP address and URL outside E2EE to the linked website.',
                      value: encryptedAllowed,
                      enabled: previewsOn,
                      isPersian: s.isRtl,
                      onChanged: (next) async {
                        if (!next) {
                          await c.setLinkPreviewsInEncryptedRooms(false);
                          return;
                        }
                        final accepted =
                            await showEncryptedLinkPreviewWarningDialog(
                          context,
                          isPersian: s.isRtl,
                        );
                        if (!accepted || !mounted) return;
                        await c.setLinkPreviewsInEncryptedRooms(true);
                      },
                    ),
                  ],
                ),
              ],
            );
          },
        ),

        // 5c. Blocked Users (Matrix m.ignored_user_list)
        const SizedBox(height: 22),
        ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final blocked = c.ignoredUsers.toList()..sort();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroupHeading(
                  title: BriskDigits.localize(
                    s.isRtl
                        ? 'کاربران مسدودشده${blocked.isNotEmpty ? ' (${blocked.length})' : ''}'
                        : 'Blocked users${blocked.isNotEmpty ? ' (${blocked.length})' : ''}',
                    isPersian: s.isRtl,
                  ),
                  isPersian: s.isRtl,
                ),
                SettingsGroupCard(
                  children: [
                    if (blocked.isEmpty)
                      SettingsActionRow(
                        key: const ValueKey<String>(
                          'settings_blocked_users_empty',
                        ),
                        icon: LucideIcons.userCheck,
                        title: s.isRtl
                            ? 'هیچ کاربری مسدود نشده است'
                            : 'No blocked users',
                        subtitle: s.isRtl
                            ? 'پیام‌های کاربران مسدودشده از گفتگوها پنهان می‌شوند.'
                            : 'Messages from blocked users are hidden from your timelines.',
                        isPersian: s.isRtl,
                      )
                    else
                      for (var i = 0; i < blocked.length; i++) ...[
                        () {
                          final uid = blocked[i];
                          return SettingsActionRow(
                            key: ValueKey<String>('settings_blocked_user_$uid'),
                            icon: LucideIcons.userX,
                            tone: SettingsIconTone.danger,
                            title: uid,
                            isPersian: s.isRtl,
                            trailing: BriskButton(
                              key: ValueKey<String>(
                                'settings_unblock_user_$uid',
                              ),
                              label: s.isRtl ? 'رفع مسدودی' : 'Unblock',
                              variant: BriskButtonVariant.secondary,
                              compact: true,
                              isPersian: s.isRtl,
                              onPressed: () async {
                                final ok = await c.unblockUser(uid);
                                if (!mounted) return;
                                widget.onShowToast(
                                  ok
                                      ? (s.isRtl
                                          ? 'مسدودی کاربر برداشته شد'
                                          : 'User unblocked')
                                      : (c.sendError ??
                                          (s.isRtl
                                              ? 'خطا در رفع مسدودی'
                                              : 'Failed to unblock user')),
                                  isError: !ok,
                                );
                              },
                            ),
                          );
                        }(),
                        if (i < blocked.length - 1)
                          const SettingsDivider(indent: 58),
                      ],
                  ],
                ),
              ],
            );
          },
        ),

        // 6. Safe Sign Out
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'خروج' : 'Session',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsActionRow(
              icon: LucideIcons.logOut,
              title: s.isRtl ? 'خروج از حساب' : 'Sign out',
              subtitle: s.isRtl
                  ? 'هشدارهای پشتیبان کلید و پیام‌های ارسال‌نشده پیش از خروج نمایش داده می‌شوند.'
                  : 'Warns about missing key backup and queued unsent messages before signing out.',
              destructive: true,
              isPersian: s.isRtl,
              onTap: () => showSafeSignOutDialog(
                context,
                controller: c,
                onOpenKeyBackup: caps.canUseKeyBackup ? _onEnableBackup : null,
                popParentOnConfirm: widget.popParentOnSignOut,
              ),
            ),
            const SettingsDivider(indent: 58),
            SettingsActionRow(
              icon: LucideIcons.userX,
              title: s.isRtl
                  ? 'حذف دائمی حساب (غیرفعال‌سازی)'
                  : 'Delete (deactivate) account',
              subtitle: s.isRtl
                  ? 'غیرفعال‌سازی دائمی حساب با تأیید رمز عبور و نمایش هشدار درباره داده‌هایی که پاک می‌شوند یا باقی می‌مانند.'
                  : 'Permanently deactivate this Matrix account with password confirmation and a clear summary of what is and is not erased.',
              destructive: true,
              isPersian: s.isRtl,
              onTap: () => showDeactivateAccountDialog(
                context,
                controller: c,
                popParentOnSuccess: widget.popParentOnSignOut,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({
    required this.controller,
    required this.hasBackup,
  });

  final AppController controller;
  final bool hasBackup;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _showCurrent = false;
  bool _showNew = false;
  bool _showConfirm = false;
  bool _logoutDevices = false;
  bool _submitting = false;
  String? _inlineError;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  static String _stripExceptionPrefix(Object error) {
    var msg = error.toString().trim();
    if (msg.startsWith('Exception:')) {
      msg = msg.substring('Exception:'.length).trim();
    }
    return msg;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final s = widget.controller.strings;
    final cur = _currentCtrl.text;
    final next = _newCtrl.text;
    final confirm = _confirmCtrl.text;

    if (cur.isEmpty) {
      setState(() => _inlineError = s.isRtl
          ? 'رمز عبور فعلی را وارد کنید.'
          : 'Enter your current password.');
      return;
    }
    if (next.isEmpty) {
      setState(() => _inlineError = s.isRtl
          ? 'رمز عبور جدید را وارد کنید.'
          : 'Enter a new password.');
      return;
    }
    if (next == cur) {
      setState(() => _inlineError = s.isRtl
          ? 'رمز عبور جدید باید با رمز عبور فعلی متفاوت باشد.'
          : 'New password must be different from your current password.');
      return;
    }
    if (next != confirm) {
      setState(() => _inlineError = s.isRtl
          ? 'تکرار رمز عبور جدید مطابقت ندارد.'
          : 'New passwords do not match.');
      return;
    }

    setState(() {
      _submitting = true;
      _inlineError = null;
    });
    try {
      await widget.controller.changePassword(
        currentPassword: cur,
        newPassword: next,
        logoutDevices: _logoutDevices,
      );
      if (mounted) {
        Navigator.of(context).pop(_logoutDevices);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _inlineError = _stripExceptionPrefix(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller.strings;
    final colors = context.briskColors;

    InputDecoration passwordDecoration({
      required String hint,
      required bool visible,
      required VoidCallback onToggle,
    }) {
      return InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: colors.surface2,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BriskRadius.sm,
          borderSide: BorderSide(color: colors.borderSubtle),
        ),
        suffixIcon: IconButton(
          tooltip: visible
              ? (s.isRtl ? 'پنهان کردن' : 'Hide')
              : (s.isRtl ? 'نمایش' : 'Show'),
          icon: Icon(
            visible ? LucideIcons.eyeOff : LucideIcons.eye,
            size: 16,
            color: colors.textMuted,
          ),
          onPressed: _submitting ? null : onToggle,
        ),
      );
    }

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
                    const SettingsIconTile(
                      icon: LucideIcons.keyRound,
                      tone: SettingsIconTone.brand,
                      size: 36,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.isRtl ? 'تغییر رمز عبور' : 'Change password',
                        style: BriskType.sectionTitle(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                        ).copyWith(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  s.isRtl
                      ? 'رمز عبور فعلی و رمز عبور جدید حساب ماتریکس خود را وارد کنید.'
                      : 'Enter your current password and choose a new Matrix account password.',
                  style: BriskType.bodyCompact(
                    isPersian: s.isRtl,
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey('change_password_current_field'),
                  controller: _currentCtrl,
                  obscureText: !_showCurrent,
                  enabled: !_submitting,
                  autofocus: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: passwordDecoration(
                    hint: s.isRtl ? 'رمز عبور فعلی' : 'Current password',
                    visible: _showCurrent,
                    onToggle: () =>
                        setState(() => _showCurrent = !_showCurrent),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('change_password_new_field'),
                  controller: _newCtrl,
                  obscureText: !_showNew,
                  enabled: !_submitting,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: passwordDecoration(
                    hint: s.isRtl ? 'رمز عبور جدید' : 'New password',
                    visible: _showNew,
                    onToggle: () => setState(() => _showNew = !_showNew),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('change_password_confirm_field'),
                  controller: _confirmCtrl,
                  obscureText: !_showConfirm,
                  enabled: !_submitting,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: passwordDecoration(
                    hint: s.isRtl
                        ? 'تکرار رمز عبور جدید'
                        : 'Confirm new password',
                    visible: _showConfirm,
                    onToggle: () =>
                        setState(() => _showConfirm = !_showConfirm),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BriskRadius.sm,
                  onTap: _submitting
                      ? null
                      : () => setState(() => _logoutDevices = !_logoutDevices),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          key: const ValueKey(
                            'change_password_logout_devices_checkbox',
                          ),
                          value: _logoutDevices,
                          activeColor: colors.brandPrimary,
                          onChanged: _submitting
                              ? null
                              : (v) =>
                                  setState(() => _logoutDevices = v == true),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.isRtl
                                      ? 'خروج از سایر دستگاه‌ها'
                                      : 'Sign out other devices',
                                  style: BriskType.bodyCompact(
                                    isPersian: s.isRtl,
                                    color: colors.textPrimary,
                                  ).copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.isRtl
                                      ? 'همه نشست‌های دیگر به جز همین دستگاه خارج می‌شوند.'
                                      : 'Signs out all other sessions while keeping this device signed in.',
                                  style: BriskType.caption(
                                    isPersian: s.isRtl,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_logoutDevices && !widget.hasBackup) ...[
                  const SizedBox(height: 10),
                  BriskStatusBanner(
                    key: const ValueKey('change_password_no_backup_warning'),
                    variant: BriskStatusBannerVariant.warning,
                    isPersian: s.isRtl,
                    message: s.isRtl
                        ? 'پشتیبان کلید فعال نیست. خروج از سایر دستگاه‌ها ممکن است باعث شود در صورت از دست رفتن این دستگاه، دیگر نتوانید پیام‌های رمزنگاری‌شده قدیمی را بخوانید.'
                        : 'Key backup is not enabled. Signing out other devices may prevent reading older encrypted messages if this device is lost.',
                  ),
                ],
                if (_inlineError != null) ...[
                  const SizedBox(height: 10),
                  BriskStatusBanner(
                    key: const ValueKey('change_password_error_banner'),
                    variant: BriskStatusBannerVariant.error,
                    isPersian: s.isRtl,
                    message: _inlineError!,
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: s.cancel,
                      variant: BriskButtonVariant.secondary,
                      isPersian: s.isRtl,
                      onPressed:
                          _submitting ? null : () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    BriskButton(
                      key: const ValueKey('change_password_submit_button'),
                      label: _submitting
                          ? (s.isRtl ? 'در حال ذخیره…' : 'Updating…')
                          : (s.isRtl ? 'تغییر رمز عبور' : 'Update password'),
                      isPersian: s.isRtl,
                      onPressed: _submitting ? null : _submit,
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
