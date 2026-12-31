import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/platform/sound_service.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/info_panel.dart';
import 'package:brisk/ui/widgets/peer_profile_view.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SpySoundService extends SoundService {
  final List<BriskRingtone> startedRingtones = [];
  int stopCallAudioCount = 0;

  @override
  Future<void> startRingtone(BriskRingtone tone) async {
    startedRingtones.add(tone);
  }

  @override
  Future<void> stopCallAudio() async {
    stopCallAudioCount++;
  }
}

class _StageDCoreFakeMatrix extends FakeMatrixService {
  final StreamController<SendQueueEvent> _sendQueueCtrl =
      StreamController<SendQueueEvent>.broadcast();
  final StreamController<TypingUpdateEvent> _typingCtrl =
      StreamController<TypingUpdateEvent>.broadcast();
  final Map<String, StreamController<List<ChatMessage>>> _msgCtrls = {};

  final List<String?> activeRoomCalls = [];
  Completer<String>? nextSendCompleter;
  String nextTxnId = 'txn-101';

  @override
  Stream<SendQueueEvent> get sendQueueStream => _sendQueueCtrl.stream;

  @override
  Stream<TypingUpdateEvent> get typingStream => _typingCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) {
    return (_msgCtrls[roomId] ??=
            StreamController<List<ChatMessage>>.broadcast())
        .stream;
  }

  @override
  void setActiveRoom(String? roomId) {
    activeRoomCalls.add(roomId);
  }

  @override
  Future<String> sendTextMessage({
    required String roomId,
    required String body,
  }) async {
    final completer = nextSendCompleter;
    if (completer != null) {
      nextSendCompleter = null;
      return completer.future;
    }
    return nextTxnId;
  }

  void emitSendQueue(SendQueueEvent event) => _sendQueueCtrl.add(event);

  void emitTyping(String roomId, List<String> userIds) =>
      _typingCtrl.add(TypingUpdateEvent(roomId: roomId, userIds: userIds));

  void emitRoomMessages(String roomId, List<ChatMessage> messages) {
    (_msgCtrls[roomId] ??= StreamController<List<ChatMessage>>.broadcast())
        .add(messages);
  }

  @override
  Future<void> dispose() async {
    await _sendQueueCtrl.close();
    await _typingCtrl.close();
    for (final c in _msgCtrls.values) {
      await c.close();
    }
    await super.dispose();
  }
}

