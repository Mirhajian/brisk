import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../design/design_system.dart';

/// A single Matrix SAS (Short Authentication String) verification emoji.
@immutable
class SasEmojiItem {
  const SasEmojiItem({
    required this.symbol,
    required this.description,
    this.localizedDescription,
  });

  /// Unicode emoji glyph (e.g. `🐶`).
  final String symbol;

  /// Canonical English Matrix SAS description (e.g. `Dog`).
  final String description;

  /// Optional explicit localized label overriding built-in translations.
  final String? localizedDescription;

  /// Returns a localized label for [isPersian], falling back to [description].
  String labelFor({required bool isPersian}) {
    if (localizedDescription != null && localizedDescription!.trim().isNotEmpty) {
      return localizedDescription!.trim();
    }
    if (!isPersian) return description;
    return _persianSasLabels[description.trim().toLowerCase()] ?? description;
  }

  @override
  bool operator ==(Object other) =>
      other is SasEmojiItem &&
      other.symbol == symbol &&
      other.description == description &&
      other.localizedDescription == localizedDescription;

  @override
  int get hashCode => Object.hash(symbol, description, localizedDescription);
}

/// Persian translations for standard Matrix SAS emoji names.
const Map<String, String> _persianSasLabels = <String, String>{
  'dog': 'سگ',
  'cat': 'گربه',
  'lion': 'شیر',
  'horse': 'اسب',
  'unicorn': 'تک‌شاخ',
  'pig': 'خوک',
  'elephant': 'فیل',
  'rabbit': 'خرگوش',
  'panda': 'پاندا',
  'rooster': 'خروس',
  'penguin': 'پنگوئن',
  'turtle': 'لاک‌پشت',
  'fish': 'ماهی',
  'octopus': 'اختاپوس',
  'butterfly': 'پروانه',
  'flower': 'گل',
  'tree': 'درخت',
  'cactus': 'کاکتوس',
  'mushroom': 'قارچ',
  'globe': 'کره زمین',
  'moon': 'ماه',
  'cloud': 'ابر',
  'fire': 'آتش',
  'banana': 'موز',
  'apple': 'سیب',
  'strawberry': 'توت‌فرنگی',
  'corn': 'ذرت',
  'pizza': 'پیتزا',
  'cake': 'کیک',
  'heart': 'قلب',
  'smiley': 'لبخند',
  'robot': 'ربات',
  'hat': 'کلاه',
  'glasses': 'عینک',
  'spanner': 'آچار',
  'santa': 'بابانوئل',
  'thumbs up': 'تأیید',
  'umbrella': 'چتر',
  'hourglass': 'ساعت شنی',
  'clock': 'ساعت',
  'gift': 'هدیه',
  'light bulb': 'لامپ',
  'book': 'کتاب',
  'pencil': 'مداد',
  'paperclip': 'گیره کاغذ',
  'scissors': 'قیچی',
  'lock': 'قفل',
  'key': 'کلید',
  'hammer': 'چکش',
  'telephone': 'تلفن',
  'flag': 'پرچم',
  'train': 'قطار',
  'bicycle': 'دوچرخه',
  'aeroplane': 'هواپیما',
  'rocket': 'موشک',
  'trophy': 'جام',
  'ball': 'توپ',
  'guitar': 'گیتار',
  'trumpet': 'ترومپت',
  'bell': 'زنگ',
  'anchor': 'لنگر',
  'headphones': 'هدفون',
  'folder': 'پوشه',
  'pin': 'سنجاق',
};

/// Lifecycle phase of an interactive Matrix SAS emoji verification flow.
enum SasVerificationPhase {
  /// Incoming request from a peer waiting for local user acceptance.
  incoming,

  /// Initiating verification request with homeserver / peer.
  requesting,

  /// Request sent or accepted; waiting for peer to exchange keys & emit emojis.
  waitingForPeer,

  /// 7 SAS emojis are ready for side-by-side comparison.
  comparingEmojis,

  /// Local user confirmed match; waiting for peer confirmation.
  confirming,

  /// Both sides confirmed and device/user is now verified.
  verified,

  /// Verification cancelled or emojis did not match.
  cancelled,
}

/// Immutable state snapshot exchanged between [BriskSasVerificationDialog] and
/// the verification backend / controller callbacks.
@immutable
class SasVerificationSnapshot {
  const SasVerificationSnapshot({
    required this.flowId,
    required this.phase,
    this.emojis = const <SasEmojiItem>[],
    this.cancelReason,
  });

