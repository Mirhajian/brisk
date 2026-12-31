import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';
import 'widgets/brisk_logo_motion.dart';
import 'widgets/motion.dart';

/// SharedPreferences key marking that the user has seen or dismissed the
/// multi-stage onboarding guide.
const String kOnboardingSeenPrefKey = 'brisk_onboarding_seen_v1';

enum _OnboardingChapterKind { brand, privacy, calls }

class _OnboardingChapter {
  const _OnboardingChapter({
    required this.kind,
    required this.titleEn,
    required this.titleFa,
    required this.bodyEn,
    required this.bodyFa,
  });

  final _OnboardingChapterKind kind;
  final String titleEn;
  final String titleFa;
  final String bodyEn;
  final String bodyFa;

  String title(bool isRtl) => isRtl ? titleFa : titleEn;
  String body(bool isRtl) => isRtl ? bodyFa : bodyEn;
}

const List<_OnboardingChapter> _kOnboardingChapters = <_OnboardingChapter>[
  _OnboardingChapter(
    kind: _OnboardingChapterKind.brand,
    titleEn: 'Brisk',
    titleFa: 'بی\u200cریسک',
    bodyEn: 'A fast, quiet Matrix messenger built for everyday conversations.',
    bodyFa: 'پیام‌رسان سریع و آرام ماتریکس برای گفتگوهای روزمره.',
  ),
  _OnboardingChapter(
    kind: _OnboardingChapterKind.privacy,
    titleEn: 'Private by default',
    titleFa: 'خصوصی به صورت پیش‌فرض',
    bodyEn:
        'Encrypted chats stay end-to-end encrypted, with recovery key backup under your control.',
    bodyFa:
        'گفتگوهای رمزگذاری‌شده به صورت سرتاسری ایمن می‌مانند و کلید بازیابی در اختیار شماست.',
  ),
  _OnboardingChapter(
    kind: _OnboardingChapterKind.calls,
    titleEn: 'Calls on every device',
    titleFa: 'تماس روی همه دستگاه‌ها',
    bodyEn:
        'Clear voice and video calls alongside synced chats on desktop and mobile, without clutter.',
    bodyFa:
        'تماس صوتی و تصویری شفاف در کنار گفتگوهای همگام روی دسکتاپ و موبایل، ساده و بی‌شلوغی.',
  ),
];

/// Refined, theme-native 3-chapter onboarding flow for Brisk.
///
/// Works seamlessly in Light (default) and Dark modes, Desktop and Mobile,
/// English LTR and Persian RTL, with one unambiguous forward action and full
/// reduce-motion compliance (`MediaQuery.disableAnimationsOf` + app setting).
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

