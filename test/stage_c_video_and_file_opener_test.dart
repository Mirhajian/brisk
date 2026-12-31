import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/services/file_opener_service.dart';
import 'package:brisk/services/secure_media_temp.dart';
import 'package:brisk/ui/widgets/inline_video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_filex/open_filex.dart';

class _FakeVideoController extends BriskVideoController {
  _FakeVideoController(
    this.file, {
    this.failInitialize = false,
  });

  final File file;
  final bool failInitialize;
  static const Duration _totalDuration = Duration(seconds: 83);

  BriskVideoPlaybackState _state = const BriskVideoPlaybackState();
  bool disposed = false;

  @override
  BriskVideoPlaybackState get state => _state;

  @override
  Future<void> initialize() async {
    if (failInitialize) {
      _state = _state.copyWith(
        hasError: true,
        errorDescription: 'Unsupported codec',
      );
      throw StateError('Unsupported codec');
    }
    _state = _state.copyWith(
      isInitialized: true,
      duration: _totalDuration,
      aspectRatio: 16 / 9,
    );
    notifyListeners();
  }

  @override
  Future<void> play() async {
    _state = _state.copyWith(isPlaying: true);
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _state = _state.copyWith(isPlaying: false);
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration position) async {
    _state = _state.copyWith(position: position);
    notifyListeners();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _state = _state.copyWith(isMuted: muted);
    notifyListeners();
  }

  @override
  Widget buildVideoSurface(BuildContext context) {
    return const ColoredBox(
      key: Key('fake_video_surface'),
      color: Color(0xFF102030),
    );
  }

  @override
  Future<void> disposeController() async {
    disposed = true;
    super.dispose();
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    home: Scaffold(body: Center(child: child)),
  );
}

