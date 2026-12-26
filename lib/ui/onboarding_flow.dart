import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../state/app_controller.dart';

/// SharedPreferences key marking that the user has seen or dismissed the
/// multi-stage onboarding guide.
const String kOnboardingSeenPrefKey = 'brisk_onboarding_seen_v1';

/// Shared architectural palette constants matched to the obsidian glass renders.
const Color kBriskObsidianCanvas = Color(0xFF0A101C);
const Color kBriskObsidianSurface = Color(0xFF0F1726);
const Color kBriskObsidianBorder = Color(0x1CFFFFFF);
const Color kBriskLightCanvas = Color(0xFFF5F7FA);
const Color kBriskLightSurface = Color(0xFFFFFFFF);
const Color kBriskLightBorder = Color(0xFFE2E7EE);

class _OnboardingSlide {
  const _OnboardingSlide({
    required this.indexLabel,
    required this.assetPath,
    required this.kind,
    required this.metaEn,
    required this.metaFa,
    required this.titleEn,
    required this.titleFa,
    required this.bodyEn,
    required this.bodyFa,
  });

  final String indexLabel;
  final String assetPath;
  final _SlideVisualKind kind;
  final String metaEn;
  final String metaFa;
  final String titleEn;
  final String titleFa;
  final String bodyEn;
  final String bodyFa;

  String meta(bool isRtl) => isRtl ? metaFa : metaEn;
  String title(bool isRtl) => isRtl ? titleFa : titleEn;
  String body(bool isRtl) => isRtl ? bodyFa : bodyEn;
}

enum _SlideVisualKind { brand, messaging, privacy, calls }

const List<_OnboardingSlide> _kOnboardingSlides = [
  _OnboardingSlide(
    indexLabel: '01',
    assetPath: 'assets/logo/brisk_logo.png',
    kind: _SlideVisualKind.brand,
    metaEn: 'OVERVIEW',
    metaFa: 'معرفی',
    titleEn: 'Brisk',
    titleFa: 'بریسک',
    bodyEn: 'Fast, private conversations without the noise.',
    bodyFa: 'گفتگوهای سریع و خصوصی، بی‌دردسر و آرام.',
  ),
  _OnboardingSlide(
    indexLabel: '02',
    assetPath: 'assets/onboarding/intro_messaging.jpg',
    kind: _SlideVisualKind.messaging,
    metaEn: 'MESSAGING',
    metaFa: 'پیام‌رسانی',
    titleEn: 'Messaging that stays responsive',
    titleFa: 'گفتگوهای سریع و روان',
    bodyEn: 'Direct chats, groups, albums, and Saved Messages synced smoothly across devices.',
    bodyFa: 'گفتگوهای مستقیم، گروه‌ها، آلبوم‌ها و پیام‌های ذخیره‌شده، همگام روی همه دستگاه‌ها.',
  ),
  _OnboardingSlide(
    indexLabel: '03',
    assetPath: 'assets/onboarding/intro_privacy.jpg',
    kind: _SlideVisualKind.privacy,
    metaEn: 'PRIVACY',
    metaFa: 'حریم خصوصی',
    titleEn: 'Private by default',
    titleFa: 'حریم خصوصی پیش‌فرض',
    bodyEn: 'End-to-end encrypted messages with recovery key backup and local device lock.',
    bodyFa: 'رمزگذاری سرتاسری پیام‌ها با پشتیبان کلید بازیابی و قفل محلی دستگاه.',
  ),
  _OnboardingSlide(
    indexLabel: '04',
    assetPath: 'assets/onboarding/intro_calls.jpg',
    kind: _SlideVisualKind.calls,
    metaEn: 'CALLS',
    metaFa: 'تماس‌ها',
    titleEn: 'Clear calls & screen sharing',
    titleFa: 'تماس شفاف و اشتراک صفحه',
    bodyEn: 'Voice and video calls with live webcam, presenter view, and flexible layouts.',
    bodyFa: 'تماس‌های صوتی و تصویری با وب‌کم زنده، نمای ارائه‌دهنده و چیدمان‌های منعطف.',
  ),
];

