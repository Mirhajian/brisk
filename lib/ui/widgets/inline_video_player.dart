import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_win/video_player_win.dart';

import '../../services/file_opener_service.dart';
import '../../services/secure_media_temp.dart';
import '../design/design_system.dart';
import 'voice_message_widgets.dart' show formatBriskMediaDuration;

/// Immutable playback snapshot for [BriskVideoController].
@immutable
class BriskVideoPlaybackState {
  const BriskVideoPlaybackState({
    this.isInitialized = false,
    this.isPlaying = false,
    this.isBuffering = false,
    this.isMuted = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.aspectRatio = 16 / 9,
    this.hasError = false,
    this.errorDescription,
  });

  final bool isInitialized;
  final bool isPlaying;
  final bool isBuffering;
  final bool isMuted;
  final Duration position;
  final Duration duration;
  final double aspectRatio;
  final bool hasError;
  final String? errorDescription;

  BriskVideoPlaybackState copyWith({
    bool? isInitialized,
    bool? isPlaying,
    bool? isBuffering,
    bool? isMuted,
    Duration? position,
    Duration? duration,
    double? aspectRatio,
    bool? hasError,
    String? errorDescription,
  }) =>
      BriskVideoPlaybackState(
        isInitialized: isInitialized ?? this.isInitialized,
        isPlaying: isPlaying ?? this.isPlaying,
        isBuffering: isBuffering ?? this.isBuffering,
        isMuted: isMuted ?? this.isMuted,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        aspectRatio: aspectRatio ?? this.aspectRatio,
        hasError: hasError ?? this.hasError,
        errorDescription: errorDescription ?? this.errorDescription,
      );
}

/// Platform-agnostic video controller contract so macOS/Android (`video_player`),
/// Windows (`video_player_win` via Media Foundation), and headless widget tests
/// share identical playback and cleanup behavior.
abstract class BriskVideoController extends ChangeNotifier {
  BriskVideoPlaybackState get state;

  Future<void> initialize();

  Future<void> play();

  Future<void> pause();

  Future<void> seekTo(Duration position);

  Future<void> setMuted(bool muted);

  Widget buildVideoSurface(BuildContext context);

  Future<void> disposeController();
}

/// Factory creating a [BriskVideoController] for an ephemeral decrypted [File].
typedef BriskVideoControllerFactory = BriskVideoController Function(File file);

/// Default `video_player` adapter (macOS, Android, iOS, Linux).
class StandardVideoPlayerAdapter extends BriskVideoController {
  StandardVideoPlayerAdapter(File file)
      : _controller = VideoPlayerController.file(file) {
    _controller.addListener(_onValueChanged);
  }

  final VideoPlayerController _controller;
  bool _muted = false;
  bool _disposed = false;

  void _onValueChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  BriskVideoPlaybackState get state {
    final v = _controller.value;
    final rawRatio = v.aspectRatio;
    final safeRatio =
        (rawRatio.isFinite && rawRatio > 0.1) ? rawRatio : (16 / 9);
    return BriskVideoPlaybackState(
      isInitialized: v.isInitialized,
      isPlaying: v.isPlaying,
      isBuffering: v.isBuffering,
      isMuted: _muted || v.volume <= 0.001,
      position: v.position,
      duration: v.duration,
      aspectRatio: safeRatio,
      hasError: v.hasError,
      errorDescription: v.errorDescription,
    );
  }

  @override
  Future<void> initialize() async {
    await _controller.initialize();
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> setMuted(bool muted) async {
    _muted = muted;
    await _controller.setVolume(muted ? 0.0 : 1.0);
    if (!_disposed) notifyListeners();
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    return VideoPlayer(_controller);
  }

  @override
  Future<void> disposeController() async {
    if (_disposed) return;
    _disposed = true;
    _controller.removeListener(_onValueChanged);
    await _controller.dispose();
    super.dispose();
  }
}

/// Windows Media Foundation adapter backed by `video_player_win`.
///
/// Note: Windows runtime playback remains unverified until tested directly on
/// a Windows host with Media Foundation decoders installed.
class WindowsVideoPlayerAdapter extends BriskVideoController {
  WindowsVideoPlayerAdapter(File file)
      : _controller = WinVideoPlayerController.file(file) {
    _controller.addListener(_onValueChanged);
  }