class _OnboardingFlowState extends State<OnboardingFlow>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _windowChannel =
      MethodChannel('io.github.mirhajian.brisk/mini_panel');

  late final PageController _pageController;
  late final AnimationController _stageController;
  final FocusNode _focusNode = FocusNode();
  int _page = 0;
  int _lastDirection = 1;
  bool _motionEnabled = true;

  int get _lastIndex => _kOnboardingChapters.length - 1;
  bool get _isLast => _page == _lastIndex;

  bool _isMobilePlatform(BuildContext context) {
    final platform = Theme.of(context).platform;
    return !kIsWeb &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
  }

  bool _isMacOS(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.macOS ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  Duration _stageDurationFor(int page) =>
      page == 0 ? const Duration(milliseconds: 680) : const Duration(milliseconds: 440);

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage.clamp(0, _lastIndex);
    _pageController = PageController(initialPage: _page);
    _stageController = AnimationController(
      vsync: this,
      duration: _stageDurationFor(_page),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextMotion = BriskMotion.isEnabled(
      context,
      settingEnabled: widget.controller.animationsEnabled,
    );
    final changed = nextMotion != _motionEnabled;
    _motionEnabled = nextMotion;
    if (!_motionEnabled) {
      _stageController.stop();
      _stageController.value = 1.0;
    } else if (!_stageController.isAnimating &&
        (_stageController.value == 0.0 || changed)) {
      _stageController.duration = _stageDurationFor(_page);
      _stageController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _stageController.dispose();
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _replayStageFor(int page) {
    _stageController.duration = _stageDurationFor(page);
    if (!_motionEnabled) {
      _stageController.stop();
      _stageController.value = 1.0;
      return;
    }
    _stageController.forward(from: 0.0);
  }

  void _goToPage(int target) {
    final clamped = target.clamp(0, _lastIndex);
    if (clamped == _page) return;
    _lastDirection = clamped > _page ? 1 : -1;
    setState(() => _page = clamped);
    _replayStageFor(clamped);
    if (_pageController.hasClients) {
      if (!_motionEnabled) {
        _pageController.jumpToPage(clamped);
      } else {
        _pageController.animateToPage(
          clamped,
          duration: const Duration(milliseconds: 300),
          curve: BriskCurves.emphasized,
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final isRtl = s.isRtl;
    final colors = context.briskColors;
    final isDark = colors.isDark;
    final motionEnabled = BriskMotion.isEnabled(
      context,
      settingEnabled: c.animationsEnabled,
    );
    if (motionEnabled != _motionEnabled) {
      _motionEnabled = motionEnabled;
      if (!motionEnabled) {
        _stageController.value = 1.0;
      }
    }

    return Directionality(
      textDirection: s.direction,
      child: Scaffold(
        backgroundColor: colors.canvas,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final useMobileLayout =
                _isMobilePlatform(context) || constraints.maxWidth < 720;
            if (useMobileLayout) {
              return _buildMobile(
                context,
                colors,
                isDark,
                isRtl,
                motionEnabled,
                constraints,
              );
            }
            return _buildDesktop(
              context,
              colors,
              isDark,
              isRtl,
              motionEnabled,
              constraints,
            );
          },
        ),
      ),
    );
  }

  Widget _buildMobile(
    BuildContext context,
    BriskColors colors,
    bool isDark,
    bool isRtl,
    bool motionEnabled,
    BoxConstraints constraints,
  ) {
    final compactHeight = constraints.maxHeight < 650;
    final fastDuration =
        motionEnabled ? const Duration(milliseconds: 200) : Duration.zero;
    final primaryLabel = _isLast
        ? (isRtl ? 'شروع' : 'Get started')
        : (isRtl ? 'ادامه' : 'Continue');
    final backLabel = isRtl ? 'بازگشت' : 'Back';
    final skipLabel = isRtl ? 'رد کردن' : 'Skip';

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 4),
            child: Row(
              children: [
                BriskUtilityControls(
                  controller: widget.controller,
                  isDark: isDark,
                  compact: true,
                ),
                const Spacer(),
                AnimatedOpacity(
                  duration: fastDuration,
                  opacity: _isLast ? 0.0 : 1.0,
                  child: IgnorePointer(
                    ignoring: _isLast,
                    child: TextButton(
                      key: const ValueKey('onboarding-skip-btn'),
                      onPressed: widget.onComplete,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.textSecondary,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        skipLabel,
                        style: BriskType.labelStrong(
                          isPersian: isRtl,
                          color: colors.textSecondary,
                          weight: FontWeight.w500,
                        ),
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
              itemCount: _kOnboardingChapters.length,
              onPageChanged: (index) {
                if (_page != index) {
                  _lastDirection = index > _page ? 1 : -1;
                  setState(() => _page = index);
                  _replayStageFor(index);
                }
              },
              itemBuilder: (context, index) {
                final chapter = _kOnboardingChapters[index];
                final isActive = index == _page;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    compactHeight ? 10 : 20,
                    24,
                    compactHeight ? 10 : 18,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: compactHeight ? 240 : 300,
                              maxHeight: compactHeight ? 240 : 300,
                            ),
                            child: AnimatedBuilder(
                              animation: _stageController,
                              builder: (context, _) => _ChapterArtworkCanvas(
                                kind: chapter.kind,
                                progress: !motionEnabled || !isActive
                                    ? 1.0
                                    : _stageController.value,
                                colors: colors,
                              ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: compactHeight ? 16 : 24),
                      AnimatedBuilder(
                        animation: _stageController,
                        builder: (context, _) {
                          final raw =
                              !motionEnabled || !isActive ? 1.0 : _stageController.value;
                          final titleT = _intervalProgress(raw, 0.12, 0.56);
                          final bodyT = _intervalProgress(raw, 0.24, 0.72);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _StaggeredCopyBlock(
                                progress: titleT,
                                motionEnabled: motionEnabled,
                                child: Text(
                                  chapter.title(isRtl),
                                  style: TextStyle(
                                    fontFamily: BriskType.fontFamily,
                                    fontSize: compactHeight ? 24 : 28,
                                    fontWeight: FontWeight.w700,
                                    height: isRtl ? 1.38 : 1.18,
                                    letterSpacing: isRtl ? 0.0 : -0.5,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              _StaggeredCopyBlock(
                                progress: bodyT,
                                motionEnabled: motionEnabled,
                                child: Text(
                                  chapter.body(isRtl),
                                  style: BriskType.body(
                                    isPersian: isRtl,
                                    color: colors.textSecondary,
                                  ).copyWith(fontSize: 15),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, compactHeight ? 16 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StepDotIndicator(
                  count: _kOnboardingChapters.length,
                  currentIndex: _page,
                  accent: colors.brandPrimary,
                  inactiveColor: colors.borderStrong,
                  duration: fastDuration,
                  onTap: _goToPage,
                ),
                SizedBox(height: compactHeight ? 16 : 20),
                Row(
                  children: [
                    if (_page > 0) ...[
                      TextButton(
                        key: const ValueKey('onboarding-back-btn'),
                        onPressed: _previous,
                        style: TextButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: Text(
                          backLabel,
                          style: BriskType.labelStrong(
                            isPersian: isRtl,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: FilledButton(
                          key: const ValueKey('onboarding-primary-cta'),
                          onPressed: _nextOrFinish,
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.brandPrimary,
                            foregroundColor: colors.brandOnPrimary,
                            elevation: 0,
                            shape: const RoundedRectangleBorder(
                              borderRadius: BriskRadius.md,
                            ),
                          ),
                          child: Text(
                            primaryLabel,
                            style: BriskType.labelStrong(
                              isPersian: isRtl,
                              color: colors.brandOnPrimary,
                            ).copyWith(fontSize: 14),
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
    );
  }

  Widget _buildDesktop(
    BuildContext context,
    BriskColors colors,
    bool isDark,
    bool isRtl,
    bool motionEnabled,
    BoxConstraints constraints,
  ) {
    final chapter = _kOnboardingChapters[_page];
    final isMacOS = _isMacOS(context);
    final switchDuration =
        motionEnabled ? const Duration(milliseconds: 280) : Duration.zero;
    final fastDuration =
        motionEnabled ? const Duration(milliseconds: 180) : Duration.zero;
    final primaryLabel = _isLast
        ? (isRtl ? 'شروع' : 'Get started')
        : (isRtl ? 'ادامه' : 'Continue');
    final backLabel = isRtl ? 'بازگشت' : 'Back';
    final skipLabel = isRtl ? 'رد کردن' : 'Skip';
    final panelHeight =
        math.min(520.0, math.max(390.0, constraints.maxHeight - (isMacOS ? 84.0 : 56.0)));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            isRtl ? _previous : _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            isRtl ? _nextOrFinish : _previous,
        const SingleActivator(LogicalKeyboardKey.enter): _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _nextOrFinish,
        const SingleActivator(LogicalKeyboardKey.escape): widget.onComplete,
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        child: Column(
          children: [
            if (isMacOS)
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) {
                  if (!kIsWeb && Platform.isMacOS) {
                    _windowChannel
                        .invokeMethod<void>('startDrag')
                        .catchError((_) {});
                  }
                },
                child: const SizedBox(
                  key: ValueKey('onboarding-macos-titlebar-safe-area'),
                  height: 36,
                  width: double.infinity,
                ),
              ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: Container(
                      height: panelHeight,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: colors.surface1,
                        borderRadius: BriskRadius.lg,
                        border: Border.all(color: colors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          // Architectural illustration stage (~48%) — native to active Light/Dark theme
                          Expanded(
                            flex: 48,
                            child: Container(
                              decoration: BoxDecoration(
                                color: colors.surface2,
                                border: BorderDirectional(
                                  end: BorderSide(color: colors.borderSubtle),
                                ),
                              ),
                              padding: const EdgeInsets.all(32),
                              child: AnimatedSwitcher(
                                duration: switchDuration,
                                switchInCurve: BriskCurves.emphasized,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) {
                                  if (!motionEnabled) return child;
                                  final scale = Tween<double>(
                                    begin: 0.96,
                                    end: 1.0,
                                  ).animate(anim);
                                  return FadeTransition(
                                    opacity: anim,
                                    child: ScaleTransition(
                                      scale: scale,
                                      child: child,
                                    ),
                                  );
                                },
                                child: Center(
                                  key: ValueKey('desk-art-${chapter.kind.name}'),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 300,
                                      maxHeight: 300,
                                    ),
                                    child: AnimatedBuilder(
                                      animation: _stageController,
                                      builder: (context, _) =>
                                          _ChapterArtworkCanvas(
                                        kind: chapter.kind,
                                        progress: motionEnabled
                                            ? _stageController.value
                                            : 1.0,
                                        colors: colors,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Editorial story & single forward CTA pane (~52%)
                          Expanded(
                            flex: 52,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(38, 24, 34, 30),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      BriskUtilityControls(
                                        controller: widget.controller,
                                        isDark: isDark,
                                        compact: true,
                                      ),
                                      const Spacer(),
                                      AnimatedOpacity(
                                        duration: fastDuration,
                                        opacity: _isLast ? 0.0 : 1.0,
                                        child: IgnorePointer(
                                          ignoring: _isLast,
                                          child: TextButton(
                                            key: const ValueKey(
                                              'onboarding-skip-btn',
                                            ),
                                            onPressed: widget.onComplete,
                                            style: TextButton.styleFrom(
                                              foregroundColor:
                                                  colors.textSecondary,
                                              minimumSize: const Size(0, 32),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                              ),
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            child: Text(
                                              skipLabel,
                                              style: BriskType.caption(
                                                isPersian: isRtl,
                                                color: colors.textSecondary,
                                                weight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Spacer(),
                                  AnimatedSwitcher(
                                    duration: switchDuration,
                                    switchInCurve: BriskCurves.emphasized,
                                    switchOutCurve: Curves.easeInCubic,
                                    layoutBuilder:
                                        (currentChild, previousChildren) =>
                                            Stack(
                                      alignment: AlignmentDirectional.centerStart,
                                      children: [
                                        ...previousChildren,
                                        ?currentChild,
                                      ],
                                    ),
                                    transitionBuilder: (child, anim) {
                                      if (!motionEnabled) return child;
                                      final dir = (isRtl ? -1.0 : 1.0) *
                                          _lastDirection;
                                      final slide = Tween<Offset>(
                                        begin: Offset(dir * 0.04, 0),
                                        end: Offset.zero,
                                      ).animate(anim);
                                      return FadeTransition(
                                        opacity: anim,
                                        child: SlideTransition(
                                          position: slide,
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: AnimatedBuilder(
                                      key: ValueKey(
                                        'desk-copy-${chapter.kind.name}-$isRtl',
                                      ),
                                      animation: _stageController,
                                      builder: (context, _) {
                                        final raw = motionEnabled
                                            ? _stageController.value
                                            : 1.0;
                                        final titleT =
                                            _intervalProgress(raw, 0.08, 0.50);
                                        final bodyT =
                                            _intervalProgress(raw, 0.18, 0.66);
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _StaggeredCopyBlock(
                                              progress: titleT,
                                              motionEnabled: motionEnabled,
                                              child: Text(
                                                chapter.title(isRtl),
                                                style: TextStyle(
                                                  fontFamily:
                                                      BriskType.fontFamily,
                                                  fontSize: chapter.kind ==
                                                          _OnboardingChapterKind
                                                              .brand
                                                      ? 34
                                                      : 28,
                                                  fontWeight: FontWeight.w700,
                                                  height: isRtl ? 1.38 : 1.15,
                                                  letterSpacing:
                                                      isRtl ? 0.0 : -0.6,
                                                  color: colors.textPrimary,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            _StaggeredCopyBlock(
                                              progress: bodyT,
                                              motionEnabled: motionEnabled,
                                              child: Text(
                                                chapter.body(isRtl),
                                                style: BriskType.body(
                                                  isPersian: isRtl,
                                                  color: colors.textSecondary,
                                                ).copyWith(fontSize: 15),
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                  const Spacer(),
                                  // Bottom bar: progress pills + optional quiet Back + ONE clear CTA
                                  Row(
                                    children: [
                                      _StepDotIndicator(
                                        count: _kOnboardingChapters.length,
                                        currentIndex: _page,
                                        accent: colors.brandPrimary,
                                        inactiveColor: colors.borderStrong,
                                        duration: fastDuration,
                                        onTap: _goToPage,
                                      ),
                                      const Spacer(),
                                      if (_page > 0) ...[
                                        TextButton(
                                          key: const ValueKey(
                                            'onboarding-back-btn',
                                          ),
                                          onPressed: _previous,
                                          style: TextButton.styleFrom(
                                            foregroundColor:
                                                colors.textSecondary,
                                            minimumSize: const Size(0, 42),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                            ),
                                          ),
                                          child: Text(
                                            backLabel,
                                            style: BriskType.labelStrong(
                                              isPersian: isRtl,
                                              color: colors.textSecondary,
                                              weight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      FilledButton(
                                        key: const ValueKey(
                                          'onboarding-primary-cta',
                                        ),
                                        onPressed: _nextOrFinish,
                                        style: FilledButton.styleFrom(
                                          backgroundColor: colors.brandPrimary,
                                          foregroundColor:
                                              colors.brandOnPrimary,
                                          elevation: 0,
                                          minimumSize: const Size(124, 42),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 22,
                                            vertical: 12,
                                          ),
                                          shape: const RoundedRectangleBorder(
                                            borderRadius: BriskRadius.md,
                                          ),
                                        ),
                                        child: Text(
                                          primaryLabel,
                                          style: BriskType.labelStrong(
                                            isPersian: isRtl,
                                            color: colors.brandOnPrimary,
                                          ),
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
          ],
        ),
      ),
    );
  }
}

double _intervalProgress(double value, double start, double end) {
  if (value <= start) return 0.0;
  if (value >= end) return 1.0;
  return BriskCurves.emphasized.transform((value - start) / (end - start));
}

class _StaggeredCopyBlock extends StatelessWidget {
  const _StaggeredCopyBlock({
    required this.progress,
    required this.motionEnabled,
    required this.child,
  });

  final double progress;
  final bool motionEnabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!motionEnabled || progress >= 1.0) return child;
    final p = progress.clamp(0.0, 1.0);
    return Opacity(
      opacity: p,
      child: Transform.translate(
        offset: Offset(0, 10.0 * (1.0 - p)),
        child: child,
      ),
    );
  }
}

/// Theme-adaptive architectural canvas for each of the 3 onboarding chapters.
/// Zero stock JPGs, zero blur, zero glow.
class _ChapterArtworkCanvas extends StatelessWidget {
  const _ChapterArtworkCanvas({
    required this.kind,
    required this.progress,
    required this.colors,
  });

  final _OnboardingChapterKind kind;
  final double progress;
  final BriskColors colors;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    return AspectRatio(
      aspectRatio: 1.0,
      child: switch (kind) {
        _OnboardingChapterKind.brand => _BrandChapterVisual(
            progress: p,
            colors: colors,
          ),
        _OnboardingChapterKind.privacy => CustomPaint(
            painter: _PrivacyBlueprintPainter(
              progress: BriskCurves.emphasized.transform(p),
              colors: colors,
            ),
            child: const SizedBox.expand(),
          ),
        _OnboardingChapterKind.calls => CustomPaint(
            painter: _DevicesCallsBlueprintPainter(
              progress: BriskCurves.emphasized.transform(p),
              colors: colors,
            ),
            child: const SizedBox.expand(),
          ),
      },
    );
  }
}

class _BrandChapterVisual extends StatelessWidget {
  const _BrandChapterVisual({
    required this.progress,
    required this.colors,
  });

  final double progress;
  final BriskColors colors;

  @override
  Widget build(BuildContext context) {
    final drawT = Curves.easeInOutCubic.transform(progress);
    final frameT = BriskCurves.emphasized.transform((progress * 1.4).clamp(0.0, 1.0));
    return CustomPaint(
      painter: _ArchitecturalRingsPainter(
        progress: frameT,
        colors: colors,
      ),
      child: Center(
        child: Container(
          width: 144,
          height: 144,
          decoration: BoxDecoration(
            color: colors.surface1,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: colors.borderSubtle, width: 1.2),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(24),
          child: BriskLogoReveal(
            progress: drawT,
            size: 92,
          ),
        ),
      ),
    );
  }
}

class _ArchitecturalRingsPainter extends CustomPainter {
  const _ArchitecturalRingsPainter({
    required this.progress,
    required this.colors,
  });

  final double progress;
  final BriskColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = math.min(size.width, size.height) * 0.46;
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final spec in const [
      (ratio: 0.62, alpha: 0.65),
      (ratio: 0.80, alpha: 0.42),
      (ratio: 0.98, alpha: 0.24),
    ]) {
      final r = maxR * spec.ratio * (0.94 + 0.06 * progress);
      linePaint.color = colors.borderStrong.withValues(alpha: spec.alpha * progress);
      canvas.drawCircle(center, r, linePaint);
    }

    // Crisp architectural axis hairlines
    final tickPaint = Paint()
      ..color = colors.borderStrong.withValues(alpha: 0.45 * progress)
      ..strokeWidth = 1.0;
    final r = maxR * 0.98;
    const tick = 8.0;
    canvas.drawLine(
      Offset(center.dx, center.dy - r - tick),
      Offset(center.dx, center.dy - r + tick),
      tickPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy + r - tick),
      Offset(center.dx, center.dy + r + tick),
      tickPaint,
    );
    canvas.drawLine(
      Offset(center.dx - r - tick, center.dy),
      Offset(center.dx - r + tick, center.dy),
      tickPaint,
    );
    canvas.drawLine(
      Offset(center.dx + r - tick, center.dy),
      Offset(center.dx + r + tick, center.dy),
      tickPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ArchitecturalRingsPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.colors != colors;
}

/// Architectural vector scene for Chapter 2 ("Private by default"):
/// encrypted chat bubble pair + geometric verification shield & lock lines.
class _PrivacyBlueprintPainter extends CustomPainter {
  const _PrivacyBlueprintPainter({
    required this.progress,
    required this.colors,
  });

  final double progress;
  final BriskColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final t = progress.clamp(0.0, 1.0);

    // Subtle architectural grid frame
    final frameRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy), width: s * 0.86, height: s * 0.80),
      Radius.circular(s * 0.08),
    );
    canvas.drawRRect(
      frameRect,
      Paint()..color = colors.surface1,
    );
    canvas.drawRRect(
      frameRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = colors.borderSubtle,
    );

    // Incoming message card (physically left)
    final inT = (t / 0.55).clamp(0.0, 1.0);
    final inShift = (1.0 - inT) * s * 0.04;
    final inRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(cx - s * 0.34, cy - s * 0.27 + inShift, s * 0.44, s * 0.16),
      topLeft: Radius.circular(s * 0.04),
      topRight: Radius.circular(s * 0.04),
      bottomRight: Radius.circular(s * 0.04),
      bottomLeft: Radius.circular(s * 0.015),
    );
    canvas.drawRRect(
      inRect,
      Paint()..color = colors.surface2.withValues(alpha: inT),
    );
    canvas.drawRRect(
      inRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = colors.borderSubtle.withValues(alpha: inT),
    );
    _drawLineBar(
      canvas,
      Offset(inRect.left + s * 0.04, inRect.top + s * 0.055),
      s * 0.26 * inT,
      colors.textSecondary.withValues(alpha: 0.45 * inT),
    );
    _drawLineBar(
      canvas,
      Offset(inRect.left + s * 0.04, inRect.top + s * 0.10),
      s * 0.17 * inT,
      colors.textMuted.withValues(alpha: 0.35 * inT),
    );

    // Outgoing message card (physically right, brand accent)
    final outT = ((t - 0.18) / 0.55).clamp(0.0, 1.0);
    final outShift = (1.0 - outT) * s * 0.04;
    final outRect = RRect.fromRectAndCorners(
      Rect.fromLTWH(cx - s * 0.08, cy + s * 0.11 + outShift, s * 0.42, s * 0.16),
      topLeft: Radius.circular(s * 0.04),
      topRight: Radius.circular(s * 0.04),
      bottomLeft: Radius.circular(s * 0.04),
      bottomRight: Radius.circular(s * 0.015),
    );
    canvas.drawRRect(
      outRect,
      Paint()..color = colors.bubbleOutgoing.withValues(alpha: outT),
    );
    _drawLineBar(
      canvas,
      Offset(outRect.left + s * 0.04, outRect.top + s * 0.055),
      s * 0.24 * outT,
      colors.bubbleOutgoingText.withValues(alpha: 0.85 * outT),
    );
    _drawLineBar(
      canvas,
      Offset(outRect.left + s * 0.04, outRect.top + s * 0.10),
      s * 0.15 * outT,
      colors.bubbleOutgoingMeta.withValues(alpha: 0.65 * outT),
    );

    // Centered E2EE shield crest bridging the conversation
    final shieldT = ((t - 0.28) / 0.72).clamp(0.0, 1.0);
    final shieldScale = 0.88 + 0.12 * shieldT;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(shieldScale, shieldScale);

    final badgeR = s * 0.13;
    canvas.drawCircle(
      Offset.zero,
      badgeR,
      Paint()..color = colors.surface1.withValues(alpha: shieldT),
    );
    canvas.drawCircle(
      Offset.zero,
      badgeR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = colors.brandPrimary.withValues(alpha: shieldT),
    );

    // Crisp shield path inside crest
    final shieldPath = Path()
      ..moveTo(0, -s * 0.068)
      ..lineTo(s * 0.056, -s * 0.044)
      ..lineTo(s * 0.056, s * 0.004)
      ..cubicTo(s * 0.056, s * 0.042, s * 0.028, s * 0.062, 0, s * 0.074)
      ..cubicTo(-s * 0.028, s * 0.062, -s * 0.056, s * 0.042, -s * 0.056, s * 0.004)
      ..lineTo(-s * 0.056, -s * 0.044)
      ..close();
    canvas.drawPath(
      shieldPath,
      Paint()..color = colors.brandSubtle.withValues(alpha: shieldT),
    );
    canvas.drawPath(
      shieldPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeJoin = StrokeJoin.round
        ..color = colors.brandPrimary.withValues(alpha: shieldT),
    );

    // Animated check mark inside shield
    final checkT = ((t - 0.55) / 0.45).clamp(0.0, 1.0);
    if (checkT > 0.0) {
      final checkPath = Path()
        ..moveTo(-s * 0.024, s * 0.004)
        ..lineTo(-s * 0.005, s * 0.024)
        ..lineTo(s * 0.028, -s * 0.016);
      for (final metric in checkPath.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * checkT),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = colors.brandText,
        );
      }
    }

    canvas.restore();
  }

  void _drawLineBar(Canvas canvas, Offset start, double width, Color color) {
    if (width <= 0.5) return;
    canvas.drawLine(
      start,
      Offset(start.dx + width, start.dy),
      Paint()
        ..color = color
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PrivacyBlueprintPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.colors != colors;
}

/// Architectural vector scene for Chapter 3 ("Calls on every device"):
/// desktop frame + mobile frame + clean synced waveform arc.
class _DevicesCallsBlueprintPainter extends CustomPainter {
  const _DevicesCallsBlueprintPainter({
    required this.progress,
    required this.colors,
  });

  final double progress;
  final BriskColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final t = progress.clamp(0.0, 1.0);

    // Desktop frame (left-center)
    final deskT = (t / 0.6).clamp(0.0, 1.0);
    final deskRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        cx - s * 0.42,
        cy - s * 0.28 + (1.0 - deskT) * s * 0.03,
        s * 0.62,
        s * 0.44,
      ),
      Radius.circular(s * 0.045),
    );
    canvas.drawRRect(
      deskRect,
      Paint()..color = colors.surface1.withValues(alpha: deskT),
    );
    canvas.drawRRect(
      deskRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = colors.borderStrong.withValues(alpha: deskT),
    );

    // Desktop window header bar + dots
    final barY = deskRect.top + s * 0.075;
    canvas.drawLine(
      Offset(deskRect.left, barY),
      Offset(deskRect.right, barY),
      Paint()
        ..strokeWidth = 1.0
        ..color = colors.borderSubtle.withValues(alpha: deskT),
    );
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        Offset(deskRect.left + s * 0.05 + i * s * 0.032, deskRect.top + s * 0.038),
        s * 0.008,
        Paint()..color = colors.borderStrong.withValues(alpha: deskT),
      );
    }

    // Crisp waveform bars inside desktop call stage
    final waveT = ((t - 0.22) / 0.78).clamp(0.0, 1.0);
    const barHeights = [0.22, 0.52, 0.84, 0.42, 0.72, 0.34, 0.58];
    final waveCenterY = deskRect.top + s * 0.255;
    final startX = deskRect.left + s * 0.10;
    final gap = s * 0.052;
    for (var i = 0; i < barHeights.length; i++) {
      final barAppear = ((waveT * barHeights.length - i * 0.45).clamp(0.0, 1.0));
      final h = s * 0.14 * barHeights[i] * barAppear;
      if (h <= 0.5) continue;
      final x = startX + i * gap;
      canvas.drawLine(
        Offset(x, waveCenterY - h * 0.5),
        Offset(x, waveCenterY + h * 0.5),
        Paint()
          ..color = (i == 2 || i == 4 ? colors.brandPrimary : colors.glacierAccent)
              .withValues(alpha: barAppear)
          ..strokeWidth = s * 0.018
          ..strokeCap = StrokeCap.round,
      );
    }

    // Mobile handset frame overlapping bottom-right
    final mobT = ((t - 0.20) / 0.65).clamp(0.0, 1.0);
    final mobRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        cx + s * 0.10,
        cy - s * 0.06 + (1.0 - mobT) * s * 0.04,
        s * 0.30,
        s * 0.42,
      ),
      Radius.circular(s * 0.055),
    );
    canvas.drawRRect(
      mobRect,
      Paint()..color = colors.surface1.withValues(alpha: mobT),
    );
    canvas.drawRRect(
      mobRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = colors.brandPrimary.withValues(alpha: mobT),
    );

    // Subtle speaker notch + incoming/outgoing pills inside mobile frame
    canvas.drawLine(
      Offset(mobRect.center.dx - s * 0.035, mobRect.top + s * 0.04),
      Offset(mobRect.center.dx + s * 0.035, mobRect.top + s * 0.04),
      Paint()
        ..color = colors.borderStrong.withValues(alpha: mobT)
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Active green status pill inside mobile call view
    final callBadgeCenter = Offset(mobRect.center.dx, mobRect.top + s * 0.165);
    canvas.drawCircle(
      callBadgeCenter,
      s * 0.052,
      Paint()..color = colors.brandSubtle.withValues(alpha: mobT),
    );
    canvas.drawCircle(
      callBadgeCenter,
      s * 0.022,
      Paint()..color = colors.statusOnline.withValues(alpha: mobT),
    );

    // Bottom call control pill inside mobile frame
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(mobRect.center.dx, mobRect.bottom - s * 0.085),
        width: s * 0.18,
        height: s * 0.065,
      ),
      Radius.circular(s * 0.032),
    );
    canvas.drawRRect(
      pillRect,
      Paint()..color = colors.brandPrimary.withValues(alpha: mobT),
    );
  }

  @override
  bool shouldRepaint(covariant _DevicesCallsBlueprintPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.colors != colors;
}

class _StepDotIndicator extends StatelessWidget {
  const _StepDotIndicator({
    required this.count,
    required this.currentIndex,
    required this.accent,
    required this.inactiveColor,
    required this.duration,
    required this.onTap,
  });

  final int count;
  final int currentIndex;
  final Color accent;
  final Color inactiveColor;
  final Duration duration;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedContainer(
                duration: duration,
                curve: BriskCurves.emphasized,
                width: i == currentIndex ? 22 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == currentIndex
                      ? accent
                      : inactiveColor.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Shared compact language toggle & 8-theme preset switcher for Onboarding and
/// Login screens so utility controls stay consistent and honest.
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

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final colors = context.briskColors;
    final fill = colors.surface2;
    final border = colors.borderSubtle;
    final fg = colors.textSecondary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: s.languageToggle,
          child: Material(
            color: fill,
            borderRadius: BriskRadius.sm,
            child: InkWell(
              borderRadius: BriskRadius.sm,
              onTap: controller.toggleLanguage,
              child: Container(
                height: 32,
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
                decoration: BoxDecoration(
                  borderRadius: BriskRadius.sm,
                  border: Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.languages, size: 14, color: fg),
                    const SizedBox(width: 5),
                    Text(
                      s.isRtl ? 'EN' : 'فا',
                      style: BriskType.micro(
                        isPersian: !s.isRtl,
                        color: colors.textPrimary,
                        weight: FontWeight.w600,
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
          color: colors.elevated,
          surfaceTintColor: Colors.transparent,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BriskRadius.md,
            side: BorderSide(color: colors.borderSubtle),
          ),
          onSelected: controller.setThemePreset,
          itemBuilder: (context) => [
            for (final preset in BriskThemePreset.values)
              PopupMenuItem<BriskThemePreset>(
                value: preset,
                height: 38,
                child: Row(
                  children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: BriskColors.forPreset(preset, controller.accent)
                            .canvas,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: controller.themePreset == preset
                              ? colors.brandPrimary
                              : colors.borderStrong,
                          width: controller.themePreset == preset ? 2 : 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        preset.labelFor(s.isRtl),
                        style: BriskType.bodyCompact(
                          isPersian: s.isRtl,
                          color: colors.textPrimary,
                          weight: controller.themePreset == preset
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (controller.themePreset == preset)
                      Icon(LucideIcons.check, size: 15, color: colors.brandText),
                  ],
                ),
              ),
          ],
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BriskRadius.sm,
              border: Border.all(color: border),
            ),
            child: Icon(
              isDark ? LucideIcons.moon : LucideIcons.sun,
              size: 14,
              color: fg,
            ),
          ),
        ),
      ],
    );
  }
}