/// Calm, editorial multi-stage onboarding guide with distinct mobile (edge-to-edge
/// swipeable PageView) and desktop (split-panel showcase with keyboard shortcuts)
/// presentations.
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.controller,
    required this.onComplete,
    this.initialPage = 0,
  });

  final AppController controller;
  final VoidCallback onComplete;
  final int initialPage;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  late final PageController _pageController;
  final FocusNode _focusNode = FocusNode();
  int _page = 0;

  int get _lastIndex => _kOnboardingSlides.length - 1;
  bool get _isLast => _page == _lastIndex;

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Duration get _motionDuration => widget.controller.animationsEnabled
      ? const Duration(milliseconds: 360)
      : Duration.zero;

  Duration get _fastDuration => widget.controller.animationsEnabled
      ? const Duration(milliseconds: 220)
      : Duration.zero;

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage.clamp(0, _lastIndex);
    _pageController = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _goToPage(int target) {
    final clamped = target.clamp(0, _lastIndex);
    if (clamped == _page) return;
    setState(() => _page = clamped);
    if (_pageController.hasClients) {
      if (_motionDuration == Duration.zero) {
        _pageController.jumpToPage(clamped);
      } else {
        _pageController.animateToPage(
          clamped,
          duration: _motionDuration,
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  void _nextOrFinish() {
    if (_isLast) {
      widget.onComplete();
    } else {
      _goToPage(_page + 1);
    }
  }

  void _previous() {
    if (_page > 0) _goToPage(_page - 1);
  }

  String _formatCounter(int index) {
    final current = (index + 1).toString().padLeft(2, '0');
    final total = _kOnboardingSlides.length.toString().padLeft(2, '0');
    return '$current / $total';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvasBg = isDark ? kBriskObsidianCanvas : kBriskLightCanvas;

    return Directionality(
      textDirection: s.direction,
      child: Scaffold(
        backgroundColor: canvasBg,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final useMobileLayout = _isMobilePlatform || constraints.maxWidth < 680;
            if (useMobileLayout) {
              return _buildMobile(context, p, isDark, isRtl, constraints);
            }
            return _buildDesktop(context, p, isDark, isRtl, constraints);
          },
        ),
      ),
    );
  }

  Widget _buildMobile(
    BuildContext context,
    BriskPalette p,
    bool isDark,
    bool isRtl,
    BoxConstraints constraints,
  ) {
    final mutedText = isDark ? const Color(0xFF93A1B5) : const Color(0xFF5A6678);
    final headingColor = isDark ? const Color(0xFFF3F6FA) : const Color(0xFF0E1522);
    final borderColor = isDark ? kBriskObsidianBorder : kBriskLightBorder;
    final primaryLabel = _isLast
        ? (isRtl ? 'شروع گفتگو' : 'Start Messaging')
        : (isRtl ? 'ادامه' : 'Continue');
    final skipLabel = isRtl ? 'رد کردن' : 'Skip';
    final compactHeight = constraints.maxHeight < 640;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 14, 4),
            child: Row(
              children: [
                Text(
                  _formatCounter(_page),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.0,
                    color: mutedText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                BriskUtilityControls(
                  controller: widget.controller,
                  isDark: isDark,
                  compact: true,
                ),
                const SizedBox(width: 4),
                AnimatedOpacity(
                  duration: _fastDuration,
                  opacity: _isLast ? 0.0 : 1.0,
                  child: IgnorePointer(
                    ignoring: _isLast,
                    child: TextButton(
                      onPressed: widget.onComplete,
                      style: TextButton.styleFrom(
                        foregroundColor: mutedText,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        skipLabel,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              itemCount: _kOnboardingSlides.length,
              onPageChanged: (index) {
                if (_page != index) setState(() => _page = index);
              },
              itemBuilder: (context, index) {
                final slide = _kOnboardingSlides[index];
                return AnimatedBuilder(
                  animation: _pageController,
                  builder: (context, child) {
                    double offset = 0;
                    if (_pageController.hasClients && _pageController.position.haveDimensions) {
                      offset = (_pageController.page ?? _page.toDouble()) - index;
                    } else {
                      offset = (_page - index).toDouble();
                    }
                    final clamped = offset.clamp(-1.0, 1.0);
                    final absDelta = clamped.abs();
                    final scale = 1.0 - (absDelta * 0.07);
                    final artTranslateX = (isRtl ? -1.0 : 1.0) * clamped * 34.0;
                    final textOpacity = (1.0 - absDelta * 1.15).clamp(0.0, 1.0);
                    final textTranslateY = absDelta * 14.0;

                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        compactHeight ? 8 : 16,
                        24,
                        compactHeight ? 12 : 20,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Center(
                              child: Transform.translate(
                                offset: Offset(artTranslateX, 0),
                                child: Transform.scale(
                                  scale: scale,
                                  child: _MobileArtworkFrame(
                                    slide: slide,
                                    isDark: isDark,
                                    borderColor: borderColor,
                                    accent: p.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: compactHeight ? 18 : 28),
                          Opacity(
                            opacity: textOpacity,
                            child: Transform.translate(
                              offset: Offset(0, textTranslateY),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    slide.meta(isRtl),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: isRtl ? 0 : 1.8,
                                      color: p.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    slide.title(isRtl),
                                    style: TextStyle(
                                      fontSize: compactHeight ? 24 : 28,
                                      fontWeight: FontWeight.w700,
                                      height: isRtl ? 1.32 : 1.14,
                                      letterSpacing: isRtl ? 0 : -0.65,
                                      color: headingColor,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    slide.body(isRtl),
                                    style: TextStyle(
                                      fontSize: 15,
                                      height: isRtl ? 1.7 : 1.52,
                                      color: mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, 6, 24, compactHeight ? 16 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StepDotIndicator(
                  count: _kOnboardingSlides.length,
                  currentIndex: _page,
                  accent: p.accent,
                  isDark: isDark,
                  duration: _fastDuration,
                  onTap: _goToPage,
                ),
                SizedBox(height: compactHeight ? 18 : 24),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _nextOrFinish,
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    child: AnimatedSwitcher(
                      duration: _fastDuration,
                      child: Row(
                        key: ValueKey('mob-cta-$_isLast-$isRtl'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            primaryLabel,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.1,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            isRtl ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
                            size: 18,
                          ),
                        ],
                      ),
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

  Widget _buildDesktop(
    BuildContext context,
    BriskPalette p,
    bool isDark,
    bool isRtl,
    BoxConstraints constraints,
  ) {
    final slide = _kOnboardingSlides[_page];
    final rightSurface = isDark ? kBriskObsidianSurface : kBriskLightSurface;
    final outerBorder = isDark ? kBriskObsidianBorder : kBriskLightBorder;
    final mutedText = isDark ? const Color(0xFF8F9DB2) : const Color(0xFF5E6A7D);
    final headingColor = isDark ? const Color(0xFFF3F6FA) : const Color(0xFF0E1522);
    final skipLabel = isRtl ? 'رد کردن' : 'Skip';
    final primaryLabel = _isLast
        ? (isRtl ? 'ادامه به ورود' : 'Continue to Sign In')
        : (isRtl ? 'ادامه' : 'Continue');
    final panelHeight = math.min(540.0, math.max(420.0, constraints.maxHeight - 48.0));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): isRtl ? _previous : _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): isRtl ? _nextOrFinish : _previous,
        const SingleActivator(LogicalKeyboardKey.enter): _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.escape): widget.onComplete,
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Container(
                height: panelHeight,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: rightSurface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: outerBorder),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.08),
                      blurRadius: 40,
                      offset: const Offset(0, 18),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    // Left gallery pane (~48%) — deep obsidian showcasing 3D renders seamlessly.
                    Expanded(
                      flex: 48,
                      child: Container(
                        color: kBriskObsidianCanvas,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // Subtle architectural hairline divider facing the content pane.
                            PositionedDirectional(
                              end: 0,
                              top: 0,
                              bottom: 0,
                              width: 1,
                              child: ColoredBox(
                                color: isDark
                                    ? kBriskObsidianBorder
                                    : const Color(0x14000000),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(28),
                              child: AnimatedSwitcher(
                                duration: _motionDuration,
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) {
                                  final scale = Tween<double>(begin: 0.95, end: 1.0).animate(anim);
                                  return FadeTransition(
                                    opacity: anim,
                                    child: ScaleTransition(scale: scale, child: child),
                                  );
                                },
                                child: Center(
                                  key: ValueKey(slide.indexLabel),
                                  child: _SlideArtwork(
                                    slide: slide,
                                    accent: p.accent,
                                  ),
                                ),
                              ),
                            ),
                            PositionedDirectional(
                              top: 24,
                              start: 26,
                              child: Text(
                                _formatCounter(_page),
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 1.1,
                                  color: Color(0xFF7B899E),
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            PositionedDirectional(
                              bottom: 24,
                              start: 26,
                              end: 26,
                              child: Row(
                                children: [
                                  Container(
                                    width: 18,
                                    height: 1,
                                    color: const Color(0x33FFFFFF),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    '${isRtl ? "بریسک" : "BRISK"}  ·  ${slide.indexLabel}',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 1.6,
                                      color: Color(0xFF627187),
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Right editorial content pane (~52%).
                    Expanded(
                      flex: 52,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(38, 28, 38, 34),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Top utility row.
                            Row(
                              children: [
                                Text(
                                  slide.meta(isRtl),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: isRtl ? 0 : 1.8,
                                    color: p.accent,
                                  ),
                                ),
                                const Spacer(),
                                BriskUtilityControls(
                                  controller: widget.controller,
                                  isDark: isDark,
                                  compact: true,
                                ),
                                const SizedBox(width: 6),
                                AnimatedOpacity(
                                  duration: _fastDuration,
                                  opacity: _isLast ? 0.0 : 1.0,
                                  child: IgnorePointer(
                                    ignoring: _isLast,
                                    child: TextButton(
                                      onPressed: widget.onComplete,
                                      style: TextButton.styleFrom(
                                        foregroundColor: mutedText,
                                        minimumSize: const Size(0, 32),
                                        padding: const EdgeInsets.symmetric(horizontal: 10),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: Text(
                                        skipLabel,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            // Thin 2px step progress bar.
                            _StepProgressBar(
                              step: _page + 1,
                              total: _kOnboardingSlides.length,
                              accent: p.accent,
                              trackColor: isDark
                                  ? const Color(0x18FFFFFF)
                                  : const Color(0xFFE7ECF2),
                              duration: _motionDuration,
                            ),
                            const Spacer(),
                            // Editorial title + concise body.
                            AnimatedSwitcher(
                              duration: _motionDuration,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              layoutBuilder: (currentChild, previousChildren) => Stack(
                                alignment: AlignmentDirectional.centerStart,
                                children: [
                                  ...previousChildren,
                                  if (currentChild != null) currentChild,
                                ],
                              ),
                              transitionBuilder: (child, anim) {
                                final offsetX = isRtl ? -0.05 : 0.05;
                                final slideAnim = Tween<Offset>(
                                  begin: Offset(offsetX, 0),
                                  end: Offset.zero,
                                ).animate(anim);
                                return FadeTransition(
                                  opacity: anim,
                                  child: SlideTransition(position: slideAnim, child: child),
                                );
                              },
                              child: Column(
                                key: ValueKey('desk-text-${slide.indexLabel}-$isRtl'),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    slide.title(isRtl),
                                    style: TextStyle(
                                      fontSize: slide.kind == _SlideVisualKind.brand ? 36 : 30,
                                      fontWeight: FontWeight.w700,
                                      height: isRtl ? 1.32 : 1.12,
                                      letterSpacing: isRtl ? 0 : -0.8,
                                      color: headingColor,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    slide.body(isRtl),
                                    style: TextStyle(
                                      fontSize: 15,
                                      height: isRtl ? 1.75 : 1.56,
                                      color: mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            // Step dots subtly anchored above action bar.
                            Row(
                              children: [
                                _StepDotIndicator(
                                  count: _kOnboardingSlides.length,
                                  currentIndex: _page,
                                  accent: p.accent,
                                  isDark: isDark,
                                  duration: _fastDuration,
                                  onTap: _goToPage,
                                ),
                                const Spacer(),
                                Text(
                                  '←  →',
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    letterSpacing: 1.2,
                                    color: mutedText.withValues(alpha: 0.65),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            // Bottom action bar: ← / → hairline buttons + primary CTA.
                            Row(
                              children: [
                                _HairlineNavButton(
                                  icon: isRtl
                                      ? Icons.arrow_forward_rounded
                                      : Icons.arrow_back_rounded,
                                  tooltip: isRtl ? 'قبلی' : 'Previous',
                                  enabled: _page > 0,
                                  isDark: isDark,
                                  borderColor: outerBorder,
                                  onPressed: _previous,
                                ),
                                const SizedBox(width: 8),
                                _HairlineNavButton(
                                  icon: isRtl
                                      ? Icons.arrow_back_rounded
                                      : Icons.arrow_forward_rounded,
                                  tooltip: isRtl ? 'بعدی' : 'Next',
                                  enabled: !_isLast,
                                  isDark: isDark,
                                  borderColor: outerBorder,
                                  onPressed: () => _goToPage(_page + 1),
                                ),
                                const Spacer(),
                                FilledButton(
                                  onPressed: _nextOrFinish,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: p.accent,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 22,
                                      vertical: 14,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        primaryLabel,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        isRtl
                                            ? Icons.arrow_back_rounded
                                            : Icons.arrow_forward_rounded,
                                        size: 16,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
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
  }
}

/// Mobile artwork wrapper: dissolves directly onto obsidian in dark mode, and
/// sits cleanly inside a crisp rounded gallery card in light mode.
class _MobileArtworkFrame extends StatelessWidget {
  const _MobileArtworkFrame({
    required this.slide,
    required this.isDark,
    required this.borderColor,
    required this.accent,
  });

  final _OnboardingSlide slide;
  final bool isDark;
  final Color borderColor;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final art = AspectRatio(
      aspectRatio: 1.0,
      child: _SlideArtwork(slide: slide, accent: accent),
    );

    if (isDark) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340, maxHeight: 340),
        child: art,
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 332, maxHeight: 332),
      child: Container(
        decoration: BoxDecoration(
          color: kBriskObsidianCanvas,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0A101C).withValues(alpha: 0.14),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.all(14),
        child: art,
      ),
    );
  }
}

/// Renders each slide's visual asset on `#0A101C` with a soft radial edge mask
/// so square JPEG edges dissolve seamlessly into the obsidian frame.
class _SlideArtwork extends StatelessWidget {
  const _SlideArtwork({required this.slide, required this.accent});

  final _OnboardingSlide slide;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    if (slide.kind == _SlideVisualKind.brand) {
      return _BrandEmblemFrame(assetPath: slide.assetPath, accent: accent);
    }

    return Center(
      child: AspectRatio(
        aspectRatio: 1.0,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const RadialGradient(
            radius: 0.52,
            colors: [
              Color(0xFFFFFFFF),
              Color(0xFFFFFFFF),
              Color(0x99FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: [0.0, 0.62, 0.86, 1.0],
          ).createShader(rect),
          child: Image.asset(
            slide.assetPath,
            gaplessPlayback: true,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => CustomPaint(
              painter: _ObsidianFallbackPainter(kind: slide.kind, accent: accent),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimal architectural pedestal for the Brisk logo on obsidian.
class _BrandEmblemFrame extends StatelessWidget {
  const _BrandEmblemFrame({required this.assetPath, required this.accent});

  final String assetPath;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _ConcentricHairlinePainter(),
      child: Center(
        child: Container(
          width: 146,
          height: 146,
          decoration: BoxDecoration(
            color: const Color(0xFF0E1626),
            borderRadius: BorderRadius.circular(36),
            border: Border.all(color: const Color(0x24FFFFFF)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.52),
                blurRadius: 34,
                offset: const Offset(0, 16),
              ),
              BoxShadow(
                color: accent.withValues(alpha: 0.08),
                blurRadius: 48,
                spreadRadius: -8,
              ),
            ],
          ),
          padding: const EdgeInsets.all(28),
          child: Image.asset(
            assetPath,
            gaplessPlayback: true,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => CustomPaint(
              painter: _BriskMonogramFallbackPainter(color: accent),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConcentricHairlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = math.min(size.width, size.height) * 0.44;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final spec in [
      (ratio: 0.58, alpha: 0.10),
      (ratio: 0.78, alpha: 0.065),
      (ratio: 0.98, alpha: 0.04),
    ]) {
      ringPaint.color = Color.fromRGBO(220, 232, 248, spec.alpha);
      canvas.drawCircle(center, maxR * spec.ratio, ringPaint);
    }

    // Quiet architectural crosshair ticks on outer perimeter.
    final tickPaint = Paint()
      ..color = const Color(0x18DCE8F8)
      ..strokeWidth = 1.0;
    const tickLen = 10.0;
    final r = maxR * 0.98;
    canvas.drawLine(Offset(center.dx, center.dy - r - tickLen / 2), Offset(center.dx, center.dy - r + tickLen / 2), tickPaint);
    canvas.drawLine(Offset(center.dx, center.dy + r - tickLen / 2), Offset(center.dx, center.dy + r + tickLen / 2), tickPaint);
    canvas.drawLine(Offset(center.dx - r - tickLen / 2, center.dy), Offset(center.dx - r + tickLen / 2, center.dy), tickPaint);
    canvas.drawLine(Offset(center.dx + r - tickLen / 2, center.dy), Offset(center.dx + r + tickLen / 2, center.dy), tickPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _BriskMonogramFallbackPainter extends CustomPainter {
  const _BriskMonogramFallbackPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.10
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final p1 = Path()
      ..moveTo(size.width * 0.24, size.height * 0.26)
      ..lineTo(size.width * 0.52, size.height * 0.50)
      ..lineTo(size.width * 0.24, size.height * 0.74);
    final p2 = Path()
      ..moveTo(size.width * 0.52, size.height * 0.26)
      ..lineTo(size.width * 0.80, size.height * 0.50)
      ..lineTo(size.width * 0.52, size.height * 0.74);
    canvas.drawPath(p1, paint);
    canvas.drawPath(p2, paint);
  }

  @override
  bool shouldRepaint(covariant _BriskMonogramFallbackPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Precision monochrome optical-glass fallback artwork matching the obsidian
/// titanium renders if any onboarding image asset is unavailable.
class _ObsidianFallbackPainter extends CustomPainter {
  const _ObsidianFallbackPainter({required this.kind, required this.accent});

  final _SlideVisualKind kind;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    switch (kind) {
      case _SlideVisualKind.calls:
        _paintOpticalAperture(canvas, size);
        break;
      case _SlideVisualKind.messaging:
        _paintGlassTiles(canvas, size);
        break;
      case _SlideVisualKind.privacy:
        _paintPrismLock(canvas, size);
        break;
      case _SlideVisualKind.brand:
        break;
    }
  }

  void _paintOpticalAperture(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final center = Offset(cx, cy);
    final s = math.min(size.width, size.height);

    // Back translucent optical glass frame.
    final backRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx - s * 0.08, cy - s * 0.05),
        width: s * 0.56,
        height: s * 0.40,
      ),
      Radius.circular(s * 0.045),
    );
    canvas.drawRRect(
      backRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x20B8CBE0), Color(0x0A1A2436)],
        ).createShader(backRect.outerRect),
    );
    canvas.drawRRect(
      backRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0x2EBFD4EC),
    );

    // Machined titanium outer lens barrel.
    final outerR = s * 0.255;
    canvas.drawCircle(
      center,
      outerR,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFF1A2230),
            Color(0xFF424D5F),
            Color(0xFF131924),
            Color(0xFF2F3A4B),
            Color(0xFF1A2230),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: outerR)),
    );
    canvas.drawCircle(
      center,
      outerR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0x40D7E5F5),
    );

    // Recessed matte bezel ring.
    final bezelR = outerR * 0.80;
    canvas.drawCircle(center, bezelR, Paint()..color = const Color(0xFF0A101C));
    canvas.drawCircle(
      center,
      bezelR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0x2AFFFFFF),
    );

    // Subtle iris blades.
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: bezelR * 0.96)));
    const bladeCount = 6;
    for (var i = 0; i < bladeCount; i++) {
      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate((math.pi * 2 / bladeCount) * i + 0.28);
      final bladePath = Path()
        ..moveTo(bezelR * 0.22, -bezelR * 0.42)
        ..lineTo(bezelR * 1.05, -bezelR * 0.98)
        ..lineTo(bezelR * 1.08, bezelR * 0.20)
        ..lineTo(bezelR * 0.34, bezelR * 0.14)
        ..close();
      canvas.drawPath(
        bladePath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              i.isEven ? const Color(0xFF1B2433) : const Color(0xFF151D2A),
              const Color(0xFF0B1019),
            ],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: bezelR)),
      );
      canvas.drawPath(
        bladePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0x24C7DCF4),
      );
      canvas.restore();
    }
    canvas.restore();

    // Inner crystal optical core.
    final coreR = bezelR * 0.44;
    canvas.drawCircle(
      center,
      coreR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.28, -0.28),
          colors: [
            accent.withValues(alpha: 0.30),
            const Color(0xFF16243B),
            const Color(0xFF080D16),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: coreR)),
    );
    canvas.drawCircle(
      center,
      coreR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x90CBE5FF), Color(0x14FFFFFF), Color(0x4570B4F8)],
        ).createShader(Rect.fromCircle(center: center, radius: coreR)),
    );

    // Subtle specular glint arc on the glass edge.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: outerR * 0.90),
      -math.pi * 0.82,
      math.pi * 0.36,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..color = accent.withValues(alpha: 0.52),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: coreR * 0.72),
      math.pi * 0.14,
      math.pi * 0.30,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x70D8EBFF),
    );

    // Foreground slim glass viewport rail.
    final railRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx + s * 0.10, cy + s * 0.18),
        width: s * 0.42,
        height: s * 0.10,
      ),
      Radius.circular(s * 0.03),
    );
    canvas.drawRRect(
      railRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x2AD2E4F8), Color(0x10131D2E)],
        ).createShader(railRect.outerRect),
    );
    canvas.drawRRect(
      railRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0x3CD7E9FF),
    );
  }

  void _paintGlassTiles(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    for (final spec in [
      (dx: -0.05, dy: -0.06, alpha: 0.16),
      (dx: 0.05, dy: 0.06, alpha: 0.24),
    ]) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * (0.5 + spec.dx), size.height * (0.5 + spec.dy)),
          width: s * 0.56,
          height: s * 0.30,
        ),
        Radius.circular(s * 0.045),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = Colors.white.withValues(alpha: spec.alpha * 0.35),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Color.lerp(Colors.white, accent, 0.35)!.withValues(alpha: spec.alpha + 0.14),
      );
    }
  }

  void _paintPrismLock(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final center = size.center(Offset.zero);
    final shackle = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, center.dy - s * 0.16),
        width: s * 0.28,
        height: s * 0.28,
      ),
      Radius.circular(s * 0.14),
    );
    canvas.drawRRect(
      shackle,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.06
        ..color = const Color(0xFF394456),
    );
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, center.dy + s * 0.08),
        width: s * 0.42,
        height: s * 0.36,
      ),
      Radius.circular(s * 0.05),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xFF1E2634));
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = const Color(0x40BFD8F5),
    );
  }

  @override
  bool shouldRepaint(covariant _ObsidianFallbackPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.accent != accent;
}

