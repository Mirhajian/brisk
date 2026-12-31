import 'dart:async';
import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _FaultyMatrixService extends FakeMatrixService {
  final _roomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary> _rooms = const [];
  Object? deleteError;
  Object? reactionError;
  Object? forwardError;
  Object? sendFileError;
  Object? loadMessagesError;

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsCtrl.stream;

  @override
  Future<List<RoomSummary>> loadRooms() async => _rooms;

  void emitRooms(List<RoomSummary> rooms) {
    _rooms = rooms;
    _roomsCtrl.add(rooms);
  }

  @override
  Future<SessionInfo> loginPassword({
    required String homeserverUrl,
    required String username,
    required String password,
    required String storePath,
    required String storePassphrase,
  }) async =>
      SessionInfo(
        userId: '@$username:example.org',
        deviceId: 'DEV1',
        homeserverUrl: homeserverUrl,
        serverName: 'example.org',
        accessToken: 'tok_$username',
      );

  @override
  Future<void> deleteMessage({
    required String roomId,
    required String eventId,
  }) async {
    if (deleteError != null) throw deleteError!;
  }

  @override
  Future<void> sendReaction({
    required String roomId,
    required String eventId,
    required String emoji,
  }) async {
    if (reactionError != null) throw reactionError!;
  }

  @override
  Future<String> forwardMessage({
    required String targetRoomId,
    required String body,
    required String sourceSender,
    String? sourceRoom,
    String? mediaKind,
    String? mediaFilename,
    String? mediaSourceJson,
  }) async {
    if (forwardError != null) throw forwardError!;
    return '\$fwd_1';
  }

  @override
  Future<String> sendFileAttachment({
    required String roomId,
    required String filePath,
    required String filename,
    required String mimeType,
    String? caption,
  }) async {
    if (sendFileError != null) throw sendFileError!;
    return '\$file_1';
  }

  @override
  Future<List<ChatMessage>> loadMessages(
    String roomId, {
    int limit = 120,
  }) async {
    if (loadMessagesError != null) throw loadMessagesError!;
    return const [];
  }
}

AppController _makeController(_FaultyMatrixService matrix) => AppController(
      matrixService: matrix,
      secureStorage: InMemorySecureStorage(),
      storePathResolver: () async =>
          '${Directory.systemTemp.path}/brisk_bug_a2_20_test',
      appLockService: AppLockService(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
        canEvaluateBiometrics: () async => false,
      ),
    );

