import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brisk/core/blurhash_helper.dart';
import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/file_opener_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/secure_media_temp.dart';
import 'package:brisk/services/voice_message_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:brisk/ui/widgets/inline_video_player.dart';
import 'package:brisk/ui/widgets/mobile_media_send_sheet.dart';
import 'package:brisk/ui/widgets/poll_widgets.dart';
import 'package:brisk/ui/widgets/rich_text_message.dart';
import 'package:brisk/ui/widgets/voice_message_widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _NoopLock extends AppLockService {
  @override
  Future<void> initialize() async {}

  @override
  bool get isLocked => false;

  @override
  bool get isEnabled => false;
}

Uint8List _makeSyntheticPng({
  required int width,
  required int height,
  int r = 40,
  int g = 120,
  int b = 210,
}) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(x, y, r, g, b, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

class _FakeVoiceRecorderBackend implements VoiceRecorderBackend {
  bool permissionGranted = true;
  String? currentPath;
  bool started = false;
  bool cancelled = false;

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
    cancelled = false;
    final file = File(path);
    await file.writeAsBytes(
      Uint8List.fromList(<int>[0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]),
      flush: true,
    );
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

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
  Future<VoiceAmplitudeSample> getAmplitude() async =>
      const VoiceAmplitudeSample(currentDbfs: -18.0, maxDbfs: 0.0);

  @override
  Future<void> dispose() async {}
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
    _posCtrl.add(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    lastSpeed = rate;
  }

  @override
  Future<void> dispose() async {
    isDisposed = true;
    await _posCtrl.close();
    await _durCtrl.close();
    await _doneCtrl.close();
  }
}

class _FakeVideoController extends BriskVideoController {
  _FakeVideoController(this.file);

  final File file;
  BriskVideoPlaybackState _state = const BriskVideoPlaybackState();
  bool disposed = false;

  @override
  BriskVideoPlaybackState get state => _state;

  @override
  Future<void> initialize() async {
    _state = _state.copyWith(
      isInitialized: true,
      duration: const Duration(seconds: 42),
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
  Widget buildVideoSurface(BuildContext context) =>
      const ColoredBox(key: Key('fake_mobile_video_surface'), color: Colors.black);

  @override
  Future<void> disposeController() async {
    disposed = true;
    super.dispose();
  }
}

class _FakeMediaPickerBackend implements BriskMediaPickerBackend {
  _FakeMediaPickerBackend({
    this.cameraItem,
    this.galleryItems = const <BriskPickedMediaItem>[],
  });

  final BriskPickedMediaItem? cameraItem;
  final List<BriskPickedMediaItem> galleryItems;

  @override
  Future<BriskPickedMediaItem?> pickCameraImage() async => cameraItem;

  @override
  Future<List<BriskPickedMediaItem>> pickGalleryImages({int? limit}) async =>
      galleryItems;
}

class _StageCMobileMatrix extends FakeMatrixService {
  _StageCMobileMatrix({
    required List<RoomSummary> rooms,
    required Map<String, List<ChatMessage>> messagesByRoom,
    this.mediaBytesBySource = const <String, Uint8List>{},
    this.pendingMediaCompleterBySource = const <String, Completer<Uint8List>>{},
  })  : _rooms = List<RoomSummary>.from(rooms),
        _messagesByRoom = {
          for (final e in messagesByRoom.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _rooms;
  final Map<String, List<ChatMessage>> _messagesByRoom;
  final Map<String, Uint8List> mediaBytesBySource;
  final Map<String, Completer<Uint8List>> pendingMediaCompleterBySource;

  final List<String> downloadedMediaSources = <String>[];
  final List<({String roomId, String body})> textCalls = [];
  final List<
      ({
        String roomId,
        String filename,
        String mimeType,
        String? caption,
        int? width,
        int? height,
        String? blurhash,
        int? durationMs,
        bool isVoice,
        List<int>? waveform,
        int byteLength,
      })> mediaAttachmentCalls = [];
  final List<
      ({
        String roomId,
        String question,
        List<String> options,
        bool disclosed,
      })> pollStartCalls = [];
  final List<
      ({
        String roomId,
        String pollStartEventId,
        List<String> optionIds,
      })> pollResponseCalls = [];
  final List<
      ({
        String roomId,
        String pollStartEventId,
        String fallbackText,
      })> pollEndCalls = [];

  int _seq = 0;

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      const SessionInfo(
        userId: '@me:matrix.example.org',
        deviceId: 'MOBDEV',
        homeserverUrl: 'https://matrix.example.org',
        serverName: 'matrix.example.org',
        accessToken: 'tok',
      );

  @override
  Future<List<RoomSummary>> loadRooms() async => List<RoomSummary>.from(_rooms);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List<ChatMessage>.from(_messagesByRoom[roomId] ?? const <ChatMessage>[]);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:matrix.example.org',
          displayName: 'Me',
          powerLevel: 50,
          role: 'moderator',
        ),
        RoomMember(
          userId: '@alice:matrix.example.org',
          displayName: 'Alice',
          powerLevel: 0,
          role: 'member',
        ),
      ];

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    textCalls.add((roomId: roomId, body: body));
    return 'txt-${++_seq}';
  }

  @override
  Future<Uint8List> downloadMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  }) async {
    downloadedMediaSources.add(mediaSourceJson);
    final pending = pendingMediaCompleterBySource[mediaSourceJson];
    if (pending != null) {
      return pending.future;
    }
    return mediaBytesBySource[mediaSourceJson] ??
        Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
  }

  @override
  Future<String> sendMediaAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
    int? width,
    int? height,
    String? blurhash,
    int? durationMs,
    bool isVoice = false,
    List<int>? waveform,
  }) async {
    final f = File(filePath);
    final len = await f.exists() ? await f.length() : -1;
    mediaAttachmentCalls.add((
      roomId: roomId,
      filename: filename,
      mimeType: mimeType,
      caption: caption,
      width: width,
      height: height,
      blurhash: blurhash,
      durationMs: durationMs,
      isVoice: isVoice,
      waveform: waveform == null ? null : List<int>.of(waveform),
      byteLength: len,
    ));
    return 'media-txn-${++_seq}';
  }

  @override
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) async {
    pollStartCalls.add((
      roomId: roomId,
      question: question,
      options: List<String>.of(options),
      disclosed: disclosed,
    ));
    return 'poll-txn-${++_seq}';
  }

  @override
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) async {
    pollResponseCalls.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      optionIds: List<String>.of(optionIds),
    ));
    return 'vote-txn-${++_seq}';
  }

  @override
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) async {
    pollEndCalls.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      fallbackText: fallbackText,
    ));
    return 'end-txn-${++_seq}';
  }
}

