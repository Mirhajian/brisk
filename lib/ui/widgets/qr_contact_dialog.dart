import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr/qr.dart';

import '../../services/models.dart';
import '../../services/qr_contact_service.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';

/// Crisp custom-painted QR code widget using `package:qr` with guaranteed
/// high-contrast white quiet zone for reliable scanning in light & dark themes.
class BriskQrCodeView extends StatelessWidget {
  const BriskQrCodeView({
    super.key,
    required this.data,
    this.size = 216,
    this.foregroundColor = const Color(0xFF0F172A),
    this.backgroundColor = Colors.white,
  });

  final String data;
  final double size;
  final Color foregroundColor;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final qrImage = QrImage(qrCode);

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BriskRadius.lg,
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: CustomPaint(
        painter: _BriskQrPainter(
          qrImage: qrImage,
          foregroundColor: foregroundColor,
        ),
      ),
    );
  }
}

class _BriskQrPainter extends CustomPainter {
  const _BriskQrPainter({
    required this.qrImage,
    required this.foregroundColor,
  });

  final QrImage qrImage;
  final Color foregroundColor;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final side = size.shortestSide;
    final moduleSize = side / count;
    final offsetX = (size.width - side) / 2;
    final offsetY = (size.height - side) / 2;
    final paint = Paint()
      ..color = foregroundColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qrImage.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(
              offsetX + x * moduleSize,
              offsetY + y * moduleSize,
              moduleSize + 0.25,
              moduleSize + 0.25,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BriskQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage ||
      oldDelegate.foregroundColor != foregroundColor;
}

/// Opens the "My QR" and "Scan" contact flow to start a private chat.
///
/// - Never includes keys, tokens, or sign-in data in the QR code.
/// - Always asks the user to confirm before creating or opening a direct chat.
/// - Uses a bottom sheet on narrow/mobile screens and a centered dialog on desktop.
Future<void> showQrContactDialog(
  BuildContext context,
  AppController controller, {
  int initialTab = 0,
  ValueChanged<String>? onChatOpened,
  bool? enableLiveCameraOverride,
}) async {
  final isCompact = MediaQuery.sizeOf(context).width < 600;
  if (isCompact) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _QrContactSheetBody(
          controller: controller,
          initialTab: initialTab,
          isBottomSheet: true,
          onChatOpened: onChatOpened,
          enableLiveCameraOverride: enableLiveCameraOverride,
        ),
      ),
    );
  } else {
    await showDialog<void>(
      context: context,
      barrierColor: context.briskColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640),
          child: _QrContactSheetBody(
            controller: controller,
            initialTab: initialTab,
            isBottomSheet: false,
            onChatOpened: onChatOpened,
            enableLiveCameraOverride: enableLiveCameraOverride,
          ),
        ),
      ),
    );
  }
}

class _QrContactSheetBody extends StatefulWidget {
  const _QrContactSheetBody({
    required this.controller,
    required this.initialTab,
    required this.isBottomSheet,
    this.onChatOpened,
    this.enableLiveCameraOverride,
  });

  final AppController controller;
  final int initialTab;
  final bool isBottomSheet;
  final ValueChanged<String>? onChatOpened;
  final bool? enableLiveCameraOverride;

  @override
  State<_QrContactSheetBody> createState() => _QrContactSheetBodyState();
}

class _QrContactSheetBodyState extends State<_QrContactSheetBody> {
  late int _tabIndex; // 0 = My QR, 1 = Scan
  final TextEditingController _manualCtrl = TextEditingController();
  MobileScannerController? _scannerController;

  String? _pendingUserId;
  UserProfileLookup? _pendingProfile;
  bool _loadingProfile = false;
  bool _startingChat = false;
  bool _decodingImage = false;
  bool _torchOn = false;
  String? _scanError;
  String? _copyFeedback;
  Timer? _copyTimer;