class _StepProgressBar extends StatelessWidget {
  const _StepProgressBar({
    required this.step,
    required this.total,
    required this.accent,
    required this.trackColor,
    required this.duration,
  });

  final int step;
  final int total;
  final Color accent;
  final Color trackColor;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final progress = (step / total).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 2,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: trackColor),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: progress, end: progress),
              duration: duration,
              curve: Curves.easeOutCubic,
              builder: (_, value, _) => FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: value,
                child: ColoredBox(color: accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepDotIndicator extends StatelessWidget {
  const _StepDotIndicator({
    required this.count,
    required this.currentIndex,
    required this.accent,
    required this.isDark,
    required this.duration,
    required this.onTap,
  });

  final int count;
  final int currentIndex;
  final Color accent;
  final bool isDark;
  final Duration duration;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final inactive = isDark ? const Color(0x32FFFFFF) : const Color(0x280E1522);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: i == currentIndex ? 22 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == currentIndex ? accent : inactive,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _HairlineNavButton extends StatelessWidget {
  const _HairlineNavButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.isDark,
    required this.borderColor,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final bool isDark;
  final Color borderColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final iconColor = enabled
        ? (isDark ? const Color(0xFFE6ECF5) : const Color(0xFF172030))
        : (isDark ? const Color(0x40FFFFFF) : const Color(0x300E1522));

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: enabled ? onPressed : null,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: enabled ? borderColor : borderColor.withValues(alpha: 0.45),
              ),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// Shared compact language toggle & theme preset switcher for both Onboarding
/// and Login screens so the top utility chrome stays perfectly unified.
class BriskUtilityControls extends StatelessWidget {
  const BriskUtilityControls({
    super.key,
    required this.controller,
    required this.isDark,
    this.compact = false,
  });

  final AppController controller;
  final bool isDark;
  final bool compact;

  Color _presetSwatch(BriskThemePreset preset) {
    return switch (preset) {
      BriskThemePreset.nightBlue => const Color(0xFF17212B),
      BriskThemePreset.tintedSlate => const Color(0xFF282B35),
      BriskThemePreset.dayClassic => const Color(0xFFDDE7DF),
      BriskThemePreset.dayCrisp => const Color(0xFFE9EFF5),
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final p = context.palette;
    final fill = isDark ? const Color(0x14FFFFFF) : const Color(0xFFF0F3F7);
    final border = isDark ? kBriskObsidianBorder : kBriskLightBorder;
    final fg = isDark ? const Color(0xFFC8D3E3) : const Color(0xFF334155);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: s.languageToggle,
          child: Material(
            color: fill,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: controller.toggleLanguage,
              child: Container(
                height: 30,
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.translate_rounded, size: 13.5, color: fg),
                    const SizedBox(width: 4),
                    Text(
                      s.isRtl ? 'EN' : 'فا',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        PopupMenuButton<BriskThemePreset>(
          tooltip: s.themes,
          offset: const Offset(0, 36),
          onSelected: controller.setThemePreset,
          itemBuilder: (context) => [
            for (final preset in BriskThemePreset.values)
              PopupMenuItem<BriskThemePreset>(
                value: preset,
                height: 38,
                child: Row(
                  children: [
                    Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        color: _presetSwatch(preset),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: controller.themePreset == preset
                              ? p.accent
                              : p.mutedText.withValues(alpha: 0.45),
                          width: controller.themePreset == preset ? 2 : 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        preset.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: controller.themePreset == preset
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (controller.themePreset == preset)
                      Icon(Icons.check_rounded, size: 16, color: p.accent),
                  ],
                ),
              ),
          ],
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: border),
            ),
            child: Icon(
              isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
              size: 14.5,
              color: fg,
            ),
          ),
        ),
      ],
    );
  }
}