RoomSummary _room({
  String id = '!stagec:matrix.example.org',
  String name = 'Design Chat',
  bool isDirect = false,
}) =>
    RoomSummary(
      id: id,
      displayName: name,
      lastMessage: '',
      unreadCount: 0,
      isDirect: isDirect,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 2,
      lastTimestampMs: 1700000000000,
    );

Future<({AppController ctrl, _StageCMobileMatrix matrix})> _createEnv(
  WidgetTester tester, {
  required List<ChatMessage> messages,
  Map<String, Uint8List> mediaBytes = const <String, Uint8List>{},
  Map<String, Completer<Uint8List>> pendingMedia =
      const <String, Completer<Uint8List>>{},
  AppLanguage language = AppLanguage.en,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  const roomId = '!stagec:matrix.example.org';
  final matrix = _StageCMobileMatrix(
    rooms: <RoomSummary>[_room(id: roomId)],
    messagesByRoom: <String, List<ChatMessage>>{roomId: messages},
    mediaBytesBySource: mediaBytes,
    pendingMediaCompleterBySource: pendingMedia,
  );
  final dir = Directory.systemTemp.createTempSync('brisk_stagec_mobile_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final tempRegistry = SecureMediaTempRegistry(
    baseTempDir: dir,
    restrictPermissions: (_, {required bool isDir}) async {},
  );

  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    secureMediaTempRegistry: tempRegistry,
    storePathResolver: () async => dir.path,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://matrix.example.org',
      username: 'me',
      password: 'password123',
    );
    await ctrl.selectRoom(roomId);
  });
  return (ctrl: ctrl, matrix: matrix);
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