  final String flowId;
  final SasVerificationPhase phase;
  final List<SasEmojiItem> emojis;
  final String? cancelReason;

  bool get isTerminal =>
      phase == SasVerificationPhase.verified ||
      phase == SasVerificationPhase.cancelled;
}

/// Shows [BriskSasVerificationDialog] with Brisk's solid elevated surface
/// (zero `BackdropFilter`, EN/FA + RTL).
///
/// Returns `true` when verification succeeded, `false` when cancelled or
/// mismatched, or `null` if dismissed early.
Future<bool?> showSasVerificationDialog(
  BuildContext context, {
  required String peerUserId,
  String? peerDisplayName,
  String? peerDeviceId,
  bool isIncoming = false,
  String? initialFlowId,
  Future<SasVerificationSnapshot> Function()? onStart,
  Future<SasVerificationSnapshot?> Function(String flowId)? onPollState,
  Future<SasVerificationSnapshot> Function(String flowId)? onAccept,
  Future<SasVerificationSnapshot> Function(String flowId)? onConfirm,
  Future<void> Function(String flowId, {required bool mismatch})? onCancel,
  Duration pollInterval = const Duration(milliseconds: 800),
  bool isPersian = false,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: context.briskColors.scrim,
    builder: (_) => BriskSasVerificationDialog(
      peerUserId: peerUserId,
      peerDisplayName: peerDisplayName,
      peerDeviceId: peerDeviceId,
      isIncoming: isIncoming,
      initialFlowId: initialFlowId,
      onStart: onStart,
      onPollState: onPollState,
      onAccept: onAccept,
      onConfirm: onConfirm,
      onCancel: onCancel,
      pollInterval: pollInterval,
      isPersian: isPersian,
    ),
  );
}

/// Interactive multi-step Matrix SAS emoji verification dialog.
///
/// Supports both outgoing (`requesting → waitingForPeer → comparingEmojis →
/// confirming → verified/cancelled`) and incoming (`incoming → accept →
/// comparingEmojis → verified/cancelled`) flows with clean callback hooks so it
/// compiles standalone and wires directly into `AppController`.
class BriskSasVerificationDialog extends StatefulWidget {
  const BriskSasVerificationDialog({
    super.key,
    required this.peerUserId,
    this.peerDisplayName,
    this.peerDeviceId,
    this.isIncoming = false,
    this.initialFlowId,
    this.onStart,
    this.onPollState,
    this.onAccept,
    this.onConfirm,
    this.onCancel,
    this.pollInterval = const Duration(milliseconds: 800),
    this.isPersian = false,
  });

  final String peerUserId;
  final String? peerDisplayName;
  final String? peerDeviceId;
  final bool isIncoming;
  final String? initialFlowId;
  final Future<SasVerificationSnapshot> Function()? onStart;
  final Future<SasVerificationSnapshot?> Function(String flowId)? onPollState;
  final Future<SasVerificationSnapshot> Function(String flowId)? onAccept;
  final Future<SasVerificationSnapshot> Function(String flowId)? onConfirm;
  final Future<void> Function(String flowId, {required bool mismatch})? onCancel;
  final Duration pollInterval;
  final bool isPersian;

  @override
  State<BriskSasVerificationDialog> createState() =>
      _BriskSasVerificationDialogState();
}

