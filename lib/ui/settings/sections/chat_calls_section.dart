import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/call_diagnostics_service.dart';
import '../../../services/group_call_layout.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Chat & Calls section.
///
/// - Keyboard shortcuts are strictly hidden on mobile touchscreens.
/// - Zero static marketing copy or raw developer booleans.
class ChatCallsSettingsSection extends StatefulWidget {
  const ChatCallsSettingsSection({
    super.key,
    required this.controller,
    this.exportDiagnosticsOverride,
  });

  final AppController controller;
  final Future<CallDiagnosticsExportResult> Function()?
      exportDiagnosticsOverride;

  @override
  State<ChatCallsSettingsSection> createState() =>
      _ChatCallsSettingsSectionState();
}

class _ChatCallsSettingsSectionState extends State<ChatCallsSettingsSection> {
  bool _checkingTurn = false;
  String? _turnStatusText;
  SettingsIconTone _turnTone = SettingsIconTone.neutral;

  bool _checkingRtc = false;
  MatrixRtcDiscovery? _rtcResult;
  String? _rtcError;

  bool _exportingDiagnostics = false;
  String? _diagnosticsStatusText;
  SettingsIconTone _diagnosticsTone = SettingsIconTone.neutral;

  bool get _isDesktop =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);
  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  bool get _isMacOS => !kIsWeb && Platform.isMacOS;

  Future<void> _checkTurn() async {
    if (_checkingTurn) return;
    final s = widget.controller.strings;
    setState(() {
      _checkingTurn = true;
      _turnStatusText = null;
    });
    try {
      final info = await widget.controller.matrixService.fetchTurnServer();
      final count = info.uris.length;
      final hasTls = info.uris.any((u) => u.startsWith('turns:'));
      if (!mounted) return;
      setState(() {
        if (count == 0) {
          _turnTone = SettingsIconTone.warning;
          _turnStatusText = s.isRtl
              ? 'سرور رله (TURN) روی این سرور پیکربندی نشده است.'
              : 'No TURN relay endpoints returned by this server.';
        } else {
          _turnTone = SettingsIconTone.success;
          _turnStatusText = BriskDigits.localize(
            s.isRtl
                ? '$count آدرس فعال${hasTls ? ' (با رمزنگاری TLS)' : ''}'
                : '$count relay ${count == 1 ? 'endpoint' : 'endpoints'} available${hasTls ? ' (TLS)' : ''}',
            isPersian: s.isRtl,
          );
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _turnTone = SettingsIconTone.danger;
        _turnStatusText = s.isRtl
            ? 'بررسی سرور TURN ناموفق بود.'
            : 'Could not reach TURN relay service.';
      });
    } finally {
      if (mounted) setState(() => _checkingTurn = false);
    }
  }

  Future<void> _checkRtc() async {
    if (_checkingRtc) return;
    setState(() {
      _checkingRtc = true;
      _rtcError = null;
    });
    try {
      final res =
          await widget.controller.matrixService.checkMatrixRtcSupport();
      if (mounted) setState(() => _rtcResult = res);
    } catch (_) {
      if (mounted) {
        setState(
          () => _rtcError = widget.controller.strings.isRtl
              ? 'بررسی تماس گروهی ناموفق بود.'
              : 'Could not check group call support.',
        );
      }
    } finally {
      if (mounted) setState(() => _checkingRtc = false);
    }
  }

  Future<void> _exportCallDiagnostics() async {
    if (_exportingDiagnostics) return;
    final s = widget.controller.strings;
    setState(() {
      _exportingDiagnostics = true;
      _diagnosticsStatusText = null;
    });
    try {
      final result = widget.exportDiagnosticsOverride != null
          ? await widget.exportDiagnosticsOverride!()
          : await CallDiagnosticsService.exportToFile();
      if (!mounted) return;
      setState(() {
        if (result.cancelled) {
          _diagnosticsTone = SettingsIconTone.neutral;
          _diagnosticsStatusText = null;
        } else if (result.saved) {
          final fileName = result.path == null
              ? 'diagnostics.json'
              : result.path!.split(RegExp(r'[/\\]')).last;
          _diagnosticsTone = SettingsIconTone.success;
          _diagnosticsStatusText = s.isRtl
              ? 'فایل تشخیصی ذخیره شد: $fileName'
              : 'Saved diagnostics file: $fileName';
        } else {
          _diagnosticsTone = SettingsIconTone.danger;
          _diagnosticsStatusText = s.isRtl
              ? 'ذخیره فایل تشخیصی تماس ناموفق بود.'
              : 'Could not export call diagnostics.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _diagnosticsTone = SettingsIconTone.danger;
        _diagnosticsStatusText = s.isRtl
            ? 'ذخیره فایل تشخیصی تماس ناموفق بود.'
            : 'Could not export call diagnostics.';
      });
    } finally {
      if (mounted) setState(() => _exportingDiagnostics = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final colors = context.briskColors;
    final mod = _isMacOS ? '⌘' : 'Ctrl+';

    final sendHint = _isDesktop
        ? (_isMacOS
            ? (s.isRtl
                ? 'وقتی خاموش است، ارسال با ⌘+Enter انجام می‌شود.'
                : 'When off, press ⌘+Enter to send.')
            : (s.isRtl
                ? 'وقتی خاموش است، ارسال با Ctrl+Enter انجام می‌شود.'
                : 'When off, press Ctrl+Enter to send.'))
        : (s.isRtl
            ? 'برای رفتن به خط بعد از کلید بازگشت صفحه‌کلید استفاده کنید.'
            : 'Send messages with the keyboard return key.');

    final shortcuts = <(String, String)>[
      ('${mod}K', s.isRtl ? 'جستجوی سریع گفتگوها' : 'Quick chat search'),
      ('${mod}F', s.isRtl ? 'جستجو در گفتگوی فعلی' : 'Search in current chat'),
      ('${mod}N', s.isRtl ? 'شروع گفتگوی جدید' : 'Start new chat'),
      ('${mod}I', s.isRtl ? 'نمایش یا پنهان‌کردن اطلاعات' : 'Toggle room info'),
      ('$mod,', s.isRtl ? 'بازکردن تنظیمات' : 'Open Settings'),
      ('Esc', s.isRtl ? 'بستن جستجو یا پنجره' : 'Close dialog, search, or reply'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupHeading(
          title: s.isRtl ? 'رفتار پیام‌رسان' : 'Composer',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsSwitchRow(
              icon: LucideIcons.cornerDownLeft,
              title: s.sendOnEnterLabel,
              subtitle: sendHint,
              value: c.sendOnEnter,
              isPersian: s.isRtl,
              onChanged: c.setSendOnEnter,
            ),
            if (_isMobile) ...[
              const SettingsDivider(indent: 58),
              SettingsSwitchRow(
                icon: LucideIcons.qrCode,
                title: s.isRtl
                    ? 'تکان دادن گوشی برای باز کردن کد QR'
                    : 'Shake phone to open QR',
                subtitle: s.isRtl
                    ? 'در صفحه اصلی گفتگوها با تکان دادن گوشی، صفحه «کد QR من» و «اسکن» باز می‌شود.'
                    : 'Shake on the main Chats screen to open "My QR" and "Scan" quickly.',
                value: c.shakeToOpenQrEnabled,
                isPersian: s.isRtl,
                onChanged: (v) {
                  c.setShakeToOpenQrEnabled(v);
                },
              ),
            ],
          ],
        ),
        if (_isDesktop) ...[
          const SizedBox(height: 22),
          SettingsGroupHeading(
            title: s.isRtl ? 'میان‌برهای صفحه‌کلید' : 'Keyboard shortcuts',
            isPersian: s.isRtl,
          ),
          SettingsGroupCard(
            children: [
              for (var i = 0; i < shortcuts.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          shortcuts[i].$2,
                          style: BriskType.bodyCompact(
                            isPersian: s.isRtl,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface2,
                            borderRadius: BriskRadius.sm,
                            border: Border.all(color: colors.borderSubtle),
                          ),
                          child: Text(
                            shortcuts[i].$1,
                            style: BriskType.mono(color: colors.textSecondary)
                                .copyWith(fontSize: 11.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (i < shortcuts.length - 1)
                  const SettingsDivider(indent: 16, endIndent: 16),
              ],
            ],
          ),
        ],
        const SizedBox(height: 22),
        SettingsGroupHeading(
          title: s.isRtl ? 'اتصال تماس‌ها' : 'Call connectivity',
          isPersian: s.isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsActionRow(
              icon: LucideIcons.phoneCall,
              title: s.isRtl ? 'سرور رله تماس (TURN)' : 'Voice & video relay',
              subtitle: _turnStatusText ??
                  (s.isRtl
                      ? 'بررسی دسترسی به رله تماس بدون نمایش کلیدها'
                      : 'Check relay availability; credentials are never shown.'),
              tone: _turnTone,
              isPersian: s.isRtl,
              trailing: BriskButton(
                label: _checkingTurn
                    ? (s.isRtl ? 'در حال بررسی…' : 'Checking…')
                    : (s.isRtl ? 'بررسی' : 'Check'),
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: s.isRtl,
                onPressed: _checkingTurn ? null : _checkTurn,
              ),
            ),
            const SettingsDivider(indent: 58),
            SettingsActionRow(
              icon: LucideIcons.video,
              title: s.isRtl ? 'تماس گروهی' : 'Group calls',
              subtitle: _rtcError ??
                  (_rtcResult == null
                      ? (s.isRtl
                          ? 'بررسی پشتیبانی سرور از تماس گروهی'
                          : 'Check whether this server advertises group calls.')
                      : (_rtcResult!.supported
                          ? (s.isRtl
                              ? 'پشتیبانی می‌شود'
                              : 'Supported on this server')
                          : (s.isRtl
                              ? 'توسط این سرور اعلام نشده است'
                              : 'Not advertised by this server'))),
              tone: _rtcResult == null
                  ? (_rtcError != null
                      ? SettingsIconTone.danger
                      : SettingsIconTone.neutral)
                  : (_rtcResult!.supported
                      ? SettingsIconTone.success
                      : SettingsIconTone.warning),
              isPersian: s.isRtl,
              trailing: BriskButton(
                label: _checkingRtc
                    ? (s.isRtl ? 'در حال بررسی…' : 'Checking…')
                    : (s.isRtl ? 'بررسی' : 'Check'),
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: s.isRtl,
                onPressed: _checkingRtc ? null : _checkRtc,
              ),
            ),
            const SettingsDivider(indent: 58),
            SettingsActionRow(
              icon: LucideIcons.fileDown,
              title: s.isRtl ? 'خروجی گزارش تشخیصی تماس' : 'Call diagnostics',
              subtitle: _diagnosticsStatusText ??
                  (s.isRtl
                      ? 'ذخیره آمار صدا، کدک و اتصال در فایل؛ بدون متن پیام، توکن یا نشانی IP.'
                      : 'Export audio, codec, and connection metrics to a file. Excludes messages, tokens, and IP addresses.'),
              tone: _diagnosticsTone,
              isPersian: s.isRtl,
              trailing: BriskButton(
                key: const ValueKey('export-call-diagnostics-btn'),
                label: _exportingDiagnostics
                    ? (s.isRtl ? 'در حال ذخیره…' : 'Saving…')
                    : (s.isRtl ? 'خروجی فایل' : 'Export'),
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: s.isRtl,
                onPressed:
                    _exportingDiagnostics ? null : _exportCallDiagnostics,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
