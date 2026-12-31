import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/file_opener_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/secure_media_temp.dart';
import 'package:brisk/services/voice_message_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/timeline_pane.dart';
import 'package:brisk/ui/widgets/inline_video_player.dart';
import 'package:brisk/ui/widgets/poll_widgets.dart';
import 'package:brisk/ui/widgets/rich_text_message.dart';
import 'package:brisk/ui/widgets/voice_message_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

class _FakeRecorderBackend implements VoiceRecorderBackend {
  String? lastPath;
  bool cancelled = false;

  @override
  Future<bool> hasPermission({bool request = true}) async => true;

  @override
  Future<void> start({
    required String path,
    int bitRate = 64000,
    int sampleRate = 44100,
  }) async {
    lastPath = path;
    await File(path).writeAsBytes(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<String?> stop() async => lastPath;

  @override
  Future<void> cancel() async {
    cancelled = true;
  }

  @override
  Future<VoiceAmplitudeSample> getAmplitude() async =>
      const VoiceAmplitudeSample(currentDbfs: -18.0, maxDbfs: -6.0);

  @override
  Future<void> dispose() async {}
}

class _FakePlayerBackend implements VoicePlayerBackend {
  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration>.broadcast();
  final _completeCtrl = StreamController<void>.broadcast();
  bool playing = false;
  String? sourcePath;

  @override
  Stream<Duration> get onPositionChanged => _posCtrl.stream;

  @override
  Stream<Duration> get onDurationChanged => _durCtrl.stream;

  @override
  Stream<void> get onPlayerComplete => _completeCtrl.stream;

  @override
  Future<void> setSourceFile(String path, {String? mimeType}) async {
    sourcePath = path;
  }

  @override
  Future<void> play() async {
    playing = true;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> stop() async {
    playing = false;
  }

  @override
  Future<void> seek(Duration position) async {
    _posCtrl.add(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await _posCtrl.close();
    await _durCtrl.close();
    await _completeCtrl.close();
  }
}

class _StageCMatrixService extends FakeMatrixService {
  _StageCMatrixService({
    required this.roomsFixture,
    required this.messagesByRoom,
    this.mediaBytesBySource = const {},
    this.pendingMediaCompleter,
  });

  final List<RoomSummary> roomsFixture;
  final Map<String, List<ChatMessage>> messagesByRoom;
  final Map<String, Uint8List> mediaBytesBySource;
  final Completer<Uint8List>? pendingMediaCompleter;

  final List<
      ({
        String roomId,
        String filename,
        String mimeType,
        bool isVoice,
        int? durationMs,
        List<int>? waveform,
        int? width,
        int? height,
        String? blurhash,
      })> sentMedia = [];

  final List<
      ({
        String roomId,
        String question,
        List<String> options,
        bool disclosed,
      })> pollStarts = [];

  final List<
      ({
        String roomId,
        String pollStartEventId,
        List<String> optionIds,
      })> pollVotes = [];

  final List<
      ({
        String roomId,
        String pollStartEventId,
        String fallbackText,
      })> pollEnds = [];

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async {
    return const SessionInfo(
      userId: '@me:example.org',
      deviceId: 'DEV1',
      homeserverUrl: 'https://example.org',
      serverName: 'example.org',
      accessToken: 'tok',
    );
  }

  @override
  Future<List<RoomSummary>> loadRooms() async => List.from(roomsFixture);

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async =>
      List.from(messagesByRoom[roomId] ?? const <ChatMessage>[]);

  @override
  Future<List<RoomMember>> loadRoomMembers(String roomId) async => const [
        RoomMember(
          userId: '@me:example.org',
          displayName: 'Me',
          powerLevel: 50,
          role: 'moderator',
        ),
        RoomMember(
          userId: '@alice:example.org',
          displayName: 'Alice',
          powerLevel: 0,
          role: 'member',
        ),
      ];

  @override
  Future<Uint8List> downloadMediaBytes(
    String mediaSourceJson, {
    String? roomId,
    String? mediaKind,
  }) async {
    if (pendingMediaCompleter != null &&
        mediaSourceJson == 'pending-blurhash-image') {
      return pendingMediaCompleter!.future;
    }
    return mediaBytesBySource[mediaSourceJson] ??
        Uint8List.fromList([0x00, 0x01, 0x02, 0x03]);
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
    sentMedia.add((
      roomId: roomId,
      filename: filename,
      mimeType: mimeType,
      isVoice: isVoice,
      durationMs: durationMs,
      waveform: waveform,
      width: width,
      height: height,
      blurhash: blurhash,
    ));
    return 'txn-media-${sentMedia.length}';
  }

  @override
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) async {
    pollStarts.add((
      roomId: roomId,
      question: question,
      options: options,
      disclosed: disclosed,
    ));
    return 'txn-poll-start-${pollStarts.length}';
  }

  @override
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) async {
    pollVotes.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      optionIds: optionIds,
    ));
    return 'txn-poll-vote-${pollVotes.length}';
  }