  final WinVideoPlayerController _controller;
  bool _muted = false;
  bool _disposed = false;

  void _onValueChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  BriskVideoPlaybackState get state {
    final v = _controller.value;
    final rawRatio = v.aspectRatio;
    final safeRatio =
        (rawRatio.isFinite && rawRatio > 0.1) ? rawRatio : (16 / 9);
    return BriskVideoPlaybackState(
      isInitialized: v.isInitialized,
      isPlaying: v.isPlaying,
      isBuffering: v.isBuffering,
      isMuted: _muted || v.volume <= 0.001,
      position: v.position,
      duration: v.duration,
      aspectRatio: safeRatio,
      hasError: v.hasError,
      errorDescription: v.errorDescription,
    );
  }

  @override
  Future<void> initialize() async {
    await _controller.initialize();
    if (_controller.value.hasError || !_controller.value.isInitialized) {
      throw StateError(
        _controller.value.errorDescription ?? 'Windows video decode failed',
      );
    }
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> setMuted(bool muted) async {
    _muted = muted;
    await _controller.setVolume(muted ? 0.0 : 1.0);
    if (!_disposed) notifyListeners();
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    return WinVideoPlayer(_controller);
  }

  @override
  Future<void> disposeController() async {
    if (_disposed) return;
    _disposed = true;
    _controller.removeListener(_onValueChanged);
    await _controller.dispose();
    super.dispose();
  }
}

/// Default platform controller factory routing Windows to `video_player_win`
/// (Media Foundation) and macOS/Android/iOS to `video_player`.
BriskVideoController defaultBriskVideoControllerFactory(File file) {
  if (!kIsWeb && Platform.isWindows) {
    return WindowsVideoPlayerAdapter(file);
  }
  return StandardVideoPlayerAdapter(file);
}

/// Inline video message player that stays idle on thumbnail/BlurHash until the
/// user explicitly taps Play (never auto-downloads or auto-plays).
///
/// On Play:
/// 1. Loads decrypted bytes via [onLoadBytes].
/// 2. Writes bytes into an ephemeral owner-only [SecureMediaTempRegistry] file.
/// 3. Initializes `video_player` (or `video_player_win` on Windows) inline with
///    play/pause, mute/unmute, seek slider, and fullscreen toggle.
/// 4. If decoding fails (unsupported container/codec), offers a clean inline
///    `"Open with system player"` / `"باز کردن با پخش‌کننده سیستم"` button
///    backed by [BriskFileOpener].
/// 5. Automatically scrubs and deletes the ephemeral temp file on dispose.
///
/// Zero `BackdropFilter`, full EN/FA + RTL support.
class BriskInlineVideoPlayer extends StatefulWidget {
  const BriskInlineVideoPlayer({
    super.key,
    required this.onLoadBytes,
    required this.accountId,
    required this.roomId,
    required this.filename,
    this.mimeType = 'video/mp4',
    this.duration = Duration.zero,
    this.aspectRatio = 16 / 9,
    this.thumbnailBytes,
    this.blurHashPreviewBytes,
    this.isRtl = false,
    this.controllerFactory,
    this.tempRegistry,
    this.fileOpener,
    this.maxWidth = 360,
    this.maxHeight = 280,
  });

  final Future<Uint8List> Function() onLoadBytes;
  final String accountId;
  final String roomId;
  final String filename;
  final String? mimeType;
  final Duration duration;
  final double aspectRatio;
  final Uint8List? thumbnailBytes;
  final Uint8List? blurHashPreviewBytes;
  final bool isRtl;
  final BriskVideoControllerFactory? controllerFactory;
  final SecureMediaTempRegistry? tempRegistry;
  final BriskFileOpener? fileOpener;
  final double maxWidth;
  final double maxHeight;