Future<AppController> _makeController(
  _StageDCoreFakeMatrix matrix, {
  SoundService? soundService,
  bool Function()? isInCallProvider,
}) async {
  final dir = Directory.systemTemp.createTempSync('brisk_stage_d_core_');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    soundService: soundService,
    storePathResolver: () async => dir.path,
    isInCallProvider: isInCallProvider,
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  ctrl.animationsEnabled = false;
  await ctrl.initialize();
  await ctrl.login(
    homeserverUrl: 'https://example.com',
    username: 'alice',
    password: 'pw',
  );
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BUG-A2-14: stable clientKey across optimistic -> txnId -> server event',
      () {
    test('ChatMessage.stableKey falls back to id and preserves clientKey', () {
      final plain = ChatMessage(
        id: r'$srv1',
        roomId: '!r:example.com',
        senderId: '@alice:example.com',
        senderName: 'Alice',
        body: 'hi',
        timestampMs: 1000,
        isOwn: true,
      );
      expect(plain.clientKey, isNull);
      expect(plain.stableKey, r'$srv1');

      final keyed = plain.copyWith(clientKey: 'local-12345');
      expect(keyed.clientKey, 'local-12345');
      expect(keyed.stableKey, 'local-12345');

      final rekeyed = keyed.copyWith(id: r'$srv2');
      expect(rekeyed.stableKey, 'local-12345');
    });

    test('AppController preserves stableKey across local -> txnId -> \$eventId',
        () async {
      final matrix = _StageDCoreFakeMatrix();
      final ctrl = await _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom('!dm:example.org');

      final sendCompleter = Completer<String>();
      matrix.nextSendCompleter = sendCompleter;

      final sendFuture = ctrl.sendMessage('Hello stable key');
      // Stage 1: local-<us> optimistic bubble exists.
      final optimistic =
          ctrl.currentMessages.where((m) => m.body == 'Hello stable key').single;
      expect(optimistic.id, startsWith('local-'));
      final originalStableKey = optimistic.stableKey;
      expect(originalStableKey, optimistic.id);

      // Stage 2: Matrix SDK returns txnId.
      sendCompleter.complete('txn-abc-777');
      await sendFuture;
      final afterTxn =
          ctrl.currentMessages.where((m) => m.body == 'Hello stable key').single;
      expect(afterTxn.id, 'txn-abc-777');
      expect(afterTxn.stableKey, originalStableKey);

      // Stage 3: SendQueue confirms server $eventId and roomMessagesStream delivers it.
      matrix.emitSendQueue(const SendQueueEvent(
        kind: 'sent_event',
        roomId: '!dm:example.org',
        transactionId: 'txn-abc-777',
        eventId: r'$srv-999',
      ));
      matrix.emitRoomMessages('!dm:example.org', [
        ChatMessage(
          id: r'$srv-999',
          roomId: '!dm:example.org',
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Hello stable key',
          timestampMs: optimistic.timestampMs,
          isOwn: true,
          deliveryStatus: DeliveryStatus.sent,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      final confirmed =
          ctrl.currentMessages.where((m) => m.id == r'$srv-999').single;
      expect(confirmed.stableKey, originalStableKey);
      expect(confirmed.clientKey, originalStableKey);
    });
  });

  group('BUG-A2-16: tracked ringtone preview timer', () {
    test('rapid previews cancel prior timer, stopRingtonePreview & dispose cancel cleanly',
        () {
      fakeAsync((async) {
        final matrix = _StageDCoreFakeMatrix();
        final sound = _SpySoundService();
        var inCall = false;
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          soundService: sound,
          isInCallProvider: () => inCall,
        );

        // Start preview 1, advance 2s, start preview 2.
        ctrl.previewCallRingtone(BriskRingtone.warmMarimba);
        async.elapse(const Duration(milliseconds: 2000));
        ctrl.previewCallRingtone(BriskRingtone.softHarp);

        // Advance 1.5s (3.5s from preview 1, 1.5s from preview 2):
        // Old timer MUST have been cancelled so stopCallAudio is NOT called yet.
        async.elapse(const Duration(milliseconds: 1500));
        expect(sound.stopCallAudioCount, 0);

        // Advance remaining 2s: preview 2 timer fires once.
        async.elapse(const Duration(milliseconds: 2000));
        expect(sound.stopCallAudioCount, 1);

        // stopRingtonePreview stops immediately and cancels timer.
        ctrl.previewCallRingtone(BriskRingtone.warmMarimba);
        ctrl.stopRingtonePreview();
        expect(sound.stopCallAudioCount, 2);
        async.elapse(const Duration(seconds: 5));
        expect(sound.stopCallAudioCount, 2);

        // Real call starting cancels preview timer and never stops call audio.
        ctrl.previewCallRingtone(BriskRingtone.warmMarimba);
        inCall = true;
        ctrl.onCallStarted();
        async.elapse(const Duration(seconds: 5));
        expect(sound.stopCallAudioCount, 2);

        // Disposing while preview active cancels timer.
        inCall = false;
        ctrl.previewCallRingtone(BriskRingtone.warmMarimba);
        ctrl.dispose();
        async.elapse(const Duration(seconds: 5));
        expect(sound.stopCallAudioCount, 2);
      });
    });
  });

  group('BUG-A2-17: _notifyTypingOnly isolates typingNotifier from shell listeners',
      () {
    test('typing events notify typingNotifier without notifying AppController base listeners',
        () async {
      final matrix = _StageDCoreFakeMatrix();
      final ctrl = await _makeController(matrix);
      addTearDown(ctrl.dispose);

      var baseNotifications = 0;
      var typingNotifications = 0;
      var roomsNotifications = 0;
      var themeNotifications = 0;

      ctrl.addListener(() => baseNotifications++);
      ctrl.typingNotifier.addListener(() => typingNotifications++);
      ctrl.roomsNotifier.addListener(() => roomsNotifications++);
      ctrl.themeNotifier.addListener(() => themeNotifications++);

      matrix.emitTyping('!dm:example.org', ['@bob:example.org']);
      await Future<void>.delayed(Duration.zero);

      expect(typingNotifications, greaterThan(0));
      expect(baseNotifications, 0);
      expect(roomsNotifications, 0);
      expect(themeNotifications, 0);
    });
  });

  group('BUG-A2-21: unified BriskLinkLauncher URL extraction', () {
    const wikiUrl = 'https://en.wikipedia.org/wiki/Matrix_(protocol)';
    const trimmedUrl = 'https://example.com/docs';
    const testBody =
        'See ($wikiUrl) and $trimmedUrl.,! Ignore javascript:https://evil.example and file:///etc/passwd';

    test('AppController.sharedLinkItems preserves balanced parens and strips punctuation/unsafe schemes',
        () async {
      final matrix = _StageDCoreFakeMatrix();
      final ctrl = await _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom('!dm:example.org');
      matrix.emitRoomMessages('!dm:example.org', [
        ChatMessage(
          id: r'$m1',
          roomId: '!dm:example.org',
          senderId: '@bob:example.org',
          senderName: 'Bob',
          body: testBody,
          timestampMs: 1000,
          isOwn: false,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      final urls = ctrl.sharedLinkItems.map((e) => e.url).toList();
      expect(urls, contains(wikiUrl));
      expect(urls, contains(trimmedUrl));
      expect(urls.any((u) => u.contains('evil.example')), isFalse);
      expect(urls.any((u) => u.contains('file:')), isFalse);
    });

    testWidgets('InfoPanel and PeerProfileView extract balanced URLs cleanly',
        (tester) async {
      const room = RoomSummary(
        id: '!dm:example.org',
        displayName: 'Bob',
        lastMessage: testBody,
        unreadCount: 0,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        directPeerUserId: '@bob:example.org',
      );
      final msgs = [
        ChatMessage(
          id: r'$m1',
          roomId: '!dm:example.org',
          senderId: '@bob:example.org',
          senderName: 'Bob',
          body: testBody,
          timestampMs: 1000,
          isOwn: false,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: Scaffold(
            body: InfoPanel(
              room: room,
              members: const [],
              messages: msgs,
              isMuted: false,
              onToggleMute: () {},
              strings: const AppStrings(AppLanguage.en),
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Links'));
      await tester.pumpAndSettle();

      expect(find.text(wikiUrl), findsOneWidget);
      expect(find.text(trimmedUrl), findsOneWidget);
      expect(find.textContaining('evil.example'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: Scaffold(
            body: PeerProfileView(
              room: room,
              members: const [],
              messages: msgs,
              isMuted: false,
              strings: const AppStrings(AppLanguage.en),
              onBack: () {},
              onToggleMute: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Links'));
      await tester.pumpAndSettle();

      expect(find.text(wikiUrl), findsOneWidget);
      expect(find.text(trimmedUrl), findsOneWidget);
      expect(find.textContaining('evil.example'), findsNothing);
    });
  });

  group('BUG-A2-24: deselectRoom clears activeRoom on MatrixService', () {
    test('deselectRoom calls matrixService.setActiveRoom(null)', () async {
      final matrix = _StageDCoreFakeMatrix();
      final ctrl = await _makeController(matrix);
      addTearDown(ctrl.dispose);

      await ctrl.selectRoom('!dm:example.org');
      matrix.activeRoomCalls.clear();

      ctrl.deselectRoom();
      expect(ctrl.selectedRoomId, isNull);
      expect(matrix.activeRoomCalls, contains(null));
      expect(matrix.activeRoomCalls.last, isNull);
    });
  });
}