  @override
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) async {
    pollEnds.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      fallbackText: fallbackText,
    ));
    return 'txn-poll-end-${pollEnds.length}';
  }
}

Future<({AppController ctrl, _StageCMatrixService matrix})> _makeController(
  WidgetTester tester, {
  required List<RoomSummary> rooms,
  required Map<String, List<ChatMessage>> messagesByRoom,
  required String selectRoomId,
  Map<String, Uint8List> mediaBytesBySource = const {},
  Completer<Uint8List>? pendingMediaCompleter,
  SecureMediaTempRegistry? tempRegistry,
  AppLanguage language = AppLanguage.en,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_stage_c_desk_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final matrix = _StageCMatrixService(
    roomsFixture: rooms,
    messagesByRoom: messagesByRoom,
    mediaBytesBySource: mediaBytesBySource,
    pendingMediaCompleter: pendingMediaCompleter,
  );
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    appLockService: _NoopLock(),
    storePathResolver: () async => dir.path,
    secureMediaTempRegistry: tempRegistry,
  );
  ctrl.animationsEnabled = false;
  ctrl.language = language;
  ctrl.isWindowFocused = true;
  await tester.runAsync(() async {
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'me',
      password: 'pw',
    );
    await ctrl.selectRoom(selectRoomId);
  });
  addTearDown(ctrl.dispose);
  return (ctrl: ctrl, matrix: matrix);
}

Widget _wrapTimeline(
  AppController ctrl, {
  VoiceMessageService? voiceService,
  BriskFileOpener? fileOpener,
}) {
  return MaterialApp(
    theme: BriskTheme.build(
      Brightness.dark,
      BriskAccent.azure,
      preset: BriskThemePreset.nightBlue,
    ),
    home: ListenableBuilder(
      listenable: ctrl,
      builder: (_, _) => Directionality(
        textDirection: ctrl.strings.direction,
        child: Scaffold(
          body: TimelinePane(
            controller: ctrl,
            voiceMessageService: voiceService,
            fileOpener: fileOpener,
          ),
        ),
      ),
    ),
  );
}

const _sampleRoomId = '!stagec:example.org';
const _sampleRoom = RoomSummary(
  id: _sampleRoomId,
  displayName: 'Stage C Desktop Room',
  lastMessage: '',
  unreadCount: 0,
  isDirect: false,
  isEncrypted: true,
  isAdminRoom: false,
  isPinned: false,
  memberCount: 2,
);