  static const Key idlePlayButtonKey = Key('brisk_video_idle_play');
  static const Key durationPillKey = Key('brisk_video_duration_pill');
  static const Key playPauseButtonKey = Key('brisk_video_play_pause');
  static const Key muteButtonKey = Key('brisk_video_mute');
  static const Key fullscreenButtonKey = Key('brisk_video_fullscreen');
  static const Key seekSliderKey = Key('brisk_video_seek_slider');
  static const Key systemPlayerFallbackKey =
      Key('brisk_video_system_fallback_button');

  @override
  State<BriskInlineVideoPlayer> createState() => _BriskInlineVideoPlayerState();
}

enum _VideoLoadPhase { idle, loading, ready, error }

class _BriskInlineVideoPlayerState extends State<BriskInlineVideoPlayer> {
  _VideoLoadPhase _phase = _VideoLoadPhase.idle;
  BriskVideoController? _controller;
  String? _tempFilePath;
  Uint8List? _cachedBytes;
  String? _fallbackNotice;

  SecureMediaTempRegistry get _registry =>
      widget.tempRegistry ?? SecureMediaTempRegistry.instance;

  BriskFileOpener get _opener =>
      widget.fileOpener ?? BriskFileOpener(tempRegistry: _registry);

  BriskVideoControllerFactory get _factory =>
      widget.controllerFactory ?? defaultBriskVideoControllerFactory;

  @override
  void dispose() {
    final controller = _controller;
    final tempPath = _tempFilePath;
    _controller = null;
    _tempFilePath = null;
    _cachedBytes = null;
    unawaited(_cleanupControllerAndTemp(controller, tempPath));
    super.dispose();
  }

  Future<void> _cleanupControllerAndTemp(
    BriskVideoController? controller,
    String? tempPath,
  ) async {
    if (controller != null) {
      controller.removeListener(_onControllerUpdated);
      try {
        await controller.disposeController();
      } catch (_) {}
    }
    await _registry.disposeFile(tempPath);
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    final ctrl = _controller;
    if (ctrl != null && ctrl.state.hasError && _phase == _VideoLoadPhase.ready) {
      unawaited(_transitionToDecodeError());
      return;
    }
    setState(() {});
  }

  Future<void> _transitionToDecodeError() async {
    final oldController = _controller;
    final oldTemp = _tempFilePath;
    _controller = null;
    _tempFilePath = null;
    await _cleanupControllerAndTemp(oldController, oldTemp);
    if (!mounted) return;
    setState(() {
      _phase = _VideoLoadPhase.error;
    });
  }

  Future<void> _startPlayback() async {
    if (_phase == _VideoLoadPhase.loading) return;
    setState(() {
      _phase = _VideoLoadPhase.loading;
      _fallbackNotice = null;
    });

    BriskVideoController? controller;
    String? tempPath;
    try {
      final bytes = _cachedBytes ?? await widget.onLoadBytes();
      _cachedBytes = bytes;
      if (!mounted) return;

      final safeName = BriskFileOpener.isUnsafeFilename(widget.filename)
          ? 'video.mp4'
          : BriskFileOpener.sanitizeSafeFilename(
              widget.filename,
              fallbackBase: 'video',
              fallbackExtension: 'mp4',
            );
      final file = await _registry.writeEphemeralBytes(
        bytes: bytes,
        accountId: widget.accountId,
        roomId: widget.roomId,
        filename: safeName,
        extension: 'mp4',
      );
      tempPath = file.path;
      if (!mounted) {
        await _registry.disposeFile(tempPath);
        return;
      }

      controller = _factory(file);
      await controller.initialize();
      if (!mounted) {
        await _cleanupControllerAndTemp(controller, tempPath);
        return;
      }
      if (controller.state.hasError || !controller.state.isInitialized) {
        await _cleanupControllerAndTemp(controller, tempPath);
        setState(() {
          _phase = _VideoLoadPhase.error;
        });
        return;
      }

      controller.addListener(_onControllerUpdated);
      _controller = controller;
      _tempFilePath = tempPath;
      await controller.play();
      if (!mounted) return;
      setState(() {
        _phase = _VideoLoadPhase.ready;
      });
    } catch (_) {
      await _cleanupControllerAndTemp(controller, tempPath);
      if (!mounted) return;
      setState(() {
        _phase = _VideoLoadPhase.error;
      });
    }
  }

