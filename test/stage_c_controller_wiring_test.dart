import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/notification_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/background_account_watcher.dart';
import 'package:brisk/services/chat_notification_rules.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/secure_media_temp.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/chat_list_pane.dart';
import 'package:brisk/ui/info_panel.dart';
import 'package:brisk/ui/mobile/mobile_chat_list_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _RecordedNotif {
  const _RecordedNotif({
    required this.id,
    required this.roomId,
    required this.accountUserId,
    required this.body,
  });

  final String id;
  final String? roomId;
  final String? accountUserId;
  final String body;
}

class _SpyNotificationService extends NotificationService {
  final List<_RecordedNotif> shown = [];

  @override
  Future<void> showMessageNotification({
    required String id,
    required String title,
    required String accountLabel,
    required String body,
    required BriskNotifSound sound,
    Uint8List? avatarBytes,
    bool isLocked = false,
    bool isGroup = false,
    String? senderName,
    String? roomId,
    String? accountUserId,
  }) async {
    shown.add(_RecordedNotif(
      id: id,
      roomId: roomId,
      accountUserId: accountUserId,
      body: body,
    ));
  }
}

class _NoopSoundService extends SoundService {
  @override
  Future<void> playNotification(BriskNotifSound sound) async {}
}

class _StageCMatrixService extends FakeMatrixService {
  final StreamController<List<RoomSummary>> _roomsCtrl =
      StreamController<List<RoomSummary>>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};

  final List<({String roomId, String mode})> notifModeCalls = [];
  bool throwOnSetNotificationMode = false;

  final List<({String roomId, String body})> textCalls = [];
  final List<({String roomId, String replyToEventId, String body})> replyCalls =
      [];
  final List<
      ({
        String roomId,
        String body,
        String formattedBody,
        String? replyToEventId,
      })> formattedCalls = [];

  final List<
      ({
        String roomId,
        String filePath,
        int fileBytesLength,
        String filename,
        String mimeType,
        String? caption,
        int? width,
        int? height,
        String? blurhash,
        int? durationMs,
        bool isVoice,
        List<int>? waveform,
      })> mediaCalls = [];

  final List<({String roomId, String transactionId})> cancelCalls = [];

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

  Object? nextPollError;
  Completer<String>? nextMediaCompleter;
  Completer<void>? onMediaCallStarted;
  int _txnSeq = 0;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      _msgCtrls
          .putIfAbsent(roomId, () => StreamController<List<ChatMessage>>.broadcast())
          .stream;

  void emitRooms(List<RoomSummary> rooms) => _roomsCtrl.add(rooms);

  void emitRoomMessages(String roomId, List<ChatMessage> msgs) {
    _msgCtrls
        .putIfAbsent(roomId, () => StreamController<List<ChatMessage>>.broadcast())
        .add(msgs);
  }

  @override
  Future<void> setRoomNotificationMode({
    required String roomId,
    required String mode,
  }) async {
    notifModeCalls.add((roomId: roomId, mode: mode));
    if (throwOnSetNotificationMode) {
      throw Exception('SocketException: offline');
    }
  }

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    textCalls.add((roomId: roomId, body: body));
    return 'text-txn-${++_txnSeq}';
  }

  @override
  Future<String> sendReplyMessage({
    required String roomId,
    required String replyToEventId,
    required String body,
  }) async {
    replyCalls.add((
      roomId: roomId,
      replyToEventId: replyToEventId,
      body: body,
    ));
    return 'reply-txn-${++_txnSeq}';
  }

  @override
  Future<String> sendFormattedMessage({
    required String roomId,
    required String body,
    required String formattedBody,
    String? replyToEventId,
  }) async {
    formattedCalls.add((
      roomId: roomId,
      body: body,
      formattedBody: formattedBody,
      replyToEventId: replyToEventId,
    ));
    return 'fmt-txn-${++_txnSeq}';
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
    mediaCalls.add((
      roomId: roomId,
      filePath: filePath,
      fileBytesLength: len,
      filename: filename,
      mimeType: mimeType,
      caption: caption,
      width: width,
      height: height,
      blurhash: blurhash,
      durationMs: durationMs,
      isVoice: isVoice,
      waveform: waveform == null ? null : List<int>.of(waveform),
    ));
    if (onMediaCallStarted != null && !onMediaCallStarted!.isCompleted) {
      onMediaCallStarted!.complete();
    }
    if (nextMediaCompleter != null) {
      final c = nextMediaCompleter!;
      nextMediaCompleter = null;
      return c.future;
    }
    return 'media-txn-${++_txnSeq}';
  }

  @override
  Future<bool> cancelPendingSend({
    required String roomId,
    required String transactionId,
  }) async {
    cancelCalls.add((roomId: roomId, transactionId: transactionId));
    return true;
  }

  @override
  Future<String> sendPollStart({
    required String roomId,
    required String question,
    required List<String> options,
    bool disclosed = true,
  }) async {
    if (nextPollError != null) {
      final err = nextPollError!;
      nextPollError = null;
      throw err;
    }
    pollStartCalls.add((
      roomId: roomId,
      question: question,
      options: List<String>.of(options),
      disclosed: disclosed,
    ));
    return 'poll-start-txn-${++_txnSeq}';
  }

  @override
  Future<String> sendPollResponse({
    required String roomId,
    required String pollStartEventId,
    required List<String> optionIds,
  }) async {
    if (nextPollError != null) {
      final err = nextPollError!;
      nextPollError = null;
      throw err;
    }
    pollResponseCalls.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      optionIds: List<String>.of(optionIds),
    ));
    return 'poll-vote-txn-${++_txnSeq}';
  }

  @override
  Future<String> sendPollEnd({
    required String roomId,
    required String pollStartEventId,
    required String fallbackText,
  }) async {
    if (nextPollError != null) {
      final err = nextPollError!;
      nextPollError = null;
      throw err;
    }
    pollEndCalls.add((
      roomId: roomId,
      pollStartEventId: pollStartEventId,
      fallbackText: fallbackText,
    ));
    return 'poll-end-txn-${++_txnSeq}';
  }

  @override
  Future<void> dispose() async {
    await _roomsCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

class _Harness {
  _Harness({
    required this.ctrl,
    required this.matrix,
    required this.notifs,
    required this.tempRegistry,
    required this.setClock,
  });

  final AppController ctrl;
  final _StageCMatrixService matrix;
  final _SpyNotificationService notifs;
  final SecureMediaTempRegistry tempRegistry;
  final void Function(DateTime next) setClock;
}

Future<_Harness> _createHarness({
  bool twoAccounts = false,
  DateTime? initialClock,
}) async {
  var currentClock = initialClock ?? DateTime.utc(2026, 7, 1, 12, 0, 0);
  final storeDir = Directory.systemTemp.createTempSync('brisk_stage_c_ctrl_');
  final mediaDir = Directory.systemTemp.createTempSync('brisk_stage_c_media_');
  addTearDown(() async {
    if (await storeDir.exists()) {
      await storeDir.delete(recursive: true).catchError((_) => storeDir);
    }
    if (await mediaDir.exists()) {
      await mediaDir.delete(recursive: true).catchError((_) => mediaDir);
    }
  });

  final storage = InMemorySecureStorage();
  const alice = SessionInfo(
    userId: '@alice:example.org',
    deviceId: 'ALICE_DEV',
    homeserverUrl: 'https://example.com',
    serverName: 'example.org',
    accessToken: 'alice-tok',
  );
  await storage.saveSession(alice);
  if (twoAccounts) {
    const bob = SessionInfo(
      userId: '@bob:example.org',
      deviceId: 'BOB_DEV',
      homeserverUrl: 'https://example.com',
      serverName: 'example.org',
      accessToken: 'bob-tok',
    );
    await storage.saveSession(bob);
  }
  await storage.setActiveAccount(alice.userId);

  final matrix = _StageCMatrixService();
  final notifs = _SpyNotificationService();
  final tempRegistry = SecureMediaTempRegistry(
    baseTempDir: mediaDir,
    restrictPermissions: (_, {required isDir}) async {},
  );
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: storage,
    notificationService: notifs,
    soundService: _NoopSoundService(),
    secureMediaTempRegistry: tempRegistry,
    storePathResolver: () async => storeDir.path,
    now: () => currentClock,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.animationsEnabled = false;
  await ctrl.initialize();
  addTearDown(ctrl.dispose);

  return _Harness(
    ctrl: ctrl,
    matrix: matrix,
    notifs: notifs,
    tempRegistry: tempRegistry,
    setClock: (next) => currentClock = next,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Stage C #11a: Per-chat notification rules, gating & isolation', () {
    test(
      'timed mute suppresses foreground & background alerts, syncs Matrix mode, tolerates offline, and auto-expires cleanly',
      () async {
        final t0 = DateTime.utc(2026, 7, 1, 12, 0, 0);
        final h = await _createHarness(twoAccounts: true, initialClock: t0);
        final ctrl = h.ctrl;
        final matrix = h.matrix;
        final notifs = h.notifs;

        // Window unfocused so foreground notifications are eligible.
        ctrl.isWindowFocused = false;

        // Seed rooms stream with an initial batch first.
        matrix.emitRooms(const [
          RoomSummary(
            id: '!dm:example.org',
            displayName: 'Bob',
            lastMessage: 'initial',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: 1000,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);

        // Apply 1h timed mute while offline push-rule sync throws.
        matrix.throwOnSetNotificationMode = true;
        final mute1h = ChatNotificationRule.mute1Hour(now: t0);
        await ctrl.setChatNotificationRule('!dm:example.org', mute1h);

        expect(ctrl.isMuted('!dm:example.org'), isTrue);
        expect(ctrl.notificationRuleForRoom('!dm:example.org'), mute1h);
        expect(
          matrix.notifModeCalls.last,
          (roomId: '!dm:example.org', mode: 'muted'),
        );

        // Before expiry: foreground roomsStream update is suppressed.
        h.setClock(t0.add(const Duration(minutes: 30)));
        matrix.emitRooms(const [
          RoomSummary(
            id: '!dm:example.org',
            displayName: 'Bob',
            lastMessage: 'Hey @alice are you there?',
            unreadCount: 1,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: 2000,
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(notifs.shown, isEmpty);

        // After 1h expiry: timed mute auto-expires -> isMuted becomes false & notifies!
        h.setClock(t0.add(const Duration(hours: 1, seconds: 1)));
        expect(ctrl.isMuted('!dm:example.org'), isFalse);
        expect(
          ctrl.notificationRuleForRoom('!dm:example.org'),
          ChatNotificationRule.all,
        );

        matrix.emitRooms(const [
          RoomSummary(
            id: '!dm:example.org',
            displayName: 'Bob',
            lastMessage: 'After expiry hello!',
            unreadCount: 2,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: 3000,
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(notifs.shown.length, 1);
        expect(notifs.shown.single.roomId, '!dm:example.org');
      },
    );

    test(
      'mentions-only mode gates foreground & background alerts and respects BUG-A2-03 per-account isolation',
      () async {
        final t0 = DateTime.utc(2026, 7, 1, 12, 0, 0);
        final h = await _createHarness(twoAccounts: true, initialClock: t0);
        final ctrl = h.ctrl;
        final matrix = h.matrix;
        final notifs = h.notifs;

        ctrl.isWindowFocused = false;

        // Alice sets mentions-only on !team:example.org.
        await ctrl.setChatNotificationRule(
          '!team:example.org',
          ChatNotificationRule.mentionsOnly,
        );
        expect(ctrl.isMuted('!team:example.org'), isFalse);
        expect(
          ctrl.notificationRuleForRoom('!team:example.org'),
          ChatNotificationRule.mentionsOnly,
        );
        expect(
          matrix.notifModeCalls.last,
          (roomId: '!team:example.org', mode: 'mentions_only'),
        );

        // Seed rooms stream & select !team:example.org so roomMessagesStream is active.
        matrix.emitRooms(const [
          RoomSummary(
            id: '!team:example.org',
            displayName: 'Team',
            lastMessage: 'seed',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 4,
            lastTimestampMs: 1000,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        await ctrl.selectRoom('!team:example.org');

        // Emit non-mention message in roomMessagesStream -> suppressed.
        matrix.emitRoomMessages('!team:example.org', [
          const ChatMessage(
            id: r'$msg-1',
            roomId: '!team:example.org',
            senderId: '@carol:example.org',
            senderName: 'Carol',
            body: 'General team chatter',
            timestampMs: 2000,
            isOwn: false,
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(notifs.shown, isEmpty);

        // Emit mention of @alice -> notifies!
        matrix.emitRoomMessages('!team:example.org', [
          const ChatMessage(
            id: r'$msg-1',
            roomId: '!team:example.org',
            senderId: '@carol:example.org',
            senderName: 'Carol',
            body: 'General team chatter',
            timestampMs: 2000,
            isOwn: false,
          ),
          const ChatMessage(
            id: r'$msg-2',
            roomId: '!team:example.org',
            senderId: '@carol:example.org',
            senderName: 'Carol',
            body: 'Hey @alice please check this PR',
            timestampMs: 3000,
            isOwn: false,
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(notifs.shown.length, 1);
        expect(notifs.shown.single.body, contains('@alice'));

        // Switch to Bob: Alice's mentions-only rule MUST NOT leak to Bob.
        await ctrl.switchAccount('@bob:example.org');
        expect(
          ctrl.notificationRuleForRoom('!team:example.org'),
          ChatNotificationRule.all,
        );

        // Background alert for Alice in !team:example.org without mention -> suppressed!
        notifs.shown.clear();
        await ctrl.handleBackgroundAlertForTest(
          const BackgroundMessageAlert(
            accountUserId: '@alice:example.org',
            accountDisplayName: 'Alice',
            homeserverUrl: 'https://example.com',
            roomId: '!team:example.org',
            roomName: 'Team',
            senderName: 'Carol',
            body: 'No mention here',
            isGroup: true,
            eventId: r'$bg-no-mention',
          ),
        );
        expect(notifs.shown, isEmpty);

        // Background alert for Alice in !team:example.org WITH @alice -> allowed!
        await ctrl.handleBackgroundAlertForTest(
          const BackgroundMessageAlert(
            accountUserId: '@alice:example.org',
            accountDisplayName: 'Alice',
            homeserverUrl: 'https://example.com',
            roomId: '!team:example.org',
            roomName: 'Team',
            senderName: 'Carol',
            body: 'Ping @alice:example.org',
            isGroup: true,
            eventId: r'$bg-with-mention',
          ),
        );
        expect(notifs.shown.length, 1);
        expect(notifs.shown.single.accountUserId, '@alice:example.org');
      },
    );
  });

  group('Stage C #10: Rich Text send & Notification Quick-Reply', () {
    test(
      'plain text calls sendTextMessage/sendReplyMessage while Markdown/spoiler calls sendFormattedMessage',
      () async {
        final h = await _createHarness();
        final ctrl = h.ctrl;
        final matrix = h.matrix;

        await ctrl.selectRoom('!dm:example.org');

        // 1. Plain text -> sendTextMessage only.
        await ctrl.sendMessage('Just plain text');
        expect(matrix.textCalls.length, 1);
        expect(matrix.textCalls.single.body, 'Just plain text');
        expect(matrix.formattedCalls, isEmpty);

        // 2. Markdown bold -> sendFormattedMessage.
        await ctrl.sendMessage('Hello **bold** world');
        expect(matrix.formattedCalls.length, 1);
        expect(matrix.formattedCalls.single.body, 'Hello **bold** world');
        expect(
          matrix.formattedCalls.single.formattedBody,
          contains('<strong>bold</strong>'),
        );
        expect(matrix.formattedCalls.single.replyToEventId, isNull);

        // 3. Spoiler -> sendFormattedMessage with redacted fallback body.
        await ctrl.sendMessage('Ending: ||plot|Darth is Luke\'s father||');
        expect(matrix.formattedCalls.length, 2);
        expect(matrix.formattedCalls.last.body, 'Ending: [Spoiler: plot]');
        expect(
          matrix.formattedCalls.last.formattedBody,
          contains('data-mx-spoiler="plot"'),
        );

        // 4. Plain reply -> sendReplyMessage.
        const target = ChatMessage(
          id: r'$orig-1',
          roomId: '!dm:example.org',
          senderId: '@bob:example.org',
          senderName: 'Bob',
          body: 'Question?',
          timestampMs: 1000,
          isOwn: false,
        );
        ctrl.startReply(target);
        await ctrl.sendMessage('Plain answer');
        expect(matrix.replyCalls.length, 1);
        expect(matrix.replyCalls.single.replyToEventId, r'$orig-1');
        expect(matrix.formattedCalls.length, 2);

        // 5. Formatted reply -> sendFormattedMessage with replyToEventId.
        ctrl.startReply(target);
        await ctrl.sendMessage('Reply with `code`');
        expect(matrix.formattedCalls.length, 3);
        expect(matrix.formattedCalls.last.replyToEventId, r'$orig-1');
        expect(
          matrix.formattedCalls.last.formattedBody,
          contains('<code>code</code>'),
        );
      },
    );

    test(
      'handleNotificationQuickReply validates text/session and sends without altering selectedRoomId',
      () async {
        final h = await _createHarness();
        final ctrl = h.ctrl;
        final matrix = h.matrix;

        await ctrl.selectRoom('!dm:example.org');

        // Empty text rejected.
        expect(await ctrl.handleNotificationQuickReply('!other:example.org', '   '), isFalse);
        expect(await ctrl.handleNotificationQuickReply('', 'Hello'), isFalse);
        expect(matrix.textCalls, isEmpty);

        // Valid quick reply to another room succeeds and preserves selectedRoomId.
        expect(
          await ctrl.handleNotificationQuickReply('!other:example.org', 'On my way!'),
          isTrue,
        );
        expect(ctrl.selectedRoomId, '!dm:example.org');
        expect(matrix.textCalls.length, 1);
        expect(matrix.textCalls.single, (roomId: '!other:example.org', body: 'On my way!'));

        // Logged out rejects quick reply.
        await ctrl.logout();
        expect(
          await ctrl.handleNotificationQuickReply('!other:example.org', 'After logout'),
          isFalse,
        );
      },
    );
  });

  group('Stage C #1/#7: Voice & Rich Media send + BUG-A2-07 cancel + temp scrub', () {
    test(
      'sendVoiceMessage forwards voice metadata, scrubs ephemeral temp file, and supports cancelUpload',
      () async {
        final h = await _createHarness();
        final ctrl = h.ctrl;
        final matrix = h.matrix;

        await ctrl.selectRoom('!dm:example.org');
        final voiceBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
        final txnId = await ctrl.sendVoiceMessage(
          roomId: '!dm:example.org',
          filename: 'note.m4a',
          bytes: voiceBytes,
          durationMs: 4200,
          waveform: const [120, 480, 900, 310],
        );

        expect(txnId, isNotNull);
        expect(matrix.mediaCalls.length, 1);
        final call = matrix.mediaCalls.single;
        expect(call.roomId, '!dm:example.org');
        expect(call.filename, 'note.m4a');
        expect(call.mimeType, 'audio/mp4');
        expect(call.fileBytesLength, voiceBytes.length);
        expect(call.durationMs, 4200);
        expect(call.isVoice, isTrue);
        expect(call.waveform, const [120, 480, 900, 310]);

        // Ephemeral temp file must already be scrubbed/deleted immediately after handoff!
        expect(await File(call.filePath).exists(), isFalse);
        expect(h.tempRegistry.activeCount, 0);

        // Tracked for BUG-A2-07 cancellation.
        ctrl.cancelUpload(txnId!);
        await Future<void>.delayed(Duration.zero);
        expect(
          matrix.cancelCalls,
          contains((roomId: '!dm:example.org', transactionId: txnId)),
        );
      },
    );

    test(
      'sendRichMediaFile forwards width/height/blurhash/durationMs/caption and handles in-flight cancelUpload',
      () async {
        final h = await _createHarness();
        final ctrl = h.ctrl;
        final matrix = h.matrix;

        await ctrl.selectRoom('!dm:example.org');
        final started = Completer<void>();
        final completer = Completer<String>();
        matrix.onMediaCallStarted = started;
        matrix.nextMediaCompleter = completer;

        final imgBytes = Uint8List.fromList(List<int>.filled(64, 42));
        final fut = ctrl.sendRichMediaFile(
          roomId: '!dm:example.org',
          filename: 'sunset.jpg',
          bytes: imgBytes,
          mimeType: 'image/jpeg',
          caption: '  Golden hour  ',
          width: 1920,
          height: 1080,
          blurhash: 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
          durationMs: 0,
        );

        // Wait deterministically until sendMediaAttachment is actively in-flight.
        await started.future;
        final localBubble = ctrl.currentMessages.lastWhere(
          (m) => m.id.startsWith('local-file-'),
        );
        expect(localBubble.mediaWidth, 1920);
        expect(localBubble.mediaHeight, 1080);
        expect(localBubble.mediaBlurhash, 'LEHV6nWB2yk8pyo0adR*.7kCMdnj');

        // Cancel in-flight upload.
        ctrl.cancelUpload(localBubble.id);
        completer.complete('media-txn-cancelled');
        final returnedTxn = await fut;
        await Future<void>.delayed(Duration.zero);

        expect(returnedTxn, isNull);
        expect(matrix.mediaCalls.length, 1);
        expect(matrix.mediaCalls.single.caption, 'Golden hour');
        expect(matrix.mediaCalls.single.width, 1920);
        expect(matrix.mediaCalls.single.height, 1080);
        expect(
          matrix.mediaCalls.single.blurhash,
          'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
        );
        expect(matrix.mediaCalls.single.isVoice, isFalse);
        expect(
          matrix.cancelCalls,
          contains((roomId: '!dm:example.org', transactionId: 'media-txn-cancelled')),
        );
        expect(await File(matrix.mediaCalls.single.filePath).exists(), isFalse);
      },
    );
  });

  group('Stage C #15: Polls wiring & EN/FA friendly errors', () {
    test('sendPollStart, voteInPoll, endPoll forward cleanly and map EN/FA errors', () async {
      final h = await _createHarness();
      final ctrl = h.ctrl;
      final matrix = h.matrix;

      await ctrl.sendPollStart(
        roomId: '!dm:example.org',
        question: 'Lunch spot?',
        options: const ['Pizza', 'Sushi'],
        disclosed: false,
      );
      expect(matrix.pollStartCalls.length, 1);
      expect(matrix.pollStartCalls.single.question, 'Lunch spot?');
      expect(matrix.pollStartCalls.single.options, const ['Pizza', 'Sushi']);
      expect(matrix.pollStartCalls.single.disclosed, isFalse);

      await ctrl.voteInPoll(
        roomId: '!dm:example.org',
        pollStartEventId: r'$poll-1',
        optionIds: const ['opt-2'],
      );
      expect(matrix.pollResponseCalls.length, 1);
      expect(matrix.pollResponseCalls.single.optionIds, const ['opt-2']);

      await ctrl.endPoll(
        roomId: '!dm:example.org',
        pollStartEventId: r'$poll-1',
        fallbackText: 'Sushi won!',
      );
      expect(matrix.pollEndCalls.length, 1);
      expect(matrix.pollEndCalls.single.fallbackText, 'Sushi won!');

      // Friendly EN error on forbidden.
      matrix.nextPollError = Exception('M_FORBIDDEN: insufficient power');
      await ctrl.endPoll(
        roomId: '!dm:example.org',
        pollStartEventId: r'$poll-1',
        fallbackText: 'Closed',
      );
      expect(ctrl.sendError, isNotNull);
      expect(ctrl.sendError, isNot(contains('M_FORBIDDEN')));
      expect(ctrl.sendError!.toLowerCase(), contains('permission'));

      // Friendly FA error on network failure.
      ctrl.setLanguage(AppLanguage.fa);
      matrix.nextPollError = Exception('SocketException: Failed host lookup');
      await ctrl.voteInPoll(
        roomId: '!dm:example.org',
        pollStartEventId: r'$poll-1',
        optionIds: const ['opt-1'],
      );
      expect(ctrl.sendError, isNotNull);
      expect(ctrl.sendError, isNot(contains('SocketException')));
      expect(ctrl.sendError, contains('اتصال'));
    });
  });

  group('Stage C Security: SecureMediaTempRegistry scrubbing lifecycle', () {
    test('leaveRoom, clearDiskCache(roomId), switchAccount, and logout scrub temp files', () async {
      final h = await _createHarness(twoAccounts: true);
      final ctrl = h.ctrl;
      final reg = h.tempRegistry;

      // 1. leaveRoom scrubs only that room's temp files.
      final fRoom1 = await reg.writeEphemeralBytes(
        bytes: Uint8List.fromList([1, 2, 3]),
        accountId: '@alice:example.org',
        roomId: '!room1:example.org',
        filename: 'a.mp4',
      );
      final fRoom2 = await reg.writeEphemeralBytes(
        bytes: Uint8List.fromList([4, 5, 6]),
        accountId: '@alice:example.org',
        roomId: '!room2:example.org',
        filename: 'b.mp4',
      );
      await ctrl.leaveRoom('!room1:example.org');
      expect(await fRoom1.exists(), isFalse);
      expect(await fRoom2.exists(), isTrue);

      // 2. Room-scoped clearDiskCache scrubs that room's temp files.
      await ctrl.clearDiskCache(clearMedia: true, roomId: '!room2:example.org');
      expect(await fRoom2.exists(), isFalse);

      // 3. switchAccount scrubs departing account's temp files.
      final fAlice = await reg.writeEphemeralBytes(
        bytes: Uint8List.fromList([7, 8, 9]),
        accountId: '@alice:example.org',
        roomId: '!dm:example.org',
        filename: 'secret.m4a',
      );
      final fBob = await reg.writeEphemeralBytes(
        bytes: Uint8List.fromList([10, 11, 12]),
        accountId: '@bob:example.org',
        roomId: '!dm:example.org',
        filename: 'bob.m4a',
      );
      await ctrl.switchAccount('@bob:example.org');
      expect(await fAlice.exists(), isFalse);
      expect(await fBob.exists(), isTrue);

      // 4. Logout scrubs remaining account & removes all temp files on final logout.
      await ctrl.logout(); // switches back to Alice
      expect(await fBob.exists(), isFalse);

      final fFinal = await reg.writeEphemeralBytes(
        bytes: Uint8List.fromList([13, 14, 15]),
        accountId: '@alice:example.org',
        roomId: '!dm:example.org',
        filename: 'final.mp4',
      );
      await ctrl.logout(); // last account -> full scrubAll
      expect(await fFinal.exists(), isFalse);
      expect(reg.activeCount, 0);
    });
  });

  group('Stage C UI wiring: ChatListPane, MobileChatListView & InfoPanel', () {
    testWidgets(
      'ChatListPane context menu opens Mute / Notifications sheet and renders Mentions-only icon',
      (tester) async {
        late _Harness h;
        await tester.runAsync(() async {
          h = await _createHarness();
          h.matrix.emitRooms(const [
            RoomSummary(
              id: '!dm:example.org',
              displayName: 'Bob',
              lastMessage: 'Hello',
              unreadCount: 0,
              isDirect: true,
              isEncrypted: true,
              isAdminRoom: false,
              isPinned: false,
              memberCount: 2,
            ),
          ]);
          await Future<void>.delayed(Duration.zero);
        });
        final ctrl = h.ctrl;

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 600,
                child: ListenableBuilder(
                  listenable: ctrl.roomsNotifier,
                  builder: (_, _) => ChatListPane(controller: ctrl),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Right-click on the room row.
        final rowFinder = find.text('Bob');
        expect(rowFinder, findsOneWidget);
        await tester.tap(rowFinder, buttons: kSecondaryButton);
        await tester.pumpAndSettle();

        expect(find.text('Mute / Notifications'), findsOneWidget);
        await tester.tap(find.text('Mute / Notifications'));
        await tester.pumpAndSettle();

        // Notification options sheet opens with zero BackdropFilter.
        expect(find.byType(BackdropFilter), findsNothing);
        await tester.tap(find.byKey(const ValueKey<String>('notif-option-mentions')));
        await tester.pumpAndSettle();

        expect(
          ctrl.notificationRuleForRoom('!dm:example.org'),
          ChatNotificationRule.mentionsOnly,
        );
        expect(find.byIcon(LucideIcons.atSign), findsOneWidget);
      },
    );

    testWidgets(
      'MobileChatListView long-press opens Mute / Notifications sheet and updates rule',
      (tester) async {
        late _Harness h;
        await tester.runAsync(() async {
          h = await _createHarness();
          h.matrix.emitRooms(const [
            RoomSummary(
              id: '!dm:example.org',
              displayName: 'Bob',
              lastMessage: 'Hello',
              unreadCount: 0,
              isDirect: true,
              isEncrypted: true,
              isAdminRoom: false,
              isPinned: false,
              memberCount: 2,
            ),
          ]);
          await Future<void>.delayed(Duration.zero);
        });
        final ctrl = h.ctrl;

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: MobileChatListView(
                controller: ctrl,
                onOpenNewChat: () {},
                onSelectRoom: (_) {},
                onOpenSavedMessages: () {},
                onOpenAccountSwitcher: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.text('Bob'));
        await tester.pumpAndSettle();

        expect(find.text('Mute / Notifications'), findsOneWidget);
        await tester.tap(find.text('Mute / Notifications'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey<String>('notif-option-mute-1h')));
        await tester.pumpAndSettle();

        expect(ctrl.isMuted('!dm:example.org'), isTrue);
        expect(
          ctrl.notificationRuleForRoom('!dm:example.org').mutedUntilMs,
          isNotNull,
        );
        expect(find.byIcon(LucideIcons.bellOff), findsOneWidget);
      },
    );

    testWidgets(
      'InfoPanel opens Mute / Notifications sheet, sets rule, and renders timed mute status',
      (tester) async {
        ChatNotificationRule currentRule = ChatNotificationRule.all;
        const room = RoomSummary(
          id: '!team:example.org',
          displayName: 'Design Team',
          lastMessage: 'Hi',
          unreadCount: 0,
          isDirect: false,
          isEncrypted: true,
          isAdminRoom: false,
          isPinned: false,
          memberCount: 3,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => InfoPanel(
                  room: room,
                  members: const [],
                  messages: const [],
                  isMuted: currentRule.isCurrentlyMuted(DateTime.now()),
                  onToggleMute: () {},
                  notificationRule: currentRule,
                  onSetNotificationRule: (next) async {
                    setState(() => currentRule = next);
                  },
                  strings: const AppStrings(AppLanguage.en),
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('info-panel-notifications-btn')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropFilter), findsNothing);
        await tester.tap(find.byKey(const ValueKey<String>('notif-option-mute-8h')));
        await tester.pumpAndSettle();

        expect(currentRule.level, ChatNotifyLevel.muted);
        expect(currentRule.mutedUntilMs, isNotNull);
        expect(
          find.byKey(const ValueKey<String>('info-panel-notif-status')),
          findsOneWidget,
        );
      },
    );
  });
}