class _BriskSasVerificationDialogState
    extends State<BriskSasVerificationDialog> {
  late SasVerificationSnapshot _snapshot;
  Timer? _pollTimer;
  bool _busy = false;
  bool _pollingInFlight = false;

  @override
  void initState() {
    super.initState();
    _snapshot = SasVerificationSnapshot(
      flowId: widget.initialFlowId ?? '',
      phase: widget.isIncoming
          ? SasVerificationPhase.incoming
          : SasVerificationPhase.requesting,
    );

    if (!widget.isIncoming) {
      unawaited(_startOutgoing());
    }
  }

  @override
  void dispose() {
    _stopPolling();
    super.dispose();
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _syncPolling() {
    final shouldPoll = widget.onPollState != null &&
        _snapshot.flowId.isNotEmpty &&
        (_snapshot.phase == SasVerificationPhase.waitingForPeer ||
            _snapshot.phase == SasVerificationPhase.confirming);

    if (!shouldPoll) {
      _stopPolling();
      return;
    }

    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(widget.pollInterval, (_) {
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    if (!mounted || _pollingInFlight) return;
    final poll = widget.onPollState;
    if (poll == null || _snapshot.flowId.isEmpty) return;

    _pollingInFlight = true;
    try {
      final next = await poll(_snapshot.flowId);
      if (!mounted || next == null) return;
      _applySnapshot(next);
    } catch (_) {
      // Ignore transient poll errors; next tick will retry.
    } finally {
      _pollingInFlight = false;
    }
  }

  void _applySnapshot(SasVerificationSnapshot next) {
    if (!mounted) return;
    setState(() {
      _snapshot = next;
    });
    _syncPolling();
  }

  Future<void> _startOutgoing() async {
    final starter = widget.onStart;
    if (starter == null) return;
    setState(() {
      _busy = true;
      _snapshot = SasVerificationSnapshot(
        flowId: _snapshot.flowId,
        phase: SasVerificationPhase.requesting,
      );
    });
    try {
      final next = await starter();
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(
        SasVerificationSnapshot(
          flowId: _snapshot.flowId,
          phase: SasVerificationPhase.cancelled,
          cancelReason: widget.isPersian
              ? 'شروع فرآیند تأیید با خطا مواجه شد.'
              : 'Could not start verification request.',
        ),
      );
    }
  }

  Future<void> _acceptIncoming() async {
    if (_busy) return;
    final accept = widget.onAccept;
    if (accept == null) return;
    setState(() => _busy = true);
    try {
      final next = await accept(_snapshot.flowId);
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(
        SasVerificationSnapshot(
          flowId: _snapshot.flowId,
          phase: SasVerificationPhase.cancelled,
          cancelReason: widget.isPersian
              ? 'پذیرش درخواست تأیید ناموفق بود.'
              : 'Could not accept verification request.',
        ),
      );
    }
  }

  Future<void> _confirmMatch() async {
    if (_busy) return;
    final confirm = widget.onConfirm;
    if (confirm == null) {
      _applySnapshot(
        SasVerificationSnapshot(
          flowId: _snapshot.flowId,
          phase: SasVerificationPhase.verified,
          emojis: _snapshot.emojis,
        ),
      );
      return;
    }

    setState(() {
      _busy = true;
      _snapshot = SasVerificationSnapshot(
        flowId: _snapshot.flowId,
        phase: SasVerificationPhase.confirming,
        emojis: _snapshot.emojis,
      );
    });
    try {
      final next = await confirm(_snapshot.flowId);
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _applySnapshot(
        SasVerificationSnapshot(
          flowId: _snapshot.flowId,
          phase: SasVerificationPhase.cancelled,
          cancelReason: widget.isPersian
              ? 'تأیید مطابقت ایموجی‌ها ناموفق بود.'
              : 'Failed to confirm emoji match.',
        ),
      );
    }
  }

  Future<void> _cancelFlow({required bool mismatch}) async {
    if (_busy) return;
    _stopPolling();
    setState(() => _busy = true);
    try {
      final cancel = widget.onCancel;
      if (cancel != null) {
        await cancel(_snapshot.flowId, mismatch: mismatch);
      }
    } catch (_) {
      // Still transition locally to cancelled state.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _applySnapshot(
      SasVerificationSnapshot(
        flowId: _snapshot.flowId,
        phase: SasVerificationPhase.cancelled,
        cancelReason: mismatch
            ? (widget.isPersian
                ? 'ایموجی‌ها مطابقت نداشتند؛ تأیید لغو شد.'
                : 'Emojis did not match; verification was cancelled.')
            : (widget.isPersian
                ? 'درخواست تأیید لغو شد.'
                : 'Verification was cancelled.'),
      ),
    );
  }

  String get _peerLabel {
    final name = widget.peerDisplayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return widget.peerUserId;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            if (_snapshot.phase == SasVerificationPhase.verified) {
              Navigator.of(context).pop(true);
            } else if (_snapshot.phase == SasVerificationPhase.cancelled) {
              Navigator.of(context).pop(false);
            } else {
              unawaited(_cancelFlow(mismatch: false));
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(BriskSpacing.sp16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeader(c, fa),
                        const SizedBox(height: BriskSpacing.sp16),
                        _buildBody(c, fa),
                        const SizedBox(height: BriskSpacing.sp20),
                        _buildActions(c, fa),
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

  Widget _buildHeader(BriskColors c, bool fa) {
    final (IconData icon, Color iconColor, Color bg, Color border) =
        switch (_snapshot.phase) {
      SasVerificationPhase.verified => (
          LucideIcons.shieldCheck,
          c.statusOnline,
          c.glacierSubtle,
          c.borderSelected,
        ),
      SasVerificationPhase.cancelled => (
          LucideIcons.shieldX,
          c.statusDanger,
          c.statusDangerSubtle,
          c.statusDangerBorder,
        ),
      _ => (
          LucideIcons.lock,
          c.brandText,
          c.brandSubtle,
          c.borderSelected,
        ),
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BriskRadius.sm,
            border: Border.all(color: border),
          ),
          child: Icon(icon, size: 19, color: iconColor),
        ),
        const SizedBox(width: BriskSpacing.sp12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fa ? 'تأیید هویت با ایموجی (SAS)' : 'Verify with emojis',
                style: BriskType.sectionTitle(
                  isPersian: fa,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: BriskSpacing.sp2),
              Text(
                widget.peerDeviceId != null &&
                        widget.peerDeviceId!.trim().isNotEmpty
                    ? '$_peerLabel · ${widget.peerDeviceId!.trim()}'
                    : _peerLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BriskType.caption(
                  isPersian: fa,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBody(BriskColors c, bool fa) {
    switch (_snapshot.phase) {
      case SasVerificationPhase.incoming:
        return Text(
          fa
              ? '$_peerLabel درخواست تأیید رمزنگاری سرتاسری ارسال کرده است. برای مقایسه ۷ ایموجی، درخواست را بپذیرید.'
              : '$_peerLabel wants to verify end-to-end encryption with you. Accept to compare 7 emojis.',
          style: BriskType.bodyCompact(isPersian: fa, color: c.textSecondary),
        );

      case SasVerificationPhase.requesting:
        return _StatusProgressBox(
          message: fa
              ? 'در حال ارسال درخواست تأیید به $_peerLabel…'
              : 'Requesting verification with $_peerLabel…',
          isPersian: fa,
        );

      case SasVerificationPhase.waitingForPeer:
        return _StatusProgressBox(
          message: fa
              ? 'در انتظار پذیرش درخواست از سوی $_peerLabel…'
              : 'Waiting for $_peerLabel to accept verification…',
          isPersian: fa,
        );

      case SasVerificationPhase.comparingEmojis:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              fa
                  ? 'بررسی کنید که این ۷ ایموجی دقیقاً به همین ترتیب روی دستگاه $_peerLabel نمایش داده شوند:'
                  : 'Confirm that these 7 emojis appear in the exact same order on $_peerLabel’s screen:',
              style: BriskType.bodyCompact(
                isPersian: fa,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: BriskSpacing.sp16),
            _SasEmojiGrid(
              emojis: _snapshot.emojis,
              isPersian: fa,
            ),
          ],
        );

      case SasVerificationPhase.confirming:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_snapshot.emojis.isNotEmpty) ...[
              _SasEmojiGrid(
                emojis: _snapshot.emojis,
                isPersian: fa,
              ),
              const SizedBox(height: BriskSpacing.sp12),
            ],
            _StatusProgressBox(
              message: fa
                  ? 'تأیید شما ثبت شد؛ در انتظار تأیید دستگاه مقابل…'
                  : 'Confirmed on your side; waiting for peer confirmation…',
              isPersian: fa,
            ),
          ],
        );

      case SasVerificationPhase.verified:
        return Container(
          padding: const EdgeInsets.all(BriskSpacing.sp12),
          decoration: BoxDecoration(
            color: c.glacierSubtle,
            borderRadius: BriskRadius.md,
            border: Border.all(color: c.borderSelected),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.shieldCheck, size: 20, color: c.statusOnline),
              const SizedBox(width: BriskSpacing.sp12),
              Expanded(
                child: Text(
                  fa
                      ? 'هویت $_peerLabel با موفقیت تأیید شد. پیام‌های رمزنگاری‌شده شما اکنون مورد اعتماد هستند.'
                      : '$_peerLabel is now verified. Encrypted messages with this device are trusted.',
                  style: BriskType.bodyCompact(
                    isPersian: fa,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );

      case SasVerificationPhase.cancelled:
        return Container(
          padding: const EdgeInsets.all(BriskSpacing.sp12),
          decoration: BoxDecoration(
            color: c.statusDangerSubtle,
            borderRadius: BriskRadius.md,
            border: Border.all(color: c.statusDangerBorder),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.shieldX,
                size: 20,
                color: c.statusDangerText,
              ),
              const SizedBox(width: BriskSpacing.sp12),
              Expanded(
                child: Text(
                  _snapshot.cancelReason ??
                      (fa
                          ? 'فرآیند تأیید لغو شد.'
                          : 'Verification was cancelled.'),
                  style: BriskType.bodyCompact(
                    isPersian: fa,
                    color: c.statusDangerText,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildActions(BriskColors c, bool fa) {
    switch (_snapshot.phase) {
      case SasVerificationPhase.incoming:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            BriskButton(
              label: fa ? 'رد درخواست' : 'Decline',
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: fa,
              onPressed: _busy ? null : () => _cancelFlow(mismatch: false),
            ),
            BriskButton(
              label: fa ? 'پذیرش' : 'Accept',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: fa,
              onPressed: _busy ? null : _acceptIncoming,
            ),
          ],
        );

      case SasVerificationPhase.requesting:
      case SasVerificationPhase.waitingForPeer:
      case SasVerificationPhase.confirming:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            BriskButton(
              label: fa ? 'لغو' : 'Cancel',
              variant: BriskButtonVariant.secondary,
              compact: true,
              isPersian: fa,
              onPressed: _busy ? null : () => _cancelFlow(mismatch: false),
            ),
          ],
        );

      case SasVerificationPhase.comparingEmojis:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            BriskButton(
              label: fa ? 'مطابقت ندارند' : "They don't match",
              variant: BriskButtonVariant.destructive,
              compact: true,
              isPersian: fa,
              onPressed: _busy ? null : () => _cancelFlow(mismatch: true),
            ),
            BriskButton(
              label: fa ? 'مطابقت دارند' : 'They match',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: fa,
              leadingIcon: LucideIcons.check,
              onPressed: _busy ? null : _confirmMatch,
            ),
          ],
        );

      case SasVerificationPhase.verified:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            BriskButton(
              label: fa ? 'تأیید و بستن' : 'Done',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: fa,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        );

      case SasVerificationPhase.cancelled:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: BriskSpacing.sp8,
          runSpacing: BriskSpacing.sp8,
          children: [
            if (!widget.isIncoming && widget.onStart != null)
              BriskButton(
                label: fa ? 'تلاش مجدد' : 'Try again',
                leadingIcon: LucideIcons.refreshCw,
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: fa,
                onPressed: _busy ? null : _startOutgoing,
              ),
            BriskButton(
              label: fa ? 'بستن' : 'Close',
              variant: BriskButtonVariant.primary,
              compact: true,
              isPersian: fa,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        );
    }
  }
}

class _StatusProgressBox extends StatelessWidget {
  const _StatusProgressBox({
    required this.message,
    required this.isPersian,
  });

  final String message;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Container(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: c.brandPrimary,
            ),
          ),
          const SizedBox(width: BriskSpacing.sp12),
          Expanded(
            child: Text(
              message,
              style: BriskType.bodyCompact(
                isPersian: isPersian,
                color: c.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean 2-row grid displaying the 7 Matrix SAS emojis (4 on row 1, 3 on row 2).
class _SasEmojiGrid extends StatelessWidget {
  const _SasEmojiGrid({
    required this.emojis,
    required this.isPersian,
  });

  final List<SasEmojiItem> emojis;
  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final firstRow = emojis.take(4).toList(growable: false);
    final secondRow = emojis.skip(4).take(3).toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildRow(context, firstRow),
        if (secondRow.isNotEmpty) ...[
          const SizedBox(height: BriskSpacing.sp8),
          _buildRow(context, secondRow),
        ],
      ],
    );
  }

  Widget _buildRow(BuildContext context, List<SasEmojiItem> items) {
    final c = context.briskColors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: BriskSpacing.sp8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp4,
                vertical: BriskSpacing.sp8,
              ),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BriskRadius.md,
                border: Border.all(color: c.borderSubtle),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    items[i].symbol,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 26,
                      fontFamilyFallback: BriskType.emojiFallback,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: BriskSpacing.sp4),
                  Text(
                    items[i].labelFor(isPersian: isPersian),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: c.textPrimary,
                    ),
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