Future<void> _pumpRealIo(
  WidgetTester tester, {
  int maxCycles = 30,
  bool Function()? until,
}) async {
  for (var i = 0; i < maxCycles; i++) {
    if (until != null && until()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

void main() {
  group('BriskFileOpener', () {
    late Directory tempRoot;
    late SecureMediaTempRegistry registry;
    late List<({String path, String? type})> openCalls;
    late OpenResult nextOpenResult;
    late bool shouldThrow;
    late BriskFileOpener opener;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('brisk_opener_test_');
      registry = SecureMediaTempRegistry(
        baseTempDir: tempRoot,
        restrictPermissions: (_, {required bool isDir}) async {},
      );
      openCalls = <({String path, String? type})>[];
      nextOpenResult = OpenResult(type: ResultType.done, message: 'done');
      shouldThrow = false;
      opener = BriskFileOpener(
        tempRegistry: registry,
        openInvoker: (path, {String? type}) async {
          openCalls.add((path: path, type: type));
          if (shouldThrow) {
            throw const FileSystemException('os open failed');
          }
          return nextOpenResult;
        },
      );
    });

    tearDown(() async {
      await registry.scrubAll(removeSessionDir: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('rejects path traversal filenames without writing any temp file', () async {
      for (final unsafe in const <String>[
        '../secret.pdf',
        r'..\..\evil.exe',
        '/etc/passwd',
        'nested/file.txt',
        'bad\x00name.pdf',
        '   ',
      ]) {
        final result = await opener.openBytes(
          bytes: Uint8List.fromList(<int>[1, 2, 3]),
          filename: unsafe,
          accountId: '@alice:example.org',
          roomId: '!enc:example.org',
        );
        expect(result.status, BriskFileOpenStatus.rejected, reason: unsafe);
        expect(result.isSuccess, isFalse);
      }
      expect(openCalls, isEmpty);
      expect(registry.activeCount, 0);
    });

    test('sanitizes filename, registers temp file, and cleans up via scrubRoom / scrubAccount', () async {
      final res = await opener.openBytes(
        bytes: Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
        filename: 'Q1: Report <Final>?.pdf',
        accountId: '@alice:example.org',
        roomId: '!enc:example.org',
        mimeType: 'application/pdf',
      );

      expect(res.isSuccess, isTrue);
      expect(res.tempFilePath, isNotNull);
      expect(openCalls, hasLength(1));
      expect(openCalls.single.path, res.tempFilePath);
      expect(openCalls.single.type, 'application/pdf');
      expect(await File(res.tempFilePath!).exists(), isTrue);
      expect(registry.isTracked(res.tempFilePath!), isTrue);

      final scrubbed = await opener.scrubRoom('!enc:example.org');
      expect(scrubbed, 1);
      expect(await File(res.tempFilePath!).exists(), isFalse);
      expect(registry.activeCount, 0);
    });

    test('handles noAppToOpen and thrown exceptions by immediately scrubbing temp file', () async {
      nextOpenResult = OpenResult(
        type: ResultType.noAppToOpen,
        message: 'no handler',
      );
      final noApp = await opener.openBytes(
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        filename: 'archive.xyz',
        accountId: '@alice:example.org',
        roomId: '!enc:example.org',
      );
      expect(noApp.status, BriskFileOpenStatus.noAppToOpen);
      expect(noApp.localizedMessage(isRtl: true), contains('برنامه‌ای'));
      expect(registry.activeCount, 0);
      expect(await File(openCalls.single.path).exists(), isFalse);

      shouldThrow = true;
      final err = await opener.openBytes(
        bytes: Uint8List.fromList(<int>[5, 6, 7, 8]),
        filename: 'broken.bin',
        accountId: '@alice:example.org',
        roomId: '!enc:example.org',
      );
      expect(err.status, BriskFileOpenStatus.error);
      expect(registry.activeCount, 0);
      expect(await File(openCalls.last.path).exists(), isFalse);
    });
  });

  group('BriskInlineVideoPlayer', () {
    late Directory tempRoot;
    late SecureMediaTempRegistry registry;
    late List<({String path, String? type})> systemOpenCalls;
    late BriskFileOpener opener;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('brisk_video_ui_');
      registry = SecureMediaTempRegistry(
        baseTempDir: tempRoot,
        restrictPermissions: (_, {required bool isDir}) async {},
      );
      systemOpenCalls = <({String path, String? type})>[];
      opener = BriskFileOpener(
        tempRegistry: registry,
        openInvoker: (path, {String? type}) async {
          systemOpenCalls.add((path: path, type: type));
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );
    });

    tearDown(() async {
      await registry.scrubAll(removeSessionDir: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    testWidgets('stays idle until tapped, plays/pauses/mutes/scrubs, and scrubs temp file on dispose', (tester) async {
      var loadBytesCalls = 0;
      _FakeVideoController? activeCtrl;

      await tester.pumpWidget(
        _wrap(
          BriskInlineVideoPlayer(
            onLoadBytes: () async {
              loadBytesCalls++;
              return Uint8List.fromList(<int>[0, 0, 0, 24, 102, 116, 121, 112]);
            },
            accountId: '@me:example.org',
            roomId: '!enc:example.org',
            filename: 'clip.mp4',
            duration: const Duration(seconds: 83), // 01:23
            isRtl: false,
            tempRegistry: registry,
            fileOpener: opener,
            controllerFactory: (file) {
              activeCtrl = _FakeVideoController(file);
              return activeCtrl!;
            },
          ),
        ),
      );

      // Idle state: does not auto-download, shows duration pill, zero BackdropFilter.
      expect(loadBytesCalls, 0);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('01:23'), findsOneWidget);
      expect(find.byKey(BriskInlineVideoPlayer.idlePlayButtonKey), findsOneWidget);

      // Tap play -> downloads bytes, writes ephemeral temp file, initializes and plays.
      await tester.tap(find.byKey(BriskInlineVideoPlayer.idlePlayButtonKey));
      await _pumpRealIo(tester, until: () => activeCtrl?.state.isPlaying == true);

      expect(loadBytesCalls, 1);
      expect(activeCtrl, isNotNull);
      expect(activeCtrl!.state.isPlaying, isTrue);
      final tempPath = activeCtrl!.file.path;
      expect(File(tempPath).existsSync(), isTrue);
      expect(registry.isTracked(tempPath), isTrue);
      expect(find.byKey(const Key('fake_video_surface')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Pause
      await tester.tap(find.byKey(BriskInlineVideoPlayer.playPauseButtonKey));
      await tester.pump();
      expect(activeCtrl!.state.isPlaying, isFalse);

      // Mute toggle
      await tester.tap(find.byKey(BriskInlineVideoPlayer.muteButtonKey));
      await tester.pump();
      expect(activeCtrl!.state.isMuted, isTrue);

      // Scrub via Slider
      final slider = tester.widget<Slider>(
        find.byKey(BriskInlineVideoPlayer.seekSliderKey),
      );
      slider.onChanged?.call(40000.0);
      await tester.pump();
      expect(activeCtrl!.state.position, const Duration(seconds: 40));

      // Dispose widget -> scrubs temp file automatically!
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpRealIo(
        tester,
        until: () => !registry.isTracked(tempPath) && !File(tempPath).existsSync(),
      );

      expect(activeCtrl!.disposed, isTrue);
      expect(File(tempPath).existsSync(), isFalse);
      expect(registry.activeCount, 0);
    });

    testWidgets('codec decode error shows EN & FA fallback and opens via BriskFileOpener (zero BackdropFilter)', (tester) async {
      // Persian RTL with failing codec.
      await tester.pumpWidget(
        _wrap(
          BriskInlineVideoPlayer(
            onLoadBytes: () async => Uint8List.fromList(<int>[1, 2, 3, 4]),
            accountId: '@me:example.org',
            roomId: '!enc:example.org',
            filename: 'exotic.mkv',
            mimeType: 'video/x-matroska',
            duration: const Duration(seconds: 83), // ۰۱:۲۳
            isRtl: true,
            tempRegistry: registry,
            fileOpener: opener,
            controllerFactory: (file) =>
                _FakeVideoController(file, failInitialize: true),
          ),
        ),
      );

      // Idle duration pill uses Persian digits in FA!
      expect(find.text('۰۱:۲۳'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Tap play -> fails decode -> shows Persian fallback button.
      await tester.tap(find.byKey(BriskInlineVideoPlayer.idlePlayButtonKey));
      await _pumpRealIo(
        tester,
        until: () =>
            find.byKey(BriskInlineVideoPlayer.systemPlayerFallbackKey).evaluate().isNotEmpty,
      );

      expect(find.text('باز کردن با پخش‌کننده سیستم'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // Tap fallback button -> invokes BriskFileOpener.
      await tester.tap(
        find.byKey(BriskInlineVideoPlayer.systemPlayerFallbackKey),
      );
      await _pumpRealIo(tester, until: () => systemOpenCalls.isNotEmpty);
      expect(systemOpenCalls, hasLength(1));
      expect(systemOpenCalls.single.type, 'video/x-matroska');

      // English fallback label verification.
      await tester.pumpWidget(
        _wrap(
          BriskInlineVideoPlayer(
            key: const ValueKey<String>('video_fallback_en'),
            onLoadBytes: () async => Uint8List.fromList(<int>[9, 8, 7, 6]),
            accountId: '@me:example.org',
            roomId: '!enc:example.org',
            filename: 'exotic.mkv',
            duration: const Duration(seconds: 12),
            isRtl: false,
            tempRegistry: registry,
            fileOpener: opener,
            controllerFactory: (file) =>
                _FakeVideoController(file, failInitialize: true),
          ),
        ),
      );
      await tester.tap(find.byKey(BriskInlineVideoPlayer.idlePlayButtonKey));
      await _pumpRealIo(
        tester,
        until: () =>
            find.byKey(BriskInlineVideoPlayer.systemPlayerFallbackKey).evaluate().isNotEmpty,
      );
      expect(find.text('Open with system player'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });
}