void _assertNoRawLeak(String? error) {
  expect(error, isNotNull);
  expect(error, isNot(contains('AnyhowException')));
  expect(error, isNot(contains('https://')));
  expect(error, isNot(contains('http://')));
  expect(error, isNot(contains('M_FORBIDDEN')));
  expect(error, isNot(contains('M_TOO_LARGE')));
  expect(error, isNot(contains('M_LIMIT_EXCEEDED')));
  expect(error, isNot(contains('_matrix/client')));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
      'BUG-A2-20: raw AnyhowException and URLs are never exposed in sendError across actions (EN & FA)',
      () async {
    final matrix = _FaultyMatrixService();
    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'alice',
      password: 'pw',
    );
    const room = RoomSummary(
      id: '!r1:example.org',
      displayName: 'General',
      lastMessage: '',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
    );
    matrix.emitRooms(const [room]);
    await Future<void>.delayed(Duration.zero);

    const otherMsg = ChatMessage(
      id: '\$m1',
      roomId: '!r1:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'Hi',
      timestampMs: 1735130400000,
      isOwn: false,
    );

    // 1. deleteMessage throws M_FORBIDDEN AnyhowException with internal URL.
    matrix.deleteError = AnyhowException(
      'M_FORBIDDEN: insufficient power level at https://internal.example.org/_matrix/client/v3/rooms/!r1/redact',
    );
    await ctrl.deleteMessage(otherMsg);
    _assertNoRawLeak(ctrl.sendError);
    expect(ctrl.sendError!.toLowerCase(), contains('permission'));

    // 2. reactToMessage throws rate-limit AnyhowException.
    matrix.reactionError = AnyhowException(
      'M_LIMIT_EXCEEDED: too many requests https://internal.example.org/_matrix/client/v3/send',
    );
    await ctrl.reactToMessage(otherMsg, '👍');
    _assertNoRawLeak(ctrl.sendError);

    // 3. sendFile throws M_TOO_LARGE AnyhowException in Persian.
    ctrl.setLanguage(AppLanguage.fa);
    await ctrl.selectRoom(room.id);
    matrix.sendFileError = AnyhowException(
      'M_TOO_LARGE: file exceeds limit at https://internal.example.org/_matrix/media/v3/upload',
    );
    await ctrl.sendFile(
      filePath: '/tmp/big.bin',
      filename: 'big.bin',
      mimeType: 'application/octet-stream',
    );
    _assertNoRawLeak(ctrl.sendError);

    // 4. selectRoom throws raw encryption/URL AnyhowException.
    ctrl.setLanguage(AppLanguage.en);
    matrix.loadMessagesError = AnyhowException(
      'failed to decrypt megolm session at https://internal.example.org/_matrix/client/v3/rooms/!r1/messages',
    );
    await ctrl.selectRoom(room.id);
    _assertNoRawLeak(ctrl.sendError);

    // 5. forwardMessageToTargets includes friendly reason without raw leak.
    matrix.forwardError = AnyhowException(
      'M_FORBIDDEN: cannot send event to https://internal.example.org/_matrix/client/v3/rooms/!r1',
    );
    await ctrl.forwardMessageToTargets(
      message: otherMsg,
      targetRoomIds: const ['!r1:example.org'],
    );
    _assertNoRawLeak(ctrl.sendError);
    expect(ctrl.sendError, contains('General'));
  });

  test('BUG-A2-20: canDeleteMessage respects isOwn, canRedactOthers, and pending local state',
      () async {
    final matrix = _FaultyMatrixService();
    final ctrl = _makeController(matrix);
    addTearDown(ctrl.dispose);

    await ctrl.initialize();
    await ctrl.login(
      homeserverUrl: 'https://example.org',
      username: 'alice',
      password: 'pw',
    );

    const regularRoom = RoomSummary(
      id: '!reg:example.org',
      displayName: 'Regular',
      lastMessage: '',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      canRedactOthers: false,
    );
    const modRoom = RoomSummary(
      id: '!mod:example.org',
      displayName: 'Moderated',
      lastMessage: '',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
      canRedactOthers: true,
    );
    const ownMsg = ChatMessage(
      id: '\$own',
      roomId: '!reg:example.org',
      senderId: '@alice:example.org',
      senderName: 'Alice',
      body: 'Mine',
      timestampMs: 1735130400000,
      isOwn: true,
    );
    const otherMsg = ChatMessage(
      id: '\$other',
      roomId: '!reg:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'Theirs',
      timestampMs: 1735130400000,
      isOwn: false,
    );
    const pendingOther = ChatMessage(
      id: 'local-123',
      roomId: '!mod:example.org',
      senderId: '@bob:example.org',
      senderName: 'Bob',
      body: 'Pending',
      timestampMs: 1735130400000,
      isOwn: false,
      isLocalEcho: true,
    );

    matrix.emitRooms(const [regularRoom, modRoom]);
    await Future<void>.delayed(Duration.zero);

    await ctrl.selectRoom(regularRoom.id);
    expect(ctrl.canDeleteMessage(ownMsg), isTrue);
    expect(ctrl.canDeleteMessage(otherMsg), isFalse);

    await ctrl.selectRoom(modRoom.id);
    expect(ctrl.canDeleteMessage(ownMsg), isTrue);
    expect(ctrl.canDeleteMessage(otherMsg), isTrue);
    expect(ctrl.canDeleteMessage(pendingOther), isFalse);
  });

  test('BUG-A2-20: formatFriendlyError covers EN & FA categories cleanly', () {
    const en = AppStrings(AppLanguage.en);
    const fa = AppStrings(AppLanguage.fa);

    for (final err in [
      AnyhowException('M_FORBIDDEN: redact denied https://a.b/c'),
      AnyhowException('M_TOO_LARGE: 413 payload https://a.b/c'),
      AnyhowException('M_LIMIT_EXCEEDED: 429 retry https://a.b/c'),
      AnyhowException('failed to decrypt megolm key https://a.b/c'),
      AnyhowException('connection timed out https://a.b/c'),
      AnyhowException('SocketException: offline https://a.b/c'),
      AnyhowException('HTTP 503 bad gateway https://a.b/c'),
      AnyhowException('weird internal panic at https://a.b/c'),
    ]) {
      _assertNoRawLeak(formatFriendlyError(err, en, action: 'delete message'));
      _assertNoRawLeak(formatFriendlyError(err, fa, action: 'delete message'));
    }

    expect(
      formatFriendlyError(AnyhowException('M_FORBIDDEN'), en),
      en.errorPermissionDenied,
    );
    expect(
      formatFriendlyError(AnyhowException('M_TOO_LARGE'), fa),
      fa.errorFileTooLarge,
    );
    expect(
      formatFriendlyError(AnyhowException('M_LIMIT_EXCEEDED'), en),
      en.errorRateLimited,
    );
    expect(
      formatFriendlyError(AnyhowException('megolm room key missing'), en),
      en.errorEncryption,
    );
    expect(
      formatFriendlyError(
        AnyhowException('timed out'),
        en,
        action: 'send message',
      ),
      contains('Kept in queue'),
    );
  });
}