Future<void> _pumpRealIo(
  WidgetTester tester, {
  bool Function()? until,
  int maxCycles = 40,
}) async {
  for (var i = 0; i < maxCycles; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
    if (until != null && until()) return;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  testWidgets(
    'Mic button opens BriskVoiceRecorderBar (no voiceRecorderNotWired toast) and sending invokes sendVoiceMessage',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('brisk_voice_temp_');
      addTearDown(() => tempDir.delete(recursive: true).catchError((_) => tempDir));
      final tempRegistry = SecureMediaTempRegistry(
        baseTempDir: tempDir,
        restrictPermissions: (_, {required isDir}) async {},
      );
      final recorder = _FakeRecorderBackend();
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final voiceService = VoiceMessageService(
        recorderBackend: recorder,
        playerBackendFactory: _FakePlayerBackend.new,
        tempRegistry: tempRegistry,
        amplitudePollInterval: const Duration(hours: 1),
        timerTickInterval: const Duration(hours: 1),
        clock: () => now,
      );
      addTearDown(voiceService.dispose);

      final env = await _makeController(
        tester,
        rooms: const [_sampleRoom],
        messagesByRoom: const {_sampleRoomId: []},
        selectRoomId: _sampleRoomId,
        tempRegistry: tempRegistry,
      );

      await tester.pumpWidget(
        _wrapTimeline(env.ctrl, voiceService: voiceService),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('btn-mic')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('btn-mic')));
      await _pumpRealIo(
        tester,
        until: () => find.byType(BriskVoiceRecorderBar).evaluate().isNotEmpty,
      );

      // BriskVoiceRecorderBar replaces composer; no stub snackbar shown.
      expect(find.byType(BriskVoiceRecorderBar), findsOneWidget);
      expect(find.text(env.ctrl.strings.voiceRecorderNotWired), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);

      // Advance fake clock and send the voice note.
      now = now.add(const Duration(seconds: 4));
      await tester.runAsync(() async {
        await voiceService.sampleAmplitudeNow();
      });
      await tester.tap(find.byKey(BriskVoiceRecorderBar.sendButtonKey));
      await _pumpRealIo(
        tester,
        until: () => env.matrix.sentMedia.isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.byType(BriskVoiceRecorderBar), findsNothing);
      expect(env.ctrl.sendError, isNull);
      expect(env.matrix.sentMedia, hasLength(1));
      expect(env.matrix.sentMedia.single.isVoice, isTrue);
      expect(env.matrix.sentMedia.single.durationMs, 4000);
      expect(env.matrix.sentMedia.single.waveform, isNotNull);
      expect(env.matrix.sentMedia.single.waveform, isNotEmpty);
    },
  );

  testWidgets(
    'Timeline renders BriskVoiceMessageBubble, BriskInlineVideoPlayer with duration pill, BriskFileOpener document tap, BlurHash image placeholder, and BriskRichTextMessage with tap-to-reveal spoiler (zero BackdropFilter)',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('brisk_media_temp_');
      addTearDown(() => tempDir.delete(recursive: true).catchError((_) => tempDir));
      final tempRegistry = SecureMediaTempRegistry(
        baseTempDir: tempDir,
        restrictPermissions: (_, {required isDir}) async {},
      );
      final openedPaths = <({String path, String? type})>[];
      final fileOpener = BriskFileOpener(
        tempRegistry: tempRegistry,
        openInvoker: (filePath, {String? type}) async {
          openedPaths.add((path: filePath, type: type));
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );
      final voiceService = VoiceMessageService(
        recorderBackend: _FakeRecorderBackend(),
        playerBackendFactory: _FakePlayerBackend.new,
        tempRegistry: tempRegistry,
      );
      addTearDown(voiceService.dispose);

      final imageCompleter = Completer<Uint8List>();
      final nowMs = DateTime(2026, 1, 1, 12, 0).millisecondsSinceEpoch;

      final msgs = <ChatMessage>[
        ChatMessage(
          id: r'$voice1',
          roomId: _sampleRoomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'voice_note.m4a',
          timestampMs: nowMs,
          isOwn: false,
          mediaKind: 'audio',
          mediaFilename: 'voice_note.m4a',
          mediaSourceJson: 'mxc-voice-1',
          mediaDurationMs: 12000,
          isVoiceMessage: true,
          voiceWaveform: const [200, 500, 800, 400, 900],
        ),
        ChatMessage(
          id: r'$video1',
          roomId: _sampleRoomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'clip.mp4',
          timestampMs: nowMs + 60000,
          isOwn: false,
          mediaKind: 'video',
          mediaFilename: 'clip.mp4',
          mediaSourceJson: 'mxc-video-1',
          mediaDurationMs: 95000,
          mediaWidth: 1280,
          mediaHeight: 720,
          mediaBlurhash: 'L6PZfSi_.AyE_3t7t7R**0o#DgR4',
        ),
        ChatMessage(
          id: r'$file1',
          roomId: _sampleRoomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'report.pdf',
          timestampMs: nowMs + 120000,
          isOwn: false,
          mediaKind: 'file',
          mediaFilename: 'report.pdf',
          mediaSourceJson: 'mxc-file-1',
        ),
        ChatMessage(
          id: r'$img1',
          roomId: _sampleRoomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'photo.jpg',
          timestampMs: nowMs + 180000,
          isOwn: false,
          mediaKind: 'image',
          mediaFilename: 'photo.jpg',
          mediaSourceJson: 'pending-blurhash-image',
          mediaWidth: 800,
          mediaHeight: 400,
          mediaBlurhash: 'L6PZfSi_.AyE_3t7t7R**0o#DgR4',
        ),
        ChatMessage(
          id: r'$rich1',
          roomId: _sampleRoomId,
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Secret: hidden plot twist',
          formattedBody:
              '<strong>Secret:</strong> <span data-mx-spoiler="plot">hidden plot twist</span>',
          timestampMs: nowMs + 240000,
          isOwn: false,
        ),
      ];

      final env = await _makeController(
        tester,
        rooms: const [_sampleRoom],
        messagesByRoom: {_sampleRoomId: msgs},
        selectRoomId: _sampleRoomId,
        mediaBytesBySource: {
          'mxc-file-1': Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
          'mxc-voice-1': Uint8List.fromList([0x00, 0x00, 0x00, 0x20]),
        },
        pendingMediaCompleter: imageCompleter,
      );

      await tester.pumpWidget(
        _wrapTimeline(
          env.ctrl,
          voiceService: voiceService,
          fileOpener: fileOpener,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 1. Voice bubble rendered
      expect(find.byType(BriskVoiceMessageBubble), findsOneWidget);

      // 2. Inline video player rendered with 01:35 duration badge
      expect(find.byType(BriskInlineVideoPlayer), findsOneWidget);
      expect(find.byKey(BriskInlineVideoPlayer.durationPillKey), findsOneWidget);
      expect(find.text('01:35'), findsOneWidget);

      // 3. BlurHash placeholder rendered with aspect-ratio sizing while loading
      expect(find.byKey(const ValueKey('image-blurhash-preview')), findsOneWidget);
      final placeholderSize = tester.getSize(
        find.byKey(const ValueKey('image-aspect-placeholder')),
      );
      expect(placeholderSize.width / placeholderSize.height, closeTo(2.0, 0.15));

      // 4. Document file tap invokes BriskFileOpener and save button is preserved
      final fileOpenFinder = find.byKey(const ValueKey(r'file-open-tap-$file1'));
      expect(find.byKey(const ValueKey(r'file-save-btn-$file1')), findsOneWidget);
      await tester.ensureVisible(fileOpenFinder);
      await tester.pump();
      await tester.tap(fileOpenFinder);
      // Allow outer double-tap recognizer timeout to resolve single-tap.
      await tester.pump(const Duration(milliseconds: 350));
      await _pumpRealIo(tester, until: () => openedPaths.isNotEmpty);
      expect(openedPaths, hasLength(1));
      expect(openedPaths.single.path, endsWith('.pdf'));
      expect(openedPaths.single.type, 'application/pdf');

      // 5. Rich text & tap-to-reveal spoiler
      expect(find.byType(BriskRichTextMessage), findsOneWidget);
      expect(find.text('Spoiler: plot'), findsOneWidget);
      expect(find.text('hidden plot twist', findRichText: true), findsNothing);
      await tester.tap(find.byKey(const ValueKey(r'brisk-spoiler-$rich1-0')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text('hidden plot twist', findRichText: true),
        findsOneWidget,
      );

      // 6. Zero BackdropFilter anywhere
      expect(find.byType(BackdropFilter), findsNothing);

      // Complete pending future cleanly before teardown.
      imageCompleter.complete(Uint8List(0));
      await tester.pump();
    },
  );

  testWidgets(
    'Poll message renders BriskPollBubble with voteInPoll/endPoll wiring, and Create Poll menu opens CreatePollDialog and submits sendPollStart',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pollJson = jsonEncode({
        'question': 'Lunch spot?',
        'kind': 'disclosed',
        'max_selections': 1,
        'ended': false,
        'end_timestamp_ms': null,
        'total_votes': 1,
        'my_votes': <String>[],
        'options': [
          {
            'id': 'opt-pizza',
            'text': 'Pizza',
            'votes': 1,
            'voters': ['@alice:example.org'],
          },
          {
            'id': 'opt-sushi',
            'text': 'Sushi',
            'votes': 0,
            'voters': <String>[],
          },
        ],
      });

      final pollMsg = ChatMessage(
        id: r'$poll1',
        roomId: _sampleRoomId,
        senderId: '@me:example.org',
        senderName: 'Me',
        body: 'Lunch spot?',
        timestampMs: DateTime(2026, 1, 1, 12, 0).millisecondsSinceEpoch,
        isOwn: true,
        pollJson: pollJson,
      );

      final env = await _makeController(
        tester,
        rooms: const [_sampleRoom],
        messagesByRoom: {_sampleRoomId: [pollMsg]},
        selectRoomId: _sampleRoomId,
      );

      await tester.pumpWidget(_wrapTimeline(env.ctrl));
      await tester.pumpAndSettle();

      // Poll bubble renders and tapping option invokes voteInPoll.
      expect(find.byType(BriskPollBubble), findsOneWidget);
      expect(find.text('Lunch spot?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('poll-option-opt-sushi')));
      await tester.pumpAndSettle();

      expect(env.matrix.pollVotes, hasLength(1));
      expect(env.matrix.pollVotes.single.roomId, _sampleRoomId);
      expect(env.matrix.pollVotes.single.pollStartEventId, r'$poll1');
      expect(env.matrix.pollVotes.single.optionIds, const ['opt-sushi']);

      // Tapping End poll invokes endPoll.
      await tester.tap(find.byKey(const ValueKey('poll-end-button')));
      await tester.pumpAndSettle();
      expect(env.matrix.pollEnds, hasLength(1));
      expect(env.matrix.pollEnds.single.pollStartEventId, r'$poll1');

      // Open attachment menu -> Create poll -> submit CreatePollDialog -> sendPollStart.
      await tester.tap(find.byKey(const ValueKey('desktop-attach-menu-btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('desktop-create-poll-menu-item')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CreatePollDialog), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('poll-question-input')),
        'Release day?',
      );
      await tester.enterText(
        find.byKey(const ValueKey('poll-option-input-0')),
        'Friday',
      );
      await tester.enterText(
        find.byKey(const ValueKey('poll-option-input-1')),
        'Monday',
      );
      await tester.tap(find.byKey(const ValueKey('poll-submit-button')));
      await tester.pumpAndSettle();

      expect(find.byType(CreatePollDialog), findsNothing);
      expect(env.matrix.pollStarts, hasLength(1));
      expect(env.matrix.pollStarts.single.roomId, _sampleRoomId);
      expect(env.matrix.pollStarts.single.question, 'Release day?');
      expect(env.matrix.pollStarts.single.options, const ['Friday', 'Monday']);
      expect(env.matrix.pollStarts.single.disclosed, isTrue);
      expect(find.byType(BackdropFilter), findsNothing);
    },
  );
}