  Future<void> _togglePlayPause() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    if (ctrl.state.isPlaying) {
      await ctrl.pause();
    } else {
      await ctrl.play();
    }
  }

  Future<void> _toggleMute() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    await ctrl.setMuted(!ctrl.state.isMuted);
  }

  Future<void> _openWithSystemPlayer() async {
    try {
      final bytes = _cachedBytes ?? await widget.onLoadBytes();
      _cachedBytes = bytes;
      final safeName = BriskFileOpener.isUnsafeFilename(widget.filename)
          ? 'video.mp4'
          : widget.filename;
      final result = await _opener.openBytes(
        bytes: bytes,
        filename: safeName,
        accountId: widget.accountId,
        roomId: widget.roomId,
        mimeType: widget.mimeType ?? 'video/mp4',
        fallbackExtension: 'mp4',
      );
      if (!mounted) return;
      setState(() {
        _fallbackNotice = result.localizedMessage(isRtl: widget.isRtl);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _fallbackNotice = widget.isRtl
            ? 'باز کردن فایل با پخش‌کننده سیستم ناموفق بود.'
            : 'Could not open with system player.';
      });
    }
  }

  Future<void> _openFullscreen() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    await showDialog<void>(
      context: context,
      barrierColor: const Color(0xF0080B10),
      builder: (ctx) => _BriskFullscreenVideoDialog(
        controller: ctrl,
        isRtl: widget.isRtl,
        fallbackDuration: widget.duration,
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  double get _safeAspectRatio {
    final ctrlRatio = _controller?.state.aspectRatio;
    if (ctrlRatio != null && ctrlRatio.isFinite && ctrlRatio > 0.2) {
      return ctrlRatio.clamp(0.5, 2.4);
    }
    if (widget.aspectRatio.isFinite && widget.aspectRatio > 0.2) {
      return widget.aspectRatio.clamp(0.5, 2.4);
    }
    return 16 / 9;
  }

  Widget _buildPlaceholderBackdrop(BriskColors c) {
    final previewBytes = widget.thumbnailBytes ?? widget.blurHashPreviewBytes;
    if (previewBytes != null && previewBytes.isNotEmpty) {
      return Positioned.fill(
        child: Image.memory(
          previewBytes,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => ColoredBox(color: const Color(0xFF0E131A)),
        ),
      );
    }
    return const Positioned.fill(
      child: ColoredBox(color: Color(0xFF0E131A)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final durationLabel = formatBriskMediaDuration(
      widget.duration,
      isPersian: widget.isRtl,
    );

    return Directionality(
      textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: widget.maxWidth,
          maxHeight: widget.maxHeight,
          minWidth: 200,
          minHeight: 130,
        ),
        child: ClipRRect(
          borderRadius: BriskRadius.md,
          child: AspectRatio(
            aspectRatio: _safeAspectRatio,
            child: switch (_phase) {
              _VideoLoadPhase.idle => _buildIdleView(c, durationLabel),
              _VideoLoadPhase.loading => _buildLoadingView(c, durationLabel),
              _VideoLoadPhase.ready => _buildActivePlayerView(c),
              _VideoLoadPhase.error => _buildErrorFallbackView(c),
            },
          ),
        ),
      ),
    );
  }

  Widget _buildIdleView(BriskColors c, String durationLabel) {
    final playLabel = widget.isRtl ? 'پخش ویدیو' : 'Play video';
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        _buildPlaceholderBackdrop(c),
        // Subtle solid scrim for legible controls (zero BackdropFilter).
        const Positioned.fill(
          child: ColoredBox(color: Color(0x33080B10)),
        ),
        // Centered Play button
        Center(
          child: Semantics(
            button: true,
            label: playLabel,
            child: Tooltip(
              message: playLabel,
              child: Material(
                color: c.mediaTimestampPill,
                shape: const CircleBorder(),
                child: InkWell(
                  key: BriskInlineVideoPlayer.idlePlayButtonKey,
                  customBorder: const CircleBorder(),
                  onTap: _startPlayback,
                  child: const SizedBox(
                    width: 52,
                    height: 52,
                    child: Center(
                      child: Icon(
                        LucideIcons.play,
                        size: 24,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Duration pill (top-start corner)
        if (widget.duration > Duration.zero)
          PositionedDirectional(
            top: BriskSpacing.sp8,
            start: BriskSpacing.sp8,
            child: Container(
              key: BriskInlineVideoPlayer.durationPillKey,
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp8,
                vertical: BriskSpacing.sp3,
              ),
              decoration: BoxDecoration(
                color: c.mediaTimestampPill,
                borderRadius: BriskRadius.full,
              ),
              child: Text(
                durationLabel,
                style: BriskType.micro(
                  isPersian: widget.isRtl,
                  color: Colors.white,
                  tabular: true,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLoadingView(BriskColors c, String durationLabel) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        _buildPlaceholderBackdrop(c),
        const Positioned.fill(
          child: ColoredBox(color: Color(0x66080B10)),
        ),
        const Center(
          child: SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white,
            ),
          ),
        ),
        if (widget.duration > Duration.zero)
          PositionedDirectional(
            top: BriskSpacing.sp8,
            start: BriskSpacing.sp8,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp8,
                vertical: BriskSpacing.sp3,
              ),
              decoration: BoxDecoration(
                color: c.mediaTimestampPill,
                borderRadius: BriskRadius.full,
              ),
              child: Text(
                durationLabel,
                style: BriskType.micro(
                  isPersian: widget.isRtl,
                  color: Colors.white,
                  tabular: true,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildActivePlayerView(BriskColors c) {
    final ctrl = _controller!;
    final state = ctrl.state;
    final total = state.duration > Duration.zero ? state.duration : widget.duration;
    final totalMs = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
    final posMs = state.position.inMilliseconds.toDouble().clamp(0.0, totalMs);

    final posLabel = formatBriskMediaDuration(
      state.position,
      isPersian: widget.isRtl,
    );
    final totalLabel = formatBriskMediaDuration(total, isPersian: widget.isRtl);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        const ColoredBox(color: Colors.black),
        Positioned.fill(child: ctrl.buildVideoSurface(context)),
        if (state.isBuffering)
          const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: Colors.white,
              ),
            ),
          ),
        // Bottom solid-scrim inline control dock (zero BackdropFilter).
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp8,
              vertical: BriskSpacing.sp4,
            ),
            color: c.mediaTimestampPill,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3.0,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6.0,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12.0,
                    ),
                    activeTrackColor: c.brandPrimary,
                    inactiveTrackColor: Colors.white30,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    key: BriskInlineVideoPlayer.seekSliderKey,
                    value: posMs,
                    min: 0.0,
                    max: totalMs,
                    onChanged: (val) {
                      unawaited(
                        ctrl.seekTo(Duration(milliseconds: val.round())),
                      );
                    },
                  ),
                ),
                Row(
                  children: <Widget>[
                    IconButton(
                      key: BriskInlineVideoPlayer.playPauseButtonKey,
                      onPressed: _togglePlayPause,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: state.isPlaying
                          ? (widget.isRtl ? 'توقف' : 'Pause')
                          : (widget.isRtl ? 'پخش' : 'Play'),
                      icon: Icon(
                        state.isPlaying ? LucideIcons.pause : LucideIcons.play,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: BriskSpacing.sp4),
                    Text(
                      '$posLabel / $totalLabel',
                      style: BriskType.micro(
                        isPersian: widget.isRtl,
                        color: Colors.white,
                        tabular: true,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      key: BriskInlineVideoPlayer.muteButtonKey,
                      onPressed: _toggleMute,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: state.isMuted
                          ? (widget.isRtl ? 'باصدا' : 'Unmute')
                          : (widget.isRtl ? 'بی‌صدا' : 'Mute'),
                      icon: Icon(
                        state.isMuted
                            ? LucideIcons.volumeX
                            : LucideIcons.volume2,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      key: BriskInlineVideoPlayer.fullscreenButtonKey,
                      onPressed: _openFullscreen,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: widget.isRtl ? 'تمام‌صفحه' : 'Fullscreen',
                      icon: const Icon(
                        LucideIcons.maximize2,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorFallbackView(BriskColors c) {
    final title = widget.isRtl
        ? 'پخش مستقیم این ویدیو پشتیبانی نمی‌شود'
        : 'Inline playback unavailable for this video';
    final buttonLabel = widget.isRtl
        ? 'باز کردن با پخش‌کننده سیستم'
        : 'Open with system player';

    return Container(
      color: c.surface2,
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                LucideIcons.fileVideo,
                size: 28,
                color: c.textSecondary,
              ),
              const SizedBox(height: BriskSpacing.sp8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: BriskType.caption(
                  isPersian: widget.isRtl,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: BriskSpacing.sp8),
              FilledButton.icon(
                key: BriskInlineVideoPlayer.systemPlayerFallbackKey,
                onPressed: _openWithSystemPlayer,
                style: FilledButton.styleFrom(
                  backgroundColor: c.brandPrimary,
                  foregroundColor: c.brandOnPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: BriskSpacing.sp12,
                    vertical: BriskSpacing.sp8,
                  ),
                ),
                icon: const Icon(LucideIcons.externalLink, size: 15),
                label: Text(
                  buttonLabel,
                  style: BriskType.caption(
                    isPersian: widget.isRtl,
                    color: c.brandOnPrimary,
                  ),
                ),
              ),
              if (_fallbackNotice != null) ...<Widget>[
                const SizedBox(height: BriskSpacing.sp4),
                Text(
                  _fallbackNotice!,
                  textAlign: TextAlign.center,
                  style: BriskType.micro(
                    isPersian: widget.isRtl,
                    color: c.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BriskFullscreenVideoDialog extends StatelessWidget {
  const _BriskFullscreenVideoDialog({
    required this.controller,
    required this.isRtl,
    required this.fallbackDuration,
  });

  final BriskVideoController controller;
  final bool isRtl;
  final Duration fallbackDuration;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final state = controller.state;
              final total = state.duration > Duration.zero
                  ? state.duration
                  : fallbackDuration;
              final totalMs = total.inMilliseconds > 0
                  ? total.inMilliseconds.toDouble()
                  : 1.0;
              final posMs =
                  state.position.inMilliseconds.toDouble().clamp(0.0, totalMs);

              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Center(
                    child: AspectRatio(
                      aspectRatio: state.aspectRatio.clamp(0.5, 2.4),
                      child: controller.buildVideoSurface(context),
                    ),
                  ),
                  PositionedDirectional(
                    top: BriskSpacing.sp12,
                    end: BriskSpacing.sp12,
                    child: IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: isRtl ? 'بستن' : 'Close',
                      style: IconButton.styleFrom(
                        backgroundColor: c.mediaTimestampPill,
                      ),
                      icon: const Icon(LucideIcons.x, color: Colors.white),
                    ),
                  ),
                  Positioned(
                    left: BriskSpacing.sp16,
                    right: BriskSpacing.sp16,
                    bottom: BriskSpacing.sp16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: BriskSpacing.sp12,
                        vertical: BriskSpacing.sp8,
                      ),
                      decoration: BoxDecoration(
                        color: c.mediaTimestampPill,
                        borderRadius: BriskRadius.md,
                      ),
                      child: Row(
                        children: <Widget>[
                          IconButton(
                            onPressed: () => state.isPlaying
                                ? controller.pause()
                                : controller.play(),
                            icon: Icon(
                              state.isPlaying
                                  ? LucideIcons.pause
                                  : LucideIcons.play,
                              color: Colors.white,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: posMs,
                              min: 0.0,
                              max: totalMs,
                              onChanged: (val) => controller.seekTo(
                                Duration(milliseconds: val.round()),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => controller.setMuted(!state.isMuted),
                            icon: Icon(
                              state.isMuted
                                  ? LucideIcons.volumeX
                                  : LucideIcons.volume2,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