  bool get _supportsLiveCamera {
    final override = widget.enableLiveCameraOverride;
    if (override != null) return override;
    if (kIsWeb) return false;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    return Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  }

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 1);
    if (_tabIndex == 1 && _supportsLiveCamera) {
      _ensureScannerController();
    }
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    _manualCtrl.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  void _ensureScannerController() {
    if (_scannerController != null || !_supportsLiveCamera) return;
    _scannerController = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.noDuplicates,
      autoStart: true,
    );
  }

  void _selectTab(int next) {
    if (_tabIndex == next) return;
    setState(() {
      _tabIndex = next;
      _scanError = null;
      if (next == 1 && _supportsLiveCamera) {
        _ensureScannerController();
      }
    });
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _copyTimer?.cancel();
    if (!mounted) return;
    setState(() => _copyFeedback = label);
    _copyTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copyFeedback = null);
    });
  }

  void _handleRawScan(String raw) {
    if (_pendingUserId != null || _startingChat) return;
    final c = widget.controller;
    final isRtl = c.strings.isRtl;
    final parsed = QrContactService.parsePayload(
      raw,
      currentUserId: c.session?.userId,
    );

    switch (parsed.status) {
      case QrContactParseStatus.validUser:
        final userId = parsed.userId!;
        setState(() {
          _pendingUserId = userId;
          _pendingProfile = null;
          _loadingProfile = true;
          _scanError = null;
        });
        unawaited(_scannerController?.stop().catchError((_) {}));
        unawaited(_resolveProfile(userId));
        return;

      case QrContactParseStatus.selfUser:
        setState(() {
          _scanError = isRtl
              ? 'این کد QR متعلق به حساب خودتان است.'
              : 'That is your own QR code.';
        });
        return;

      case QrContactParseStatus.rejectedSecretOrLoginQr:
        setState(() {
          _scanError = isRtl
              ? 'این کد مربوط به ورود یا کلید بازیابی است، نه کد مخاطب.'
              : 'This looks like a sign-in or recovery code, not a contact QR.';
        });
        return;

      case QrContactParseStatus.notAUserLink:
        setState(() {
          _scanError = isRtl
              ? 'این کد مربوط به گروه یا پیام است. لطفاً کد QR یک کاربر را اسکن کنید.'
              : 'That QR points to a room or message. Scan a user contact QR instead.';
        });
        return;

      case QrContactParseStatus.invalid:
        setState(() {
          _scanError = isRtl
              ? 'کد QR معتبر ماتریکس پیدا نشد (مثال: @user:server).'
              : 'Not a valid Matrix contact QR or link (expected @user:server).';
        });
        return;
    }
  }

  Future<void> _resolveProfile(String userId) async {
    try {
      final profile =
          await widget.controller.matrixService.getUserProfile(userId);
      if (!mounted || _pendingUserId != userId) return;
      setState(() {
        _pendingProfile = profile;
        _loadingProfile = false;
      });
    } catch (_) {
      if (!mounted || _pendingUserId != userId) return;
      setState(() => _loadingProfile = false);
    }
  }

  void _cancelConfirmation() {
    setState(() {
      _pendingUserId = null;
      _pendingProfile = null;
      _loadingProfile = false;
      _scanError = null;
    });
    if (_tabIndex == 1 && _supportsLiveCamera) {
      unawaited(_scannerController?.start().catchError((_) {}));
    }
  }

  RoomSummary? _findExistingDirectRoom(String userId) {
    final target = userId.trim().toLowerCase();
    for (final room in widget.controller.allRooms) {
      if (!room.isDirect || room.isInvite) continue;
      if ((room.directPeerUserId ?? '').trim().toLowerCase() == target) {
        return room;
      }
    }
    return null;
  }

  Future<void> _confirmStartPrivateChat() async {
    final userId = _pendingUserId;
    if (userId == null || _startingChat) return;
    final c = widget.controller;
    final isRtl = c.strings.isRtl;
    setState(() {
      _startingChat = true;
      _scanError = null;
    });
    try {
      final existing = _findExistingDirectRoom(userId);
      final roomId = existing?.id ?? await c.matrixService.createDm(userId);
      await c.selectRoom(roomId);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onChatOpened?.call(roomId);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _startingChat = false;
        _scanError = isRtl
            ? 'امکان شروع گفتگوی خصوصی با این کاربر وجود نداشت.'
            : 'Could not start a private chat with this user.';
      });
    }
  }

  Future<void> _scanFromImageFile() async {
    if (_decodingImage) return;
    final isRtl = widget.controller.strings.isRtl;
    setState(() {
      _decodingImage = true;
      _scanError = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Images',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      final raw = QrContactService.decodeQrFromImageBytes(bytes);
      if (!mounted) return;
      if (raw == null || raw.isEmpty) {
        setState(() {
          _scanError = isRtl
              ? 'هیچ کد QR خوانایی در تصویر انتخاب‌شده یافت نشد.'
              : 'No readable QR code was found in that image.';
        });
      } else {
        _handleRawScan(raw);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _scanError = isRtl
            ? 'خواندن تصویر ناموفق بود.'
            : 'Could not read the selected image.';
      });
    } finally {
      if (mounted) setState(() => _decodingImage = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final colors = context.briskColors;
    final userId = c.session?.userId ?? '';
    final displayName = (c.myProfile?.displayName?.trim().isNotEmpty ?? false)
        ? c.myProfile!.displayName!.trim()
        : (userId.startsWith('@')
            ? userId.substring(1).split(':').first
            : 'Brisk');
    final avatarUrl = c.myProfile?.avatarUrl;
    String? qrLink;
    if (QrContactService.isValidMatrixUserId(userId)) {
      qrLink = QrContactService.buildMatrixToContactLink(userId);
    }

    return Directionality(
      textDirection: s.direction,
      child: Container(
        decoration: BoxDecoration(
          color: colors.elevated,
          borderRadius: widget.isBottomSheet
              ? const BorderRadius.vertical(top: Radius.circular(20))
              : BriskRadius.lg,
          border: Border.all(color: colors.borderSubtle),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.isBottomSheet) ...[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: colors.borderStrong,
                      borderRadius: BriskRadius.full,
                    ),
                  ),
                ),
              ],
              Row(
                children: [
                  Icon(
                    LucideIcons.qrCode,
                    size: 20,
                    color: colors.brandPrimary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isRtl ? 'کد QR مخاطب' : 'Contact QR',
                      style: BriskType.sectionTitle(
                        isPersian: isRtl,
                        color: colors.textPrimary,
                      ).copyWith(fontSize: 17),
                    ),
                  ),
                  BriskIconButton(
                    tooltip: isRtl ? 'بستن' : 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(LucideIcons.x, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Two-tab segmented switcher: My QR | Scan
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: colors.surface2,
                  borderRadius: BriskRadius.md,
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _QrTabPill(
                        label: isRtl ? 'کد QR من' : 'My QR',
                        icon: LucideIcons.qrCode,
                        selected: _tabIndex == 0,
                        isPersian: isRtl,
                        onTap: () => _selectTab(0),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _QrTabPill(
                        label: isRtl ? 'اسکن' : 'Scan',
                        icon: LucideIcons.scanLine,
                        selected: _tabIndex == 1,
                        isPersian: isRtl,
                        onTap: () => _selectTab(1),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (_tabIndex == 0)
                _buildMyQrTab(
                  colors: colors,
                  isRtl: isRtl,
                  displayName: displayName,
                  userId: userId,
                  avatarUrl: avatarUrl,
                  qrLink: qrLink,
                )
              else if (_pendingUserId != null)
                _buildConfirmChatStep(
                  colors: colors,
                  isRtl: isRtl,
                  targetUserId: _pendingUserId!,
                )
              else
                _buildScanTab(colors: colors, isRtl: isRtl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMyQrTab({
    required BriskColors colors,
    required bool isRtl,
    required String displayName,
    required String userId,
    required String? avatarUrl,
    required String? qrLink,
  }) {
    final c = widget.controller;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BriskAvatar(
              initials: BriskAvatarHelper.initialsFor(displayName),
              color: BriskAvatarHelper.toneFor(
                userId.isNotEmpty ? userId : displayName,
                colors,
              ),
              size: 40,
              fontSize: 15,
              imageBytes: c.cachedAvatarBytes(avatarUrl),
              imageKey: avatarUrl,
              imageLoader: avatarUrl != null
                  ? () => c.getAvatarBytes(avatarUrl)
                  : null,
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.body(
                      isPersian: isRtl,
                      color: colors.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    userId,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BriskType.caption(
                      isPersian: false,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (qrLink != null)
          BriskQrCodeView(data: qrLink, size: 216)
        else
          Container(
            width: 216,
            height: 216,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surface2,
              borderRadius: BriskRadius.lg,
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Text(
              isRtl ? 'شناسه ماتریکس در دسترس نیست' : 'Matrix ID unavailable',
              style: BriskType.caption(
                isPersian: isRtl,
                color: colors.textSecondary,
              ),
            ),
          ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: colors.surface2,
            borderRadius: BriskRadius.md,
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.shieldCheck,
                size: 16,
                color: colors.brandPrimary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isRtl
                      ? 'فقط شناسه ماتریکس شما را دارد — هیچ کلید یا توکنی داخل کد QR نیست.'
                      : 'Contains only your public Matrix ID — never keys or sign-in tokens.',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_copyFeedback != null) ...[
          const SizedBox(height: 10),
          Text(
            _copyFeedback!,
            style: BriskType.caption(
              isPersian: isRtl,
              color: colors.statusOnline,
              weight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: BriskButton(
                label: isRtl ? 'کپی شناسه' : 'Copy Matrix ID',
                leadingIcon: LucideIcons.copy,
                variant: BriskButtonVariant.secondary,
                isPersian: isRtl,
                onPressed: userId.isEmpty
                    ? null
                    : () => _copyText(
                          userId,
                          isRtl ? 'شناسه ماتریکس کپی شد' : 'Matrix ID copied',
                        ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: BriskButton(
                label: isRtl ? 'کپی لینک' : 'Copy link',
                leadingIcon: LucideIcons.link,
                variant: BriskButtonVariant.primary,
                isPersian: isRtl,
                onPressed: qrLink == null
                    ? null
                    : () => _copyText(
                          qrLink,
                          isRtl ? 'لینک matrix.to کپی شد' : 'matrix.to link copied',
                        ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildScanTab({
    required BriskColors colors,
    required bool isRtl,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_supportsLiveCamera && _scannerController != null) ...[
          ClipRRect(
            borderRadius: BriskRadius.lg,
            child: Container(
              height: 248,
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    controller: _scannerController,
                    onDetect: (capture) {
                      for (final barcode in capture.barcodes) {
                        final raw = barcode.rawValue;
                        if (raw != null && raw.trim().isNotEmpty) {
                          _handleRawScan(raw);
                          break;
                        }
                      }
                    },
                    errorBuilder: (context, error) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              LucideIcons.cameraOff,
                              size: 28,
                              color: Colors.white70,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              isRtl
                                  ? 'دسترسی به دوربین برقرار نشد. می‌توانید از تصویر یا لینک استفاده کنید.'
                                  : 'Camera unavailable. You can scan from an image or paste a link below.',
                              textAlign: TextAlign.center,
                              style: BriskType.caption(
                                isPersian: isRtl,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        width: 176,
                        height: 176,
                        decoration: BoxDecoration(
                          borderRadius: BriskRadius.md,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.9),
                            width: 2.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    end: 10,
                    bottom: 10,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
                          _CameraOverlayButton(
                            icon: _torchOn
                                ? LucideIcons.flashlightOff
                                : LucideIcons.flashlight,
                            tooltip: isRtl ? 'چراغ قوه' : 'Toggle flash',
                            onTap: () async {
                              try {
                                await _scannerController?.toggleTorch();
                                if (mounted) {
                                  setState(() => _torchOn = !_torchOn);
                                }
                              } catch (_) {}
                            },
                          ),
                        const SizedBox(width: 8),
                        _CameraOverlayButton(
                          icon: LucideIcons.switchCamera,
                          tooltip: isRtl ? 'تغییر دوربین' : 'Switch camera',
                          onTap: () {
                            unawaited(
                              _scannerController?.switchCamera().catchError((_) {}),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surface2,
              borderRadius: BriskRadius.md,
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Row(
              children: [
                Icon(
                  LucideIcons.image,
                  size: 18,
                  color: colors.brandPrimary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isRtl
                        ? 'یک تصویر کد QR انتخاب کنید یا لینک matrix.to / شناسه ماتریکس را وارد کنید.'
                        : 'Pick a QR code image or paste a matrix.to link / Matrix ID below.',
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        BriskButton(
          label: _decodingImage
              ? (isRtl ? 'در حال خواندن تصویر...' : 'Reading image…')
              : (isRtl ? 'اسکن از تصویر' : 'Scan from image'),
          leadingIcon: LucideIcons.imageUp,
          variant: BriskButtonVariant.secondary,
          isPersian: isRtl,
          onPressed: _decodingImage ? null : _scanFromImageFile,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _manualCtrl,
                textDirection: TextDirection.ltr,
                style: BriskType.bodyCompact(
                  isPersian: false,
                  color: colors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: '@user:server  or  https://matrix.to/#/@user:server',
                  hintStyle: BriskType.caption(
                    isPersian: false,
                    color: colors.textMuted,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: colors.surface2,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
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
                onSubmitted: _handleRawScan,
              ),
            ),
            const SizedBox(width: 8),
            BriskButton(
              label: isRtl ? 'بررسی' : 'Check',
              compact: true,
              isPersian: isRtl,
              onPressed: () => _handleRawScan(_manualCtrl.text),
            ),
          ],
        ),
        if (_scanError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: colors.statusDangerSubtle,
              borderRadius: BriskRadius.md,
              border: Border.all(color: colors.statusDangerBorder),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.circleAlert, size: 16, color: colors.statusDanger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _scanError!,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: colors.statusDangerText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildConfirmChatStep({
    required BriskColors colors,
    required bool isRtl,
    required String targetUserId,
  }) {
    final c = widget.controller;
    final existing = _findExistingDirectRoom(targetUserId);
    final profileName = _pendingProfile?.displayName?.trim();
    final fallbackName = targetUserId.startsWith('@')
        ? targetUserId.substring(1).split(':').first
        : targetUserId;
    final resolvedName =
        (profileName != null && profileName.isNotEmpty) ? profileName : fallbackName;
    final avatarUrl = _pendingProfile?.avatarUrl;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surface2,
            borderRadius: BriskRadius.lg,
            border: Border.all(color: colors.borderSubtle),
          ),
          child: Column(
            children: [
              BriskAvatar(
                initials: BriskAvatarHelper.initialsFor(resolvedName),
                color: BriskAvatarHelper.toneFor(targetUserId, colors),
                size: 56,
                fontSize: 20,
                imageBytes: c.cachedAvatarBytes(avatarUrl),
                imageKey: avatarUrl,
                imageLoader: avatarUrl != null
                    ? () => c.getAvatarBytes(avatarUrl)
                    : null,
              ),
              const SizedBox(height: 12),
              Text(
                resolvedName,
                textAlign: TextAlign.center,
                style: BriskType.sectionTitle(
                  isPersian: isRtl,
                  color: colors.textPrimary,
                ).copyWith(fontSize: 16),
              ),
              const SizedBox(height: 4),
              SelectableText(
                targetUserId,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.center,
                style: BriskType.caption(
                  isPersian: false,
                  color: colors.textSecondary,
                ),
              ),
              if (_loadingProfile) ...[
                const SizedBox(height: 8),
                Text(
                  isRtl ? 'در حال بررسی پروفایل...' : 'Checking profile…',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          existing != null
              ? (isRtl
                  ? 'شما از قبل یک گفتگوی خصوصی با این کاربر دارید. آیا می‌خواهید آن را باز کنید؟'
                  : 'You already have a private chat with this person. Open it now?')
              : (isRtl
                  ? 'آیا می‌خواهید یک گفتگوی خصوصی با این شناسه ماتریکس شروع کنید؟'
                  : 'Confirm starting a private chat with this Matrix account?'),
          textAlign: TextAlign.center,
          style: BriskType.bodyCompact(
            isPersian: isRtl,
            color: colors.textSecondary,
          ),
        ),
        if (_scanError != null) ...[
          const SizedBox(height: 10),
          Text(
            _scanError!,
            textAlign: TextAlign.center,
            style: BriskType.caption(
              isPersian: isRtl,
              color: colors.statusDangerText,
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: BriskButton(
                label: isRtl ? 'انصراف' : 'Cancel',
                variant: BriskButtonVariant.secondary,
                isPersian: isRtl,
                onPressed: _startingChat ? null : _cancelConfirmation,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: BriskButton(
                label: _startingChat
                    ? (isRtl ? 'در حال باز کردن...' : 'Opening…')
                    : (existing != null
                        ? (isRtl ? 'باز کردن گفتگو' : 'Open chat')
                        : (isRtl ? 'شروع گفتگوی خصوصی' : 'Start private chat')),
                variant: BriskButtonVariant.primary,
                isPersian: isRtl,
                onPressed: _startingChat ? null : _confirmStartPrivateChat,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _QrTabPill extends StatelessWidget {
  const _QrTabPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.isPersian,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.briskColors;
    return Material(
      color: selected ? colors.surface1 : Colors.transparent,
      borderRadius: BriskRadius.sm,
      child: InkWell(
        borderRadius: BriskRadius.sm,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? colors.brandPrimary : colors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: BriskType.bodyCompact(
                  isPersian: isPersian,
                  color: selected ? colors.textPrimary : colors.textSecondary,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CameraOverlayButton extends StatelessWidget {
  const _CameraOverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.58),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, size: 18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
