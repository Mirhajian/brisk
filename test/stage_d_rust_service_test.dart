import 'dart:async';

import 'package:brisk/services/models.dart';
import 'package:brisk/services/rust_matrix_service.dart';
import 'package:brisk/src/rust/api/matrix_api.dart' as rust_api;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BUG-A2-24: RustMatrixService.setActiveRoom(null) / clearActiveRoom', () {
    test('clears active room so background sync stops polling deselected room',
        () async {
      final syncCtrl = StreamController<String>();
      final loadedRoomIds = <String>[];

      final service = RustMatrixService(
        startSyncStreamOverride: () => syncCtrl.stream,
        loadRoomsOverride: () async => const [
          RoomSummary(
            id: '!roomA:example.org',
            displayName: 'Room A',
            lastMessage: 'hi',
            unreadCount: 0,
            isDirect: true,
            isEncrypted: true,
            isAdminRoom: false,
            isPinned: false,
            memberCount: 2,
          ),
        ],
        loadMessagesOverride: (roomId, limit) async {
          loadedRoomIds.add(roomId);
          return const [];
        },
      );
      addTearDown(() async {
        await syncCtrl.close();
        await service.dispose();
      });

      await service.startSync();
      // Subscribing to a room sets it as active.
      final sub = service.roomMessagesStream('!roomA:example.org').listen((_) {});
      addTearDown(sub.cancel);

      // Sync tick while active MUST poll !roomA.
      syncCtrl.add('syncing');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loadedRoomIds, ['!roomA:example.org']);

      // Clearing active room via setActiveRoom(null) MUST stop sync from polling it.
      service.setActiveRoom(null);
      syncCtrl.add('syncing:rooms');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loadedRoomIds, ['!roomA:example.org']);

      // Re-selecting via setActiveRoom resumes polling, and clearActiveRoom stops it again.
      service.setActiveRoom('!roomA:example.org');
      syncCtrl.add('syncing');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loadedRoomIds, ['!roomA:example.org', '!roomA:example.org']);

      service.clearActiveRoom();
      syncCtrl.add('syncing');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loadedRoomIds, ['!roomA:example.org', '!roomA:example.org']);
    });
  });

  group('Stage D DTO and model helpers', () {
    test('mapMessageDto maps silent, location, contact card, and lifecycle notices',
        () {
      const dto = rust_api.ChatMessageDto(
        id: r'$ev1:example.org',
        roomId: '!room:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Eiffel Tower',
        timestampMs: 1735130000000,
        isOwn: false,
        isReadByOther: false,
        isNotice: false,
        isEdited: false,
        reactions: [],
        readReceipts: [],
        isLocalEcho: false,
        isSilent: true,
        locationGeoUri: 'geo:48.8566,2.3522',
        contactCardJson: '{"user_id":"@bob:example.org","display_name":"Bob"}',
      );
      final msg = RustMatrixService.mapMessageDto(dto);
      expect(msg.isSilent, isTrue);
      expect(msg.isLocation, isTrue);
      expect(msg.locationGeoUri, 'geo:48.8566,2.3522');
      expect(msg.isContactCard, isTrue);
      expect(msg.contactCardJson, contains('@bob:example.org'));
      expect(msg.isLifecycleNotice, isFalse);
      expect(msg.isPinSystemEvent, isFalse);
    });

    test('ChatMessage.isLifecycleNotice distinguishes lifecycle notices from pins',
        () {
      for (final kind in const [
        'member_joined',
        'member_left',
        'room_renamed',
        'room_avatar_changed',
        'room_encryption_enabled',
      ]) {
        final msg = ChatMessage(
          id: r'$sys1:example.org',
          roomId: '!room:example.org',
          senderId: '@alice:example.org',
          senderName: 'Alice',
          body: 'Target',
          timestampMs: 1735130000000,
          isOwn: false,
          isNotice: true,
          systemEventKind: kind,
        );
        expect(msg.isLifecycleNotice, isTrue, reason: kind);
        expect(msg.isPinSystemEvent, isFalse, reason: kind);
      }

      const pin = ChatMessage(
        id: r'$pin1:example.org',
        roomId: '!room:example.org',
        senderId: '@alice:example.org',
        senderName: 'Alice',
        body: 'Alice pinned a message',
        timestampMs: 1735130000000,
        isOwn: false,
        isNotice: true,
        systemEventKind: 'pinned_added',
      );
      expect(pin.isPinSystemEvent, isTrue);
      expect(pin.isLifecycleNotice, isFalse);
    });

    test('RoomSummary defaults isMarkedUnread and isArchived to false and copies cleanly',
        () {
      const room = RoomSummary(
        id: '!r1:example.org',
        displayName: 'General',
        lastMessage: 'Hello',
        unreadCount: 0,
        isDirect: false,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 5,
      );
      expect(room.isMarkedUnread, isFalse);
      expect(room.isArchived, isFalse);

      final updated = room.copyWith(isMarkedUnread: true, isArchived: true);
      expect(updated.isMarkedUnread, isTrue);
      expect(updated.isArchived, isTrue);
    });

    test('mapSasVerificationStateDto maps phases, emojis, and incoming flags',
        () {
      const dto = rust_api.SasVerificationStateDto(
        flowId: 'txn-sas-1',
        otherUserId: '@bob:example.org',
        otherDeviceId: 'BOBDEV1',
        phase: 'emojis',
        emojis: [
          rust_api.SasEmojiDto(symbol: '🐶', description: 'Dog'),
          rust_api.SasEmojiDto(symbol: '🐱', description: 'Cat'),
        ],
        cancelReason: null,
        isIncoming: true,
      );
      final mapped = RustMatrixService.mapSasVerificationStateDto(dto);
      expect(mapped.flowId, 'txn-sas-1');
      expect(mapped.otherUserId, '@bob:example.org');
      expect(mapped.otherDeviceId, 'BOBDEV1');
      expect(mapped.phase, 'emojis');
      expect(mapped.emojis.length, 2);
      expect(mapped.emojis.first.symbol, '🐶');
      expect(mapped.emojis.first.description, 'Dog');
      expect(mapped.isIncoming, isTrue);
      expect(mapped.hasEmojis, isTrue);
      expect(mapped.canConfirm, isTrue);
      expect(mapped.canAccept, isFalse);
      expect(mapped.isDone, isFalse);
      expect(mapped.isCancelled, isFalse);
    });
  });
}
