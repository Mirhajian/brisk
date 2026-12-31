import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import '../../services/matrix_service.dart';
import '../../state/app_controller.dart';
import 'brisk_icons.dart' as icons;
import 'motion.dart';

/// Semantic connectivity state rendered by [BriskConnectivityIcon].
enum BriskConnectivityStatus {
  connected,
  connecting,
  reconnecting,
  slow,
  retrying,
  error,
  offline,
}

/// Maps [SyncConnectionState] from the Matrix service to a visual status.
BriskConnectivityStatus connectivityStatusForSync(SyncConnectionState state) {
  return switch (state) {
    SyncConnectionState.syncing => BriskConnectivityStatus.connected,
    SyncConnectionState.connecting => BriskConnectivityStatus.connecting,
    SyncConnectionState.error => BriskConnectivityStatus.error,
    SyncConnectionState.disconnected => BriskConnectivityStatus.offline,
  };
}

/// Animated geometric connectivity indicator for status headers and popovers.
///
/// Shares rendering with `brisk_icons.dart` so header badges and popovers stay
/// visually identical.
class BriskConnectivityIcon extends StatelessWidget {
  const BriskConnectivityIcon({
    super.key,
    required this.status,
    this.size = 24,
    this.animate = true,
    this.color,
  });

  final BriskConnectivityStatus status;
  final double size;
  final bool animate;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final mapped = switch (status) {
      BriskConnectivityStatus.connected => icons.BriskConnStatus.connected,
      BriskConnectivityStatus.connecting => icons.BriskConnStatus.connecting,
      BriskConnectivityStatus.reconnecting => icons.BriskConnStatus.reconnecting,
      BriskConnectivityStatus.slow => icons.BriskConnStatus.slow,
      BriskConnectivityStatus.retrying => icons.BriskConnStatus.retrying,
      BriskConnectivityStatus.error => icons.BriskConnStatus.error,
      BriskConnectivityStatus.offline => icons.BriskConnStatus.offline,
    };

    return icons.BriskConnectivityIcon(
      status: mapped,
      size: size,
      color: color,
      animate: animate,
    );
  }
}

/// Shows a sleek frosted liquid-glass status popover near [anchor] describing
/// live server health, latency signal bars, encryption state, and a quick
/// reconnect control.
Future<void> showConnectionStatusPopover({
  required BuildContext context,
  required Offset anchor,
  required AppController controller,
}) {
  final animate = BriskMotion.isEnabled(
    context,
    settingEnabled: controller.animationsEnabled,
  );
  final media = MediaQuery.of(context);
  final openBelow = anchor.dy < media.size.height * 0.58;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: controller.strings.isRtl
        ? 'بستن وضعیت اتصال'
        : 'Dismiss connection status',
    barrierColor: Colors.transparent,
    transitionDuration: animate ? BriskDurations.panel : Duration.zero,
    pageBuilder: (dialogContext, _, _) {
      return _ConnectionPopoverOverlay(
        anchor: anchor,
        openBelow: openBelow,
        controller: controller,
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      if (!animate) return child;
      final isReversing = animation.status == AnimationStatus.reverse;
      final fadeCurve =
          isReversing ? Curves.easeInCubic.flipped : BriskCurves.easeOut;
      final springCurve = isReversing
          ? Curves.easeInCubic.flipped
          : const Cubic(0.22, 1.08, 0.36, 1.0);

      final screen = MediaQuery.of(dialogContext).size;
      final pad = MediaQuery.of(dialogContext).padding;
      final cardW = _ConnectionPopoverOverlay.resolveCardWidth(screen, pad);
      final left = _ConnectionPopoverOverlay.resolveLeft(anchor, screen, pad, cardW);
      final relX = (((anchor.dx - left) / cardW) * 2.0 - 1.0).clamp(-0.92, 0.92);

      return FadeTransition(
        opacity: animation.drive(CurveTween(curve: fadeCurve)),
        child: SlideTransition(
          position: animation.drive(
            Tween<Offset>(
              begin: Offset(0, openBelow ? -0.045 : 0.045),
              end: Offset.zero,
            ).chain(CurveTween(curve: springCurve)),
          ),
          child: ScaleTransition(
            scale: animation.drive(
              Tween<double>(begin: 0.93, end: 1.0).chain(
                CurveTween(curve: springCurve),
              ),
            ),
            alignment: Alignment(relX, openBelow ? -1.0 : 1.0),
            child: child,
          ),
        ),
      );
    },
  );
}

