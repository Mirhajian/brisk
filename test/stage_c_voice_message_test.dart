import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/theme.dart';
import 'package:brisk/services/secure_media_temp.dart';
import 'package:brisk/services/voice_message_service.dart';
import 'package:brisk/ui/widgets/voice_message_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVoiceRecorderBackend implements VoiceRecorderBackend {
  bool permissionGranted = true;
  String? currentPath;
  bool started = false;
  bool paused = false;
  bool cancelled = false;
  bool disposed = false;
  final List<double> amplitudeSequence = <double>[-40.0, -18.0, -6.0, -25.0];
  int _ampCursor = 0;

  @override
  Future<bool> hasPermission({bool request = true}) async => permissionGranted;

  @override
  Future<void> start({
    required String path,
    int bitRate = 64000,
    int sampleRate = 44100,
  }) async {
    currentPath = path;
    started = true;
    paused = false;
    cancelled = false;
    // Materialize a non-empty dummy AAC payload to verify zeroing & deletion.
    final file = File(path);
    await file.writeAsBytes(
      Uint8List.fromList(<int>[0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]),
      flush: true,
    );
  }

  @override
  Future<void> pause() async {
    paused = true;
  }

  @override
  Future<void> resume() async {
    paused = false;
  }

  @override
  Future<String?> stop() async {
    started = false;
    return currentPath;
  }

  @override
  Future<void> cancel() async {
    started = false;
    cancelled = true;
  }

  @override
  Future<VoiceAmplitudeSample> getAmplitude() async {
    final val = amplitudeSequence[_ampCursor % amplitudeSequence.length];
    _ampCursor++;
    return VoiceAmplitudeSample(currentDbfs: val, maxDbfs: 0.0);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakeVoicePlayerBackend implements VoicePlayerBackend {
  final StreamController<Duration> _posCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<void> _doneCtrl = StreamController<void>.broadcast();

  String? loadedPath;
  bool isPlaying = false;
  bool isDisposed = false;
  Duration lastSeek = Duration.zero;
  double lastSpeed = 1.0;

  @override
  Stream<Duration> get onPositionChanged => _posCtrl.stream;

  @override
  Stream<Duration> get onDurationChanged => _durCtrl.stream;

  @override
  Stream<void> get onPlayerComplete => _doneCtrl.stream;

  @override
  Future<void> setSourceFile(String path, {String? mimeType}) async {
    loadedPath = path;
  }

  @override
  Future<void> play() async {
    isPlaying = true;
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    _posCtrl.add(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    lastSpeed = rate;
  }

  void emitDuration(Duration d) => _durCtrl.add(d);
  void emitPosition(Duration d) => _posCtrl.add(d);
  void emitComplete() => _doneCtrl.add(null);

  @override
  Future<void> dispose() async {
    isDisposed = true;
    await _posCtrl.close();
    await _durCtrl.close();
    await _doneCtrl.close();
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    home: Scaffold(body: Center(child: child)),
  );
}

/// Bridges `FakeAsync` microtasks and real `dart:io` file operations triggered
/// from widget tap callbacks during `testWidgets`.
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
  group('SecureMediaTempRegistry', () {
    late Directory tempRoot;
    late List<({String path, int zeroed})> scrubbedEvents;
    late SecureMediaTempRegistry registry;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('brisk_sec_test_');
      scrubbedEvents = <({String path, int zeroed})>[];
      registry = SecureMediaTempRegistry(
        baseTempDir: tempRoot,
        restrictPermissions: (_, {required bool isDir}) async {},
        onScrubbedForTesting: (path, zeroed) {
          scrubbedEvents.add((path: path, zeroed: zeroed));
        },
      );
    });

    tearDown(() async {
      await registry.scrubAll(removeSessionDir: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('writes inside private session dir, tracks metadata, and scrubs on disposeFile', () async {
      final secretPayload = Uint8List.fromList(List<int>.generate(128, (i) => i + 1));
      final file = await registry.writeEphemeralBytes(
        bytes: secretPayload,
        accountId: '@alice:example.org',
        roomId: '!roomA:example.org',
        filename: '../../etc/passwd.m4a',
      );

      expect(await file.exists(), isTrue);
      expect(file.path.startsWith(registry.sessionDirectoryPath), isTrue);
      expect(file.path.contains('..'), isFalse);
      expect(registry.isTracked(file.path), isTrue);
      expect(registry.activeCount, 1);

      await registry.disposeFile(file.path);

      expect(await file.exists(), isFalse);
      expect(registry.isTracked(file.path), isFalse);
      expect(registry.activeCount, 0);
      expect(scrubbedEvents, hasLength(1));
      expect(scrubbedEvents.single.zeroed, secretPayload.length);
    });

    test('scrubRoom removes only target room files and scrubAll wipes remaining', () async {
      final f1 = await registry.writeEphemeralBytes(
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        accountId: '@alice:example.org',
        roomId: '!room1:example.org',
        extension: 'm4a',
      );
      final f2 = await registry.writeEphemeralBytes(
        bytes: Uint8List.fromList(<int>[5, 6, 7, 8, 9]),
        accountId: '@alice:example.org',
        roomId: '!room1:example.org',
        extension: 'mp4',
      );
      final f3 = await registry.writeEphemeralBytes(
        bytes: Uint8List.fromList(<int>[10, 11, 12]),
        accountId: '@bob:example.org',
        roomId: '!room2:example.org',
        extension: 'pdf',
      );

      final roomRemoved = await registry.scrubRoom('!room1:example.org');
      expect(roomRemoved, 2);
      expect(await f1.exists(), isFalse);
      expect(await f2.exists(), isFalse);
      expect(await f3.exists(), isTrue);
      expect(registry.activeCount, 1);

      final remainingRemoved = await registry.scrubAll(removeSessionDir: true);
      expect(remainingRemoved, 1);
      expect(await f3.exists(), isFalse);
      expect(registry.activeCount, 0);
    });
  });

  group('VoiceMessageService', () {
    late Directory tempRoot;
    late SecureMediaTempRegistry registry;
    late _FakeVoiceRecorderBackend recorder;
    late List<_FakeVoicePlayerBackend> createdPlayers;
    late DateTime fakeNow;
    late VoiceMessageService service;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('brisk_voice_test_');
      registry = SecureMediaTempRegistry(
        baseTempDir: tempRoot,
        restrictPermissions: (_, {required bool isDir}) async {},
      );
      recorder = _FakeVoiceRecorderBackend();
      createdPlayers = <_FakeVoicePlayerBackend>[];
      fakeNow = DateTime(2026, 6, 1, 12, 0, 0);
      service = VoiceMessageService(
        recorderBackend: recorder,
        playerBackendFactory: () {
          final p = _FakeVoicePlayerBackend();
          createdPlayers.add(p);
          return p;
        },
        tempRegistry: registry,
        amplitudePollInterval: const Duration(hours: 1),
        timerTickInterval: const Duration(hours: 1),
        clock: () => fakeNow,
      );
    });

    tearDown(() async {
      service.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await registry.scrubAll(removeSessionDir: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('start, sample amplitude, lock, pause/resume, and cancel deletes temp immediately', () async {
      final started = await service.startRecording(
        accountId: '@me:example.org',
        roomId: '!enc:example.org',
      );
      expect(started, isTrue);
      expect(service.isRecording, isTrue);
      final recPath = recorder.currentPath!;
      expect(await File(recPath).exists(), isTrue);

      await service.sampleAmplitudeNow();
      await service.sampleAmplitudeNow();
      expect(service.liveWaveform, hasLength(2));
      expect(service.liveWaveform[1], greaterThan(service.liveWaveform[0]));

      fakeNow = fakeNow.add(const Duration(seconds: 3));
      expect(service.recordingDuration, const Duration(seconds: 3));

      service.lockRecording();
      expect(service.isRecordingLocked, isTrue);

      await service.pauseRecording();
      expect(service.isRecordingPaused, isTrue);
      fakeNow = fakeNow.add(const Duration(seconds: 10));
      // Duration must not advance while paused.
      expect(service.recordingDuration, const Duration(seconds: 3));

      await service.resumeRecording();
      expect(service.isRecording, isTrue);
      fakeNow = fakeNow.add(const Duration(seconds: 2));
      expect(service.recordingDuration, const Duration(seconds: 5));

      await service.cancelRecording();
      expect(service.recordingStatus, VoiceRecordingStatus.idle);
      expect(recorder.cancelled, isTrue);
      expect(await File(recPath).exists(), isFalse);
      expect(registry.activeCount, 0);
    });

    test('stopAndCollectRecording returns bytes, normalized waveform, and scrubs temp file', () async {
      await service.startRecording(
        accountId: '@me:example.org',
        roomId: '!enc:example.org',
      );
      final recPath = recorder.currentPath!;
      await service.sampleAmplitudeNow();
      await service.sampleAmplitudeNow();
      await service.sampleAmplitudeNow();
      fakeNow = fakeNow.add(const Duration(seconds: 4));

      final note = await service.stopAndCollectRecording(waveformBars: 16);
      expect(note, isNotNull);
      expect(note!.bytes, isNotEmpty);
      expect(note.duration, const Duration(seconds: 4));
      expect(note.waveform, hasLength(16));
      expect(note.waveform.every((v) => v >= 0.08 && v <= 1.0), isTrue);
      expect(note.toMatrixWaveform().every((v) => v >= 0 && v <= 1024), isTrue);
      expect(await File(recPath).exists(), isFalse);
      expect(registry.activeCount, 0);
    });

    test('waveform normalization handles empty, NaN, upsampling, and downsampling', () {
      expect(VoiceMessageService.normalizeDbfs(double.nan), 0.08);
      expect(VoiceMessageService.normalizeDbfs(-60.0), closeTo(0.08, 0.001));
      expect(VoiceMessageService.normalizeDbfs(0.0), closeTo(1.0, 0.001));

      final fromEmpty = VoiceMessageService.normalizeWaveform(const <double>[], targetBars: 12);
      expect(fromEmpty, hasLength(12));

      final downsampled = VoiceMessageService.normalizeWaveform(
        List<double>.generate(100, (i) => i / 100.0),
        targetBars: 20,
      );
      expect(downsampled, hasLength(20));
      expect(downsampled.last, greaterThan(downsampled.first));
    });

    test('single-active-player coordination, scrub, speed cycle, and disposePlayer temp scrub', () async {
      await service.togglePlay(
        messageId: r'$voice1',
        loadBytes: () async => Uint8List.fromList(<int>[1, 2, 3, 4]),
        accountId: '@me:example.org',
        roomId: '!room:example.org',
        knownDuration: const Duration(seconds: 30),
      );
      expect(createdPlayers, hasLength(1));
      final p1 = createdPlayers[0];
      expect(p1.isPlaying, isTrue);
      expect(p1.loadedPath, isNotNull);
      expect(await File(p1.loadedPath!).exists(), isTrue);
      expect(service.trackStateFor(r'$voice1').isPlaying, isTrue);

      // Speed cycle: 1.0 -> 1.5 -> 2.0 -> 1.0
      expect(await service.cyclePlaybackSpeed(), 1.5);
      expect(p1.lastSpeed, 1.5);
      expect(await service.cyclePlaybackSpeed(), 2.0);
      expect(p1.lastSpeed, 2.0);
      expect(await service.cyclePlaybackSpeed(), 1.0);
      expect(p1.lastSpeed, 1.0);

      // Scrub voice1 to 12 seconds.
      await service.seek(r'$voice1', const Duration(seconds: 12));
      expect(p1.lastSeek, const Duration(seconds: 12));
      expect(service.trackStateFor(r'$voice1').position, const Duration(seconds: 12));

      // Starting voice2 pauses voice1 automatically.
      await service.togglePlay(
        messageId: r'$voice2',
        loadBytes: () async => Uint8List.fromList(<int>[9, 8, 7, 6]),
        accountId: '@me:example.org',
        roomId: '!room:example.org',
        knownDuration: const Duration(seconds: 45),
      );
      expect(createdPlayers, hasLength(2));
      final p2 = createdPlayers[1];
      expect(p1.isPlaying, isFalse);
      expect(service.trackStateFor(r'$voice1').status, VoicePlaybackStatus.paused);
      expect(p2.isPlaying, isTrue);
      expect(service.activePlayerId, r'$voice2');

      // Disposing voice1 scrubs its temp file while voice2 stays intact.
      final p1Path = p1.loadedPath!;
      final p2Path = p2.loadedPath!;
      await service.disposePlayer(r'$voice1');
      expect(p1.isDisposed, isTrue);
      expect(await File(p1Path).exists(), isFalse);
      expect(await File(p2Path).exists(), isTrue);

      // scrubRoom wipes voice2 temp file too.
      await service.scrubRoom('!room:example.org');
      expect(await File(p2Path).exists(), isFalse);
      expect(registry.activeCount, 0);
    });
  });

  group('Voice UI Widgets (EN & FA RTL, zero BackdropFilter)', () {
    late Directory tempRoot;
    late SecureMediaTempRegistry registry;
    late _FakeVoiceRecorderBackend recorder;
    late VoiceMessageService service;
    late DateTime fakeNow;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('brisk_voice_ui_');
      registry = SecureMediaTempRegistry(
        baseTempDir: tempRoot,
        restrictPermissions: (_, {required bool isDir}) async {},
      );
      recorder = _FakeVoiceRecorderBackend();
      fakeNow = DateTime(2026, 6, 1, 12, 0, 0);
      service = VoiceMessageService(
        recorderBackend: recorder,
        playerBackendFactory: _FakeVoicePlayerBackend.new,
        tempRegistry: registry,
        amplitudePollInterval: const Duration(hours: 1),
        timerTickInterval: const Duration(hours: 1),
        clock: () => fakeNow,
      );
    });

    tearDown(() async {
      service.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await registry.scrubAll(removeSessionDir: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    testWidgets('BriskVoiceRecorderBar renders EN & FA (Persian digits, lock, send, zero BackdropFilter)', (tester) async {
      await tester.runAsync(() => service.startRecording());
      fakeNow = fakeNow.add(const Duration(seconds: 75)); // 01:15

      RecordedVoiceNote? sentNote;
      // First verify English LTR rendering.
      await tester.pumpWidget(
        _wrap(
          BriskVoiceRecorderBar(
            service: service,
            isRtl: false,
            onSend: (note) async => sentNote = note,
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('01:15'), findsOneWidget);
      expect(find.text('Lock recording'), findsOneWidget);

      // Now verify Persian RTL rendering with Persian digits.
      await tester.pumpWidget(
        _wrap(
          BriskVoiceRecorderBar(
            service: service,
            isRtl: true,
            onSend: (note) async => sentNote = note,
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('۰۱:۱۵'), findsOneWidget);
      expect(find.text('قفل ضبط'), findsOneWidget);

      // Tap lock button -> shows locked indicator + pause/resume button.
      await tester.tap(find.byKey(BriskVoiceRecorderBar.lockButtonKey));
      await tester.pump();
      expect(find.text('قفل‌شده'), findsOneWidget);
      expect(find.byKey(BriskVoiceRecorderBar.pauseResumeButtonKey), findsOneWidget);

      // Tap send -> collects voice note (real File I/O completes across runAsync+pump).
      await tester.tap(find.byKey(BriskVoiceRecorderBar.sendButtonKey));
      await _pumpRealIo(tester, until: () => sentNote != null);
      expect(sentNote, isNotNull);
      expect(sentNote!.duration, const Duration(seconds: 75));
    });

    testWidgets('BriskVoiceMessageBubble plays, scrubs, cycles speed in EN & FA with zero BackdropFilter', (tester) async {
      // English incoming bubble.
      await tester.pumpWidget(
        _wrap(
          BriskVoiceMessageBubble(
            messageId: r'$v_en',
            service: service,
            onLoadBytes: () async => Uint8List.fromList(<int>[1, 2, 3, 4]),
            accountId: '@me:example.org',
            roomId: '!r:example.org',
            duration: const Duration(seconds: 65),
            isOwn: false,
            isRtl: false,
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('00:00 / 01:05'), findsOneWidget);
      expect(find.text('1×'), findsOneWidget);

      await tester.tap(find.byKey(BriskVoiceMessageBubble.playPauseButtonKey));
      await _pumpRealIo(tester);
      expect(service.trackStateFor(r'$v_en').isPlaying, isTrue);

      await tester.tap(find.byKey(BriskVoiceMessageBubble.speedPillKey));
      await tester.pump();
      expect(find.text('1.5×'), findsOneWidget);

      await tester.tap(find.byKey(BriskVoiceMessageBubble.speedPillKey));
      await tester.pump();
      expect(find.text('2×'), findsOneWidget);

      // Tap middle of waveform scrubber.
      await tester.tap(find.byKey(BriskVoiceMessageBubble.waveformScrubberKey));
      await tester.pump();
      expect(
        service.trackStateFor(r'$v_en').position.inSeconds,
        inInclusiveRange(28, 36),
      );

      // Persian RTL outgoing bubble.
      await tester.pumpWidget(
        _wrap(
          BriskVoiceMessageBubble(
            messageId: r'$v_fa',
            service: service,
            onLoadBytes: () async => Uint8List.fromList(<int>[5, 6, 7, 8]),
            accountId: '@me:example.org',
            roomId: '!r:example.org',
            duration: const Duration(seconds: 83), // 01:23
            isOwn: true,
            isRtl: true,
          ),
        ),
      );
      await _pumpRealIo(tester);

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('۰۰:۰۰ / ۰۱:۲۳'), findsOneWidget);
      expect(find.text('۲×'), findsOneWidget);
    });
  });
}