Future<void> _pumpTimeline(
  WidgetTester tester, {
  required AppController controller,
  VoiceMessageService? voiceMessageService,
  BriskFileOpener? fileOpener,
  BriskMediaPickerService? mediaPickerService,
  BriskVideoControllerFactory? videoControllerFactory,
  Size viewport = const Size(390, 844),
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
      home: Directionality(
        textDirection: controller.strings.direction,
        child: MobileTimelineView(
          controller: controller,
          onBack: () {},
          onOpenProfile: () {},
          voiceMessageService: voiceMessageService,
          fileOpener: fileOpener,
          mediaPickerService: mediaPickerService,
          videoControllerFactory: videoControllerFactory,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage C Mobile Timeline Wiring', () {
    testWidgets(
      'mic button opens BriskVoiceRecorderBar (no voiceRecorderNotWired toast) and sends voice note via controller.sendVoiceMessage',
      (tester) async {
        final tempRoot =
            Directory.systemTemp.createTempSync('brisk_mob_voice_rec_');
        addTearDown(
          () => tempRoot.delete(recursive: true).catchError((_) => tempRoot),
        );
        final tempRegistry = SecureMediaTempRegistry(
          baseTempDir: tempRoot,
          restrictPermissions: (_, {required bool isDir}) async {},
        );
        final recorder = _FakeVoiceRecorderBackend();
        final voiceService = VoiceMessageService(
          recorderBackend: recorder,
          playerBackendFactory: _FakeVoicePlayerBackend.new,
          tempRegistry: tempRegistry,
          amplitudePollInterval: const Duration(hours: 1),
          timerTickInterval: const Duration(hours: 1),
        );
        addTearDown(voiceService.dispose);

        final env = await _createEnv(tester, messages: const <ChatMessage>[]);
        await _pumpTimeline(
          tester,
          controller: env.ctrl,
          voiceMessageService: voiceService,
        );

        // Tap mic button -> opens BriskVoiceRecorderBar instead of stub toast.
        expect(find.byKey(const ValueKey('mobile-btn-mic')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('mobile-btn-mic')));
        await _pumpRealIo(tester, until: () => voiceService.isRecordingActive);
        await tester.pump();

        expect(find.byType(BriskVoiceRecorderBar), findsOneWidget);
        expect(
          find.text(env.ctrl.strings.voiceRecorderNotWired),
          findsNothing,
        );
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap Send on recorder bar -> invokes controller.sendVoiceMessage.
        await tester.tap(find.byKey(BriskVoiceRecorderBar.sendButtonKey));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.mediaAttachmentCalls.isNotEmpty,
        );
        await tester.pump();

        expect(find.byType(BriskVoiceRecorderBar), findsNothing);
        expect(env.matrix.mediaAttachmentCalls, hasLength(1));
        final call = env.matrix.mediaAttachmentCalls.single;
        expect(call.isVoice, isTrue);
        expect(call.byteLength, greaterThan(0));
        expect(call.waveform, isNotNull);
        expect(call.waveform, isNotEmpty);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'voice message renders BriskVoiceMessageBubble with lazy decryption and temp cleanup',
      (tester) async {
        final tempRoot =
            Directory.systemTemp.createTempSync('brisk_mob_voice_play_');
        addTearDown(
          () => tempRoot.delete(recursive: true).catchError((_) => tempRoot),
        );
        final tempRegistry = SecureMediaTempRegistry(
          baseTempDir: tempRoot,
          restrictPermissions: (_, {required bool isDir}) async {},
        );
        final players = <_FakeVoicePlayerBackend>[];
        final voiceService = VoiceMessageService(
          recorderBackend: _FakeVoiceRecorderBackend(),
          playerBackendFactory: () {
            final p = _FakeVoicePlayerBackend();
            players.add(p);
            return p;
          },
          tempRegistry: tempRegistry,
          amplitudePollInterval: const Duration(hours: 1),
          timerTickInterval: const Duration(hours: 1),
        );
        addTearDown(voiceService.dispose);

        const roomId = '!stagec:matrix.example.org';
        final voiceMsg = ChatMessage(
          id: r'$voice1',
          roomId: roomId,
          senderId: '@alice:matrix.example.org',
          senderName: 'Alice',
          body: 'voice_1.m4a',
          timestampMs: 1700000001000,
          isOwn: false,
          mediaKind: 'audio',
          mediaFilename: 'voice_1.m4a',
          mediaSourceJson: '{"url":"mxc://example.org/voice1"}',
          mediaDurationMs: 12000,
          isVoiceMessage: true,
          voiceWaveform: const <int>[120, 420, 780, 960, 540, 260],
        );

        final env = await _createEnv(
          tester,
          messages: <ChatMessage>[voiceMsg],
          mediaBytes: <String, Uint8List>{
            '{"url":"mxc://example.org/voice1"}':
                Uint8List.fromList(<int>[0x11, 0x22, 0x33, 0x44]),
          },
        );
        await _pumpTimeline(
          tester,
          controller: env.ctrl,
          voiceMessageService: voiceService,
        );

        expect(find.byType(BriskVoiceMessageBubble), findsOneWidget);
        // Lazy decryption: not downloaded before Play is tapped.
        expect(env.matrix.downloadedMediaSources, isEmpty);
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap Play -> downloads bytes, writes ephemeral temp file, plays.
        await tester.tap(find.byKey(BriskVoiceMessageBubble.playPauseButtonKey));
        await _pumpRealIo(
          tester,
          until: () => players.isNotEmpty && players.first.isPlaying,
        );
        expect(
          env.matrix.downloadedMediaSources,
          contains('{"url":"mxc://example.org/voice1"}'),
        );
        final tempPath = players.first.loadedPath!;
        expect(File(tempPath).existsSync(), isTrue);

        // Unmount timeline -> disposes player and scrubs temp file.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await _pumpRealIo(
          tester,
          until: () => !File(tempPath).existsSync(),
        );
        expect(File(tempPath).existsSync(), isFalse);
      },
    );

    testWidgets(
      'video message renders BriskInlineVideoPlayer lazily and document tap invokes BriskFileOpener',
      (tester) async {
        final tempRoot =
            Directory.systemTemp.createTempSync('brisk_mob_vid_file_');
        addTearDown(
          () => tempRoot.delete(recursive: true).catchError((_) => tempRoot),
        );
        final tempRegistry = SecureMediaTempRegistry(
          baseTempDir: tempRoot,
          restrictPermissions: (_, {required bool isDir}) async {},
        );
        final openedFiles = <({String path, String? type})>[];
        final opener = BriskFileOpener(
          tempRegistry: tempRegistry,
          openInvoker: (path, {String? type}) async {
            openedFiles.add((path: path, type: type));
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );
        final createdVideoControllers = <_FakeVideoController>[];
        final meta =
            BriskBlurHashHelper.extractMetadata(_makeSyntheticPng(width: 64, height: 36))!;

        const roomId = '!stagec:matrix.example.org';
        final videoMsg = ChatMessage(
          id: r'$vid1',
          roomId: roomId,
          senderId: '@alice:matrix.example.org',
          senderName: 'Alice',
          body: 'clip.mp4',
          timestampMs: 1700000001000,
          isOwn: false,
          mediaKind: 'video',
          mediaFilename: 'clip.mp4',
          mediaSourceJson: '{"url":"mxc://example.org/clip1"}',
          mediaWidth: 1280,
          mediaHeight: 720,
          mediaDurationMs: 42000,
          mediaBlurhash: meta.blurHash,
        );
        final fileMsg = ChatMessage(
          id: r'$doc1',
          roomId: roomId,
          senderId: '@alice:matrix.example.org',
          senderName: 'Alice',
          body: 'report.pdf',
          timestampMs: 1700000002000,
          isOwn: false,
          mediaKind: 'file',
          mediaFilename: 'report.pdf',
          mediaSourceJson: '{"url":"mxc://example.org/report1"}',
        );

        final env = await _createEnv(
          tester,
          messages: <ChatMessage>[videoMsg, fileMsg],
          mediaBytes: <String, Uint8List>{
            '{"url":"mxc://example.org/clip1"}':
                Uint8List.fromList(<int>[0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70]),
            '{"url":"mxc://example.org/report1"}':
                Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
          },
        );
        await _pumpTimeline(
          tester,
          controller: env.ctrl,
          fileOpener: opener,
          videoControllerFactory: (file) {
            final c = _FakeVideoController(file);
            createdVideoControllers.add(c);
            return c;
          },
        );

        // Video player renders idle with duration badge and does NOT auto-download.
        expect(find.byType(BriskInlineVideoPlayer), findsOneWidget);
        expect(find.byKey(BriskInlineVideoPlayer.durationPillKey), findsOneWidget);
        expect(env.matrix.downloadedMediaSources, isEmpty);
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap Play on video -> lazily downloads & starts inline playback.
        await tester.tap(find.byKey(BriskInlineVideoPlayer.idlePlayButtonKey));
        await _pumpRealIo(
          tester,
          until: () =>
              createdVideoControllers.isNotEmpty &&
              createdVideoControllers.first.state.isPlaying,
        );
        await tester.pump();
        expect(find.byKey(const Key('fake_mobile_video_surface')), findsOneWidget);
        final videoTempPath = createdVideoControllers.first.file.path;
        expect(File(videoTempPath).existsSync(), isTrue);

        // Tap document attachment -> downloads bytes & invokes BriskFileOpener.
        await tester.tap(find.byKey(const ValueKey(r'mobile-file-attachment-$doc1')));
        await _pumpRealIo(tester, until: () => openedFiles.isNotEmpty);
        expect(openedFiles, hasLength(1));
        expect(openedFiles.single.path, endsWith('report.pdf'));
        expect(openedFiles.single.type, 'application/pdf');
        expect(find.byType(BackdropFilter), findsNothing);

        // Unmount scrubs ephemeral video temp file.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await _pumpRealIo(tester, until: () => !File(videoTempPath).existsSync());
        expect(File(videoTempPath).existsSync(), isFalse);
      },
    );

    testWidgets(
      'attachment sheet shows Camera, Gallery, File, Poll; Camera/Gallery send via BriskMobileMediaSendSheet with inline caption & BlurHash; Poll creates & votes',
      (tester) async {
        final png = _makeSyntheticPng(width: 96, height: 64);
        final picker = BriskMediaPickerService(
          backend: _FakeMediaPickerBackend(
            cameraItem: BriskPickedMediaItem(
              id: 'cam1',
              filename: 'camera_shot.png',
              mimeType: 'image/png',
              bytes: png,
            ),
            galleryItems: <BriskPickedMediaItem>[
              BriskPickedMediaItem(
                id: 'g1',
                filename: 'gal1.png',
                mimeType: 'image/png',
                bytes: png,
              ),
              BriskPickedMediaItem(
                id: 'g2',
                filename: 'gal2.png',
                mimeType: 'image/png',
                bytes: png,
              ),
            ],
          ),
        );

        const roomId = '!stagec:matrix.example.org';
        final pollJson = jsonEncode(<String, dynamic>{
          'question': 'Lunch spot?',
          'kind': 'disclosed',
          'max_selections': 1,
          'ended': false,
          'total_votes': 1,
          'my_votes': <String>[],
          'options': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'opt-pizza',
              'text': 'Pizza',
              'votes': 1,
              'voters': <String>['@alice:matrix.example.org'],
            },
            <String, dynamic>{
              'id': 'opt-tacos',
              'text': 'Tacos',
              'votes': 0,
              'voters': <String>[],
            },
          ],
        });
        final pollMsg = ChatMessage(
          id: r'$poll1',
          roomId: roomId,
          senderId: '@me:matrix.example.org',
          senderName: 'Me',
          body: 'Lunch spot?',
          timestampMs: 1700000003000,
          isOwn: true,
          pollJson: pollJson,
        );

        final env = await _createEnv(
          tester,
          messages: <ChatMessage>[pollMsg],
        );
        await _pumpTimeline(
          tester,
          controller: env.ctrl,
          mediaPickerService: picker,
          viewport: const Size(440, 932),
        );

        // 1. Poll bubble renders & voting invokes controller.voteInPoll.
        expect(find.byType(BriskPollBubble), findsOneWidget);
        expect(find.text('Lunch spot?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey<String>('poll-option-opt-tacos')));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.pollResponseCalls.isNotEmpty,
        );
        expect(env.matrix.pollResponseCalls, hasLength(1));
        expect(env.matrix.pollResponseCalls.single.pollStartEventId, r'$poll1');
        expect(env.matrix.pollResponseCalls.single.optionIds, <String>['opt-tacos']);

        // End poll invokes controller.endPoll.
        await tester.tap(find.byKey(const ValueKey<String>('poll-end-button')));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.pollEndCalls.isNotEmpty,
        );
        expect(env.matrix.pollEndCalls, hasLength(1));
        expect(env.matrix.pollEndCalls.single.pollStartEventId, r'$poll1');

        // 2. Open attachment sheet -> shows Camera, Photos / Gallery, File, Poll.
        await tester.tap(find.byKey(const ValueKey('mobile-attach-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-attach-camera')), findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-attach-gallery')), findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-attach-file')), findsOneWidget);
        expect(find.byKey(const ValueKey('mobile-attach-poll')), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap Camera -> opens BriskMobileMediaSendSheet -> enter inline caption -> Send.
        await tester.tap(find.byKey(const ValueKey('mobile-attach-camera')));
        await tester.pumpAndSettle();
        expect(find.byType(BriskMobileMediaSendSheet), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.enterText(
          find.byKey(BriskMobileMediaSendSheet.captionFieldKey),
          'Sunset photo',
        );
        await tester.pump();
        await tester.tap(find.byKey(BriskMobileMediaSendSheet.sendButtonKey));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.mediaAttachmentCalls.isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(env.matrix.mediaAttachmentCalls, hasLength(1));
        final camSend = env.matrix.mediaAttachmentCalls.single;
        expect(camSend.filename, 'camera_shot.png');
        expect(camSend.caption, 'Sunset photo');
        expect(camSend.width, 96);
        expect(camSend.height, 64);
        expect(camSend.blurhash, isNotNull);
        expect(camSend.blurhash!.length, greaterThanOrEqualTo(6));
        // Inline caption only — NO detached second text message!
        expect(env.matrix.textCalls, isEmpty);

        // 2b. Open attachment sheet -> tap Photos / Gallery -> sends multiple photos.
        await tester.tap(find.byKey(const ValueKey('mobile-attach-btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mobile-attach-gallery')));
        await tester.pumpAndSettle();
        expect(find.byType(BriskMobileMediaSendSheet), findsOneWidget);
        await tester.tap(find.byKey(BriskMobileMediaSendSheet.sendButtonKey));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.mediaAttachmentCalls.length >= 3,
        );
        await tester.pumpAndSettle();
        expect(env.matrix.mediaAttachmentCalls, hasLength(3));
        expect(env.matrix.mediaAttachmentCalls[1].filename, 'gal1.png');
        expect(env.matrix.mediaAttachmentCalls[2].filename, 'gal2.png');

        // 3. Open attachment sheet -> tap Poll -> fill CreatePollDialog -> invokes sendPollStart.
        await tester.tap(find.byKey(const ValueKey('mobile-attach-btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mobile-attach-poll')));
        await tester.pumpAndSettle();
        expect(find.byType(CreatePollDialog), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.enterText(
          find.byKey(const ValueKey<String>('poll-question-input')),
          'Ship today?',
        );
        await tester.enterText(
          find.byKey(const ValueKey<String>('poll-option-input-0')),
          'Yes',
        );
        await tester.enterText(
          find.byKey(const ValueKey<String>('poll-option-input-1')),
          'Tomorrow',
        );
        await tester.tap(find.byKey(const ValueKey<String>('poll-submit-button')));
        await _pumpRealIo(
          tester,
          until: () => env.matrix.pollStartCalls.isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(env.matrix.pollStartCalls, hasLength(1));
        expect(env.matrix.pollStartCalls.single.question, 'Ship today?');
        expect(
          env.matrix.pollStartCalls.single.options,
          <String>['Yes', 'Tomorrow'],
        );
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'formattedBody renders BriskRichTextMessage with tap-to-reveal spoiler and image bubble shows BlurHash placeholder while loading',
      (tester) async {
        final png = _makeSyntheticPng(width: 120, height: 60);
        final meta = BriskBlurHashHelper.extractMetadata(png)!;
        final imageCompleter = Completer<Uint8List>();

        const roomId = '!stagec:matrix.example.org';
        final richMsg = ChatMessage(
          id: r'$rich1',
          roomId: roomId,
          senderId: '@alice:matrix.example.org',
          senderName: 'Alice',
          body: 'Watch out: secret ending',
          formattedBody:
              '<strong>Watch out</strong>: <span data-mx-spoiler="Plot">secret ending</span>',
          timestampMs: 1700000004000,
          isOwn: false,
        );
        final imgMsg = ChatMessage(
          id: r'$img1',
          roomId: roomId,
          senderId: '@alice:matrix.example.org',
          senderName: 'Alice',
          body: 'photo.png',
          timestampMs: 1700000005000,
          isOwn: false,
          mediaKind: 'image',
          mediaFilename: 'photo.png',
          mediaSourceJson: '{"url":"mxc://example.org/img1"}',
          mediaWidth: 120,
          mediaHeight: 60,
          mediaBlurhash: meta.blurHash,
        );

        final env = await _createEnv(
          tester,
          messages: <ChatMessage>[richMsg, imgMsg],
          pendingMedia: <String, Completer<Uint8List>>{
            '{"url":"mxc://example.org/img1"}': imageCompleter,
          },
        );
        await _pumpTimeline(tester, controller: env.ctrl);

        // Rich text renders BriskRichTextMessage & spoiler starts hidden.
        expect(find.byType(BriskRichTextMessage), findsOneWidget);
        final spoilerFinder =
            find.byKey(const ValueKey<String>(r'mobile-spoiler-$rich1-0'));
        expect(spoilerFinder, findsOneWidget);
        expect(find.textContaining('Spoiler: Plot'), findsOneWidget);
        expect(find.textContaining('secret ending'), findsNothing);

        // Tapping spoiler reveals hidden text.
        await tester.tap(spoilerFinder);
        await tester.pump();
        expect(find.textContaining('secret ending'), findsOneWidget);

        // Image bubble displays BlurHash placeholder respecting 2:1 aspect ratio while loading.
        final blurFinder = find.byKey(const ValueKey('mobile-image-blurhash'));
        expect(blurFinder, findsOneWidget);
        final blurSize = tester.getSize(blurFinder);
        expect(blurSize.width / blurSize.height, closeTo(2.0, 0.15));

        // Zero BackdropFilter anywhere.
        expect(find.byType(BackdropFilter), findsNothing);

        // Complete pending future cleanly.
        imageCompleter.complete(png);
        await tester.pump();
      },
    );
  });
}