class _ConnectionPopoverOverlay extends StatelessWidget {
  const _ConnectionPopoverOverlay({
    required this.anchor,
    required this.openBelow,
    required this.controller,
  });

  static const double _preferredWidth = 304;
  static const double _edgeMargin = 12;

  final Offset anchor;
  final bool openBelow;
  final AppController controller;

  static double resolveCardWidth(Size screen, EdgeInsets padding) {
    final available = screen.width - padding.left - padding.right - _edgeMargin * 2;
    return math.min(_preferredWidth, math.max(220.0, available));
  }

  static double resolveLeft(
    Offset anchor,
    Size screen,
    EdgeInsets padding,
    double cardWidth,
  ) {
    final minLeft = padding.left + _edgeMargin;
    final maxLeft =
        math.max(minLeft, screen.width - padding.right - _edgeMargin - cardWidth);
    return (anchor.dx - cardWidth / 2).clamp(minLeft, maxLeft);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screen = media.size;
    final padding = media.padding;
    final cardWidth = resolveCardWidth(screen, padding);
    final left = resolveLeft(anchor, screen, padding, cardWidth);

    final topEdge = openBelow
        ? (anchor.dy + 10)
            .clamp(padding.top + _edgeMargin, screen.height - padding.bottom - _edgeMargin)
        : null;
    final bottomEdge = openBelow
        ? null
        : (screen.height - anchor.dy + 10)
            .clamp(padding.bottom + _edgeMargin, screen.height - padding.top - _edgeMargin);
    final maxHeight = openBelow
        ? math.max(140.0, screen.height - padding.bottom - _edgeMargin - topEdge!)
        : math.max(140.0, screen.height - padding.top - _edgeMargin - bottomEdge!);

    return Stack(
      children: [
        Positioned(
          left: left,
          top: topEdge,
          bottom: bottomEdge,
          width: cardWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Material(
              type: MaterialType.transparency,
              child: _ConnectionPopoverCard(controller: controller),
            ),
          ),
        ),
      ],
    );
  }
}

enum _ProbeState { idle, probing, ok, slow, failed }

class _ConnectionPopoverCard extends StatefulWidget {
  const _ConnectionPopoverCard({required this.controller});

  final AppController controller;

  @override
  State<_ConnectionPopoverCard> createState() => _ConnectionPopoverCardState();
}

class _ConnectionPopoverCardState extends State<_ConnectionPopoverCard> {
  _ProbeState _probeState = _ProbeState.idle;
  int? _latencyMs;
  bool _isReconnecting = false;

  String get _activeHomeserver =>
      widget.controller.session?.homeserverUrl ??
      widget.controller.defaultHomeserverUrl;

  @override
  void initState() {
    super.initState();
    unawaited(_probeServer(_activeHomeserver));
  }

  Future<void> _probeServer(String homeserverUrl) async {
    if (_probeState == _ProbeState.probing) return;

    final trimmed = homeserverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse('$trimmed/_matrix/client/versions');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      if (mounted) {
        setState(() {
          _probeState = _ProbeState.failed;
          _latencyMs = null;
        });
      }
      return;
    }

