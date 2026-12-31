import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/link_launcher.dart';
import '../../core/text_direction.dart';
import '../../services/link_preview_service.dart';
import '../design/design_system.dart';

/// Compact bordered card showing a fetched client-side link preview.
///
/// Zero `BackdropFilter`, zero shadows/glows, EN/FA + RTL aware. Tapping opens
/// the validated URL safely via [BriskLinkLauncher.openExternal].
class BriskLinkPreviewCard extends StatefulWidget {
  const BriskLinkPreviewCard({
    super.key,
    required this.preview,
    this.isOutgoing = false,
    this.isPersian = false,
    this.onOpenUrl,
  });

  final LinkPreviewData preview;
  final bool isOutgoing;
  final bool isPersian;

  /// Optional override for tap handling; defaults to
  /// `BriskLinkLauncher.openExternal(preview.url)`.
  final Future<void> Function(String url)? onOpenUrl;

  @override
  State<BriskLinkPreviewCard> createState() => _BriskLinkPreviewCardState();
}

class _BriskLinkPreviewCardState extends State<BriskLinkPreviewCard> {
  bool _hovered = false;

  Future<void> _handleTap() async {
    final override = widget.onOpenUrl;
    if (override != null) {
      await override(widget.preview.url);
      return;
    }
    await BriskLinkLauncher.openExternal(widget.preview.url);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final preview = widget.preview;

    final bgColor = widget.isOutgoing
        ? (_hovered
            ? Color.alphaBlend(
                const Color(0x14FFFFFF),
                c.bubbleOutgoingQuoteBg,
              )
            : c.bubbleOutgoingQuoteBg)
        : (_hovered ? c.surfaceHover : c.surface2);

    final borderColor =
        widget.isOutgoing ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
    final titleColor =
        widget.isOutgoing ? c.bubbleOutgoingText : c.textPrimary;
    final descColor =
        widget.isOutgoing ? c.bubbleOutgoingMeta : c.textSecondary;
    final domainColor =
        widget.isOutgoing ? c.bubbleOutgoingRead : c.brandText;
    final accentBarColor =
        widget.isOutgoing ? c.bubbleOutgoingRead : c.brandPrimary;

    final titleDir = BidiDetector.detect(
      preview.title,
      fallback: fa ? TextDirection.rtl : TextDirection.ltr,
    );
    final descDir = preview.description == null
        ? titleDir
        : BidiDetector.detect(
            preview.description!,
            fallback: fa ? TextDirection.rtl : TextDirection.ltr,
          );

    final domainLabel = (preview.siteName != null &&
            preview.siteName!.isNotEmpty &&
            preview.siteName!.toLowerCase() != preview.domain.toLowerCase())
        ? '${preview.siteName} · ${preview.domain}'
        : preview.domain;

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Semantics(
        button: true,
        label: fa
            ? 'باز کردن پیوند ${preview.title} در ${preview.domain}'
            : 'Open link ${preview.title} on ${preview.domain}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: _handleTap,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 380),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BriskRadius.md,
                border: Border.all(color: borderColor, width: 1.0),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
                vertical: BriskSpacing.sp8,
              ),
              child: IntrinsicHeight(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: accentBarColor,
                        borderRadius: BriskRadius.full,
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp8),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                LucideIcons.globe,
                                size: 12,
                                color: domainColor,
                              ),
                              const SizedBox(width: BriskSpacing.sp4),
                              Flexible(
                                child: Text(
                                  domainLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.ltr,
                                  style: BriskType.caption(
                                    isPersian: false,
                                    color: domainColor,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: BriskSpacing.sp4),
                              Icon(
                                LucideIcons.externalLink,
                                size: 11,
                                color: descColor,
                              ),
                            ],
                          ),
                          const SizedBox(height: BriskSpacing.sp3),
                          Text(
                            preview.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textDirection: titleDir,
                            style: BriskType.labelStrong(
                              isPersian: titleDir == TextDirection.rtl,
                              color: titleColor,
                            ),
                          ),
                          if (preview.description != null &&
                              preview.description!.isNotEmpty) ...[
                            const SizedBox(height: BriskSpacing.sp2),
                            Text(
                              preview.description!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textDirection: descDir,
                              style: BriskType.caption(
                                isPersian: descDir == TextDirection.rtl,
                                color: descColor,
                                weight: FontWeight.w400,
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
}

/// Explicit privacy warning dialog required before enabling link previews in
/// end-to-end encrypted Matrix rooms.
///
/// Explains clearly in EN or FA that fetching link previews issues a direct
/// HTTP request to the linked website, exposing the user's IP address and the
/// URL outside Matrix E2EE. Returns `true` only if the user explicitly accepts.
Future<bool> showEncryptedLinkPreviewWarningDialog(
  BuildContext context, {
  bool isPersian = false,
}) async {
  final accepted = await showDialog<bool>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _EncryptedLinkPreviewWarningDialog(isPersian: isPersian),
  );
  return accepted == true;
}

class _EncryptedLinkPreviewWarningDialog extends StatelessWidget {
  const _EncryptedLinkPreviewWarningDialog({required this.isPersian});

  final bool isPersian;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = isPersian;

    final title = fa
        ? 'هشدار حریم خصوصی پیش‌نمایش لینک در گفتگوهای رمزنگاری‌شده'
        : 'Privacy warning: Encrypted room link previews';
    final body = fa
        ? 'دریافت پیش‌نمایش لینک باعث می‌شود دستگاه شما یک درخواست HTTP مستقیم به وب‌سایت مقصد ارسال کند. این کار نشانی IP شما و آدرس لینک (URL) را خارج از رمزنگاری سرتاسری ماتریکس (E2EE) در اختیار سرور وب‌سایت قرار می‌دهد.'
        : 'Fetching link previews sends an HTTP request directly from your device to the linked website. This exposes your IP address and the URL outside Matrix end-to-end encryption (E2EE).';
    final note = fa
        ? 'پیش‌نمایش‌ها فقط در حافظه موقت نگهداری می‌شوند و هرگز روی دیسک ذخیره نمی‌شوند.'
        : 'Previews are kept in memory only and are never saved to disk.';
    final cancelLabel = fa ? 'انصراف' : 'Keep disabled';
    final confirmLabel = fa ? 'می‌پذیرم و فعال کن' : 'I understand, enable';

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).pop(false);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(BriskSpacing.sp20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: c.statusWarningSubtle,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(color: c.statusWarningBorder),
                            ),
                            child: Icon(
                              LucideIcons.shieldAlert,
                              size: 18,
                              color: c.statusWarning,
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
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
                      const SizedBox(height: BriskSpacing.sp12),
                      Text(
                        body,
                        style: BriskType.bodyCompact(
                          isPersian: fa,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Container(
                        padding: const EdgeInsets.all(BriskSpacing.sp12),
                        decoration: BoxDecoration(
                          color: c.statusWarningSubtle,
                          borderRadius: BriskRadius.sm,
                          border: Border.all(color: c.statusWarningBorder),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              LucideIcons.info,
                              size: 16,
                              color: c.statusWarning,
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: Text(
                                note,
                                style: BriskType.caption(
                                  isPersian: fa,
                                  color: c.statusWarning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp20),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: BriskSpacing.sp8,
                        runSpacing: BriskSpacing.sp8,
                        children: [
                          BriskButton(
                            label: cancelLabel,
                            variant: BriskButtonVariant.secondary,
                            compact: true,
                            isPersian: fa,
                            onPressed: () => Navigator.of(context).pop(false),
                          ),
                          BriskButton(
                            label: confirmLabel,
                            variant: BriskButtonVariant.primary,
                            compact: true,
                            isPersian: fa,
                            onPressed: () => Navigator.of(context).pop(true),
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
}