    if (mounted) {
      setState(() => _probeState = _ProbeState.probing);
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final stopwatch = Stopwatch()..start();
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(const Duration(seconds: 5));
      await response.drain<void>().timeout(const Duration(seconds: 3));
      stopwatch.stop();
      if (!mounted) return;

      final ms = stopwatch.elapsedMilliseconds;
      final code = response.statusCode;
      if (code >= 200 && code < 300) {
        setState(() {
          _latencyMs = ms;
          _probeState = ms > 650 ? _ProbeState.slow : _ProbeState.ok;
        });
      } else {
        setState(() {
          _latencyMs = ms;
          _probeState = _ProbeState.slow;
        });
      }
    } catch (_) {
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _latencyMs = null;
        _probeState = _ProbeState.failed;
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _reconnect(String homeserverUrl) async {
    if (_isReconnecting) return;
    setState(() => _isReconnecting = true);
    try {
      await Future.wait([
        widget.controller.matrixService.startSync(),
        _probeServer(homeserverUrl),
      ]);
    } catch (_) {
      // Sync stream reflects any resulting error state cleanly.
    } finally {
      if (mounted) {
        setState(() => _isReconnecting = false);
      }
    }
  }

  String _hostLabel(String homeserverUrl) {
    final parsed = Uri.tryParse(homeserverUrl.trim());
    if (parsed != null && parsed.host.isNotEmpty) return parsed.host;
    final stripped = homeserverUrl
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/.*$'), '');
    return stripped.isNotEmpty ? stripped : 'Homeserver';
  }

  int _signalBars(BriskConnectivityStatus status) {
    if (status == BriskConnectivityStatus.offline ||
        status == BriskConnectivityStatus.error ||
        _probeState == _ProbeState.failed) {
      return 0;
    }
    final ms = _latencyMs;
    if (ms == null) {
      return switch (status) {
        BriskConnectivityStatus.connected => 3,
        BriskConnectivityStatus.slow => 2,
        BriskConnectivityStatus.connecting ||
        BriskConnectivityStatus.reconnecting ||
        BriskConnectivityStatus.retrying =>
          1,
        BriskConnectivityStatus.error || BriskConnectivityStatus.offline => 0,
      };
    }
    if (ms <= 140) return 4;
    if (ms <= 320) return 3;
    if (ms <= 650) return 2;
    return 1;
  }

  String _friendlyError(String? rawError, bool isRtl) {
    final lower = (rawError ?? '').trim().toLowerCase();
    if (lower == 'timeout' ||
        lower.contains('timeout') ||
        lower.contains('timed out')) {
      return isRtl
          ? 'پاسخ سرور طول کشید. اتصال مجدد را امتحان کنید.'
          : 'The server took too long to respond. Try reconnecting.';
    }
    if (lower == 'tls' ||
        lower.contains('tls') ||
        lower.contains('ssl') ||
        lower.contains('cert') ||
        lower.contains('handshake')) {
      return isRtl
          ? 'اعتبار اتصال امن تأیید نشد.'
          : 'Secure connection could not be verified.';
    }
    if (lower == 'auth' ||
        lower.contains('401') ||
        lower.contains('unauthorized') ||
        lower.contains('token')) {
      return isRtl
          ? 'نشست شما منقضی شده است. دوباره وارد شوید.'
          : 'Your session needs attention. Please sign in again.';
    }
    if (lower == 'server' ||
        lower.contains('500') ||
        lower.contains('502') ||
        lower.contains('503') ||
        lower.contains('504')) {
      return isRtl
          ? 'سرور موقتاً شلوغ است. کمی بعد دوباره تلاش کنید.'
          : 'The server is temporarily busy. Try again shortly.';
    }
    if (lower == 'offline' ||
        lower == 'dns' ||
        lower == 'connection' ||
        lower.contains('socket') ||
        lower.contains('network') ||
        lower.contains('unreachable') ||
        lower.contains('dns') ||
        lower.contains('connection')) {
      return isRtl
          ? 'دسترسی به سرور برقرار نشد. اینترنت را بررسی کنید.'
          : 'Could not reach the server. Check your internet connection.';
    }
    return isRtl
        ? 'همگام‌سازی متوقف شده است. برای تلاش دوباره اتصال مجدد بزنید.'
        : 'Live sync paused right now. Tap Reconnect to resume.';
  }

  Color _accentForStatus(BriskConnectivityStatus status) => switch (status) {
        BriskConnectivityStatus.connected => const Color(0xFF2ECC71),
        BriskConnectivityStatus.connecting => const Color(0xFF4CC3F7),
        BriskConnectivityStatus.reconnecting => const Color(0xFF38BDF8),
        BriskConnectivityStatus.slow => const Color(0xFFE59738),
        BriskConnectivityStatus.retrying => const Color(0xFFF5A524),
        BriskConnectivityStatus.error => const Color(0xFFE86C74),
        BriskConnectivityStatus.offline => const Color(0xFFD98288),
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryText = isDark ? Colors.white : const Color(0xFF151C24);
    final secondaryText =
        isDark ? const Color(0xFFA7BACB) : const Color(0xFF5A6B7C);
    final subtleHairline = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final pillBg = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final s = c.strings;
        final isRtl = s.isRtl;
        final animate = c.animationsEnabled;
        final session = c.session;
        final homeserverUrl = session?.homeserverUrl ?? c.defaultHomeserverUrl;
        final host = _hostLabel(homeserverUrl);

        final baseStatus = connectivityStatusForSync(c.syncState);
        final BriskConnectivityStatus status;
        if (_isReconnecting) {
          status = BriskConnectivityStatus.reconnecting;
        } else if (baseStatus == BriskConnectivityStatus.connected &&
            _probeState == _ProbeState.slow) {
          status = BriskConnectivityStatus.slow;
        } else if (baseStatus == BriskConnectivityStatus.connected &&
            _probeState == _ProbeState.failed) {
          status = BriskConnectivityStatus.retrying;
        } else {
          status = baseStatus;
        }

        final statusColor = _accentForStatus(status);
        final statusTitle = switch (status) {
          BriskConnectivityStatus.connected => isRtl ? 'متصل' : 'Connected',
          BriskConnectivityStatus.reconnecting ||
          BriskConnectivityStatus.retrying =>
            isRtl ? 'در حال همگام‌سازی…' : 'Syncing…',
          BriskConnectivityStatus.connecting =>
            isRtl ? 'در حال اتصال…' : 'Connecting…',
          BriskConnectivityStatus.slow => isRtl ? 'متصل' : 'Connected',
          BriskConnectivityStatus.error =>
            isRtl ? 'مشکل اتصال' : 'Connection Issue',
          BriskConnectivityStatus.offline => isRtl ? 'آفلاین' : 'Offline',
        };

        final subtitleSuffix = isRtl ? 'همگام‌سازی رمزنگاری‌شده' : 'Encrypted sync';
        final bars = _signalBars(status);
        final meterColor = switch (bars) {
          4 || 3 => const Color(0xFF2ECC71),
          2 => const Color(0xFFE59738),
          1 => const Color(0xFFE86C74),
          _ => secondaryText.withValues(alpha: 0.45),
        };

        final latencyValue = _probeState == _ProbeState.probing
            ? '…'
            : _latencyMs != null
                ? '${_latencyMs!} ms'
                : _probeState == _ProbeState.failed
                    ? (isRtl ? 'ناموفق' : 'No reply')
                    : '—';
        final latencyIsLtr = _latencyMs != null || _probeState == _ProbeState.probing;

        final enc = c.encryptionStatus;
        final isVerified = enc?.isCrossSigningReady ?? false;
        final hasEncryption = session != null;
        final encryptionColor = hasEncryption
            ? const Color(0xFF2EA67D)
            : secondaryText;
        final encryptionValue = isVerified
            ? (isRtl ? 'تأییدشده' : 'Verified')
            : hasEncryption
                ? (isRtl ? 'رمزنگاری' : 'Encrypted')
                : 'TLS';

        final serverLabel = switch (status) {
          BriskConnectivityStatus.connected => isRtl ? 'آنلاین' : 'Online',
          BriskConnectivityStatus.slow => isRtl ? 'کند' : 'Slow',
          BriskConnectivityStatus.connecting ||
          BriskConnectivityStatus.reconnecting ||
          BriskConnectivityStatus.retrying =>
            isRtl ? 'همگام' : 'Syncing',
          BriskConnectivityStatus.error || BriskConnectivityStatus.offline =>
            isRtl ? 'قطع' : 'Offline',
        };

        final showNotice = status == BriskConnectivityStatus.error;
        final accountId = session?.userId;

        return Directionality(
          textDirection: s.direction,
          child: BriskGlassSurface(
            borderRadius: BorderRadius.circular(18),
            blurSigma: 22,
            opacity: isDark ? 0.74 : 0.82,
            showSpecularHighlight: true,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 13),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header row with glowing connectivity icon, title, and host subtitle.
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: statusColor.withValues(alpha: isDark ? 0.16 : 0.12),
                          border: Border.all(
                            color: statusColor.withValues(alpha: isDark ? 0.34 : 0.24),
                            width: 0.9,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: BriskConnectivityIcon(
                          status: status,
                          size: 24,
                          animate: animate,
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              statusTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: isRtl ? 0 : -0.2,
                                height: 1.2,
                                color: primaryText,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text.rich(
                              TextSpan(
                                children: [
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.baseline,
                                    baseline: TextBaseline.alphabetic,
                                    child: Directionality(
                                      textDirection: TextDirection.ltr,
                                      child: Text(
                                        host,
                                        style: TextStyle(
                                          fontSize: 11.2,
                                          fontWeight: FontWeight.w500,
                                          color: secondaryText,
                                          height: 1.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  TextSpan(text: ' · $subtitleSuffix'),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.2,
                                color: secondaryText,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Clean 3-part metrics strip: latency meter, encryption, server state.
                  BriskSpringAppear(
                    enabled: animate,
                    delay: const Duration(milliseconds: 35),
                    offset: const Offset(0, 6),
                    initialScale: 0.97,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: subtleHairline, width: 0.8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _MetricTile(
                              label: isRtl ? 'تأخیر' : 'Latency',
                              labelColor: secondaryText,
                              value: latencyValue,
                              valueColor: primaryText,
                              valueIsLtr: latencyIsLtr,
                              leading: _SignalBars(
                                activeBars: bars,
                                activeColor: meterColor,
                                inactiveColor: secondaryText.withValues(alpha: 0.24),
                              ),
                            ),
                          ),
                          _MetricDivider(color: subtleHairline),
                          Expanded(
                            child: _MetricTile(
                              label: isRtl ? 'امنیت' : 'Security',
                              labelColor: secondaryText,
                              value: encryptionValue,
                              valueColor: encryptionColor,
                              leading: icons.BriskLockGlyph(
                                size: 12,
                                color: encryptionColor,
                              ),
                            ),
                          ),
                          _MetricDivider(color: subtleHairline),
                          Expanded(
                            child: _MetricTile(
                              label: isRtl ? 'سرور' : 'Server',
                              labelColor: secondaryText,
                              value: serverLabel,
                              valueColor: primaryText,
                              leading: Container(
                                width: 6.5,
                                height: 6.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (showNotice) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE86C74)
                            .withValues(alpha: isDark ? 0.14 : 0.10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0xFFE86C74).withValues(alpha: 0.30),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        _friendlyError(c.syncError, isRtl),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.2,
                          height: 1.35,
                          color: isDark
                              ? const Color(0xFFFFC1C6)
                              : const Color(0xFF96323C),
                        ),
                      ),
                    ),
                  ],

                  if (accountId != null && accountId.isNotEmpty) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Text(
                          isRtl ? 'حساب' : 'Account',
                          style: TextStyle(
                            fontSize: 11,
                            color: secondaryText,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: isRtl
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                accountId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: primaryText.withValues(alpha: 0.86),
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 11),

                  // Action row: sleek Reconnect pill + compact latency refresh control.
                  Row(
                    children: [
                      Expanded(
                        child: PressScale(
                          enabled: animate && !_isReconnecting,
                          onTap: _isReconnecting
                              ? null
                              : () => _reconnect(homeserverUrl),
                          child: AnimatedContainer(
                            duration: animate ? BriskDurations.fast : Duration.zero,
                            curve: BriskCurves.easeOut,
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  p.accent.withValues(alpha: isDark ? 0.30 : 0.18),
                                  p.accent.withValues(alpha: isDark ? 0.20 : 0.12),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: p.accent.withValues(alpha: isDark ? 0.44 : 0.32),
                                width: 0.9,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_isReconnecting) ...[
                                  SizedBox.square(
                                    dimension: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.8,
                                      color: isDark ? Colors.white : p.accent,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    isRtl ? 'در حال همگام‌سازی…' : 'Syncing…',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? Colors.white : p.accent,
                                    ),
                                  ),
                                ] else ...[
                                  Icon(
                                    LucideIcons.refreshCw,
                                    size: 14,
                                    color: isDark
                                        ? Color.lerp(p.accent, Colors.white, 0.38)!
                                        : p.accent,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    isRtl ? 'اتصال مجدد' : 'Reconnect',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Color.lerp(p.accent, Colors.white, 0.48)!
                                          : p.accent,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      PressScale(
                        enabled: animate && _probeState != _ProbeState.probing,
                        onTap: _probeState == _ProbeState.probing
                            ? null
                            : () => _probeServer(homeserverUrl),
                        child: Tooltip(
                          message: isRtl ? 'بررسی تأخیر' : 'Check latency',
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: subtleHairline, width: 0.9),
                            ),
                            alignment: Alignment.center,
                            child: _probeState == _ProbeState.probing
                                ? SizedBox.square(
                                    dimension: 13,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.7,
                                      color: secondaryText,
                                    ),
                                  )
                                : Icon(
                                    LucideIcons.activity,
                                    size: 15,
                                    color: secondaryText,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MetricDivider extends StatelessWidget {
  const _MetricDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 26,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: color,
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.labelColor,
    required this.value,
    required this.valueColor,
    required this.leading,
    this.valueIsLtr = false,
  });

  final String label;
  final Color labelColor;
  final String value;
  final Color valueColor;
  final Widget leading;
  final bool valueIsLtr;

  @override
  Widget build(BuildContext context) {
    final textWidget = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11.2,
        fontWeight: FontWeight.w600,
        height: 1.2,
        color: valueColor,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            leading,
            const SizedBox(width: 4),
            Flexible(
              child: valueIsLtr
                  ? Directionality(
                      textDirection: TextDirection.ltr,
                      child: textWidget,
                    )
                  : textWidget,
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            height: 1.1,
            color: labelColor,
          ),
        ),
      ],
    );
  }
}

class _SignalBars extends StatelessWidget {
  const _SignalBars({
    required this.activeBars,
    required this.activeColor,
    required this.inactiveColor,
  });

  final int activeBars;
  final Color activeColor;
  final Color inactiveColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(14, 11),
      painter: _SignalBarsPainter(
        activeBars: activeBars,
        activeColor: activeColor,
        inactiveColor: inactiveColor,
      ),
    );
  }
}

class _SignalBarsPainter extends CustomPainter {
  const _SignalBarsPainter({
    required this.activeBars,
    required this.activeColor,
    required this.inactiveColor,
  });

  final int activeBars;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    const barCount = 4;
    const heights = [0.34, 0.55, 0.77, 1.0];
    final barW = size.width * 0.17;
    final gap = (size.width - barW * barCount) / (barCount - 1);
    final radius = Radius.circular(barW * 0.45);

    for (var i = 0; i < barCount; i++) {
      final h = size.height * heights[i];
      final left = i * (barW + gap);
      final top = size.height - h;
      final paint = Paint()
        ..color = i < activeBars ? activeColor : inactiveColor
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, top, barW, h), radius),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SignalBarsPainter oldDelegate) =>
      oldDelegate.activeBars != activeBars ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor;
}
