import 'dart:async';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/design/design_system.dart';
import 'package:brisk/ui/mobile/mobile_shell.dart';
import 'package:brisk/ui/mobile/mobile_timeline_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

RoomSummary _copyRoom(
  RoomSummary r, {
  int? unreadCount,
  String? lastMessage,
  int? lastTimestampMs,
}) {
  return RoomSummary(
    id: r.id,
    displayName: r.displayName,
    lastMessage: lastMessage ?? r.lastMessage,
    unreadCount: unreadCount ?? r.unreadCount,
    isDirect: r.isDirect,
    isEncrypted: r.isEncrypted,
    encryptionState: r.encryptionState,
    isAdminRoom: r.isAdminRoom,
    isPinned: r.isPinned,
    pinOrder: r.pinOrder,
    memberCount: r.memberCount,
    isInvite: r.isInvite,
    lastTimestampMs: lastTimestampMs ?? r.lastTimestampMs,
    canonicalAlias: r.canonicalAlias,
    topic: r.topic,
    pinnedEventIds: r.pinnedEventIds,
    avatarUrl: r.avatarUrl,
    directPeerUserId: r.directPeerUserId,
  );
}

class _TrackingUnreadMatrixService extends FakeMatrixService {
  _TrackingUnreadMatrixService({
    required List<RoomSummary> initialRooms,
    required Map<String, List<ChatMessage>> initialMessages,
  })  : _customRooms = List<RoomSummary>.from(initialRooms),
        _customMsgs = {
          for (final e in initialMessages.entries)
            e.key: List<ChatMessage>.from(e.value),
        };

  final List<RoomSummary> _customRooms;
  final Map<String, List<ChatMessage>> _customMsgs;
  final _customRoomsCtrl = StreamController<List<RoomSummary>>.broadcast();
  final _customMsgCtrl = StreamController<List<ChatMessage>>.broadcast();

  final List<({String roomId, String eventId})> markReadCalls = [];
  final Set<String> _locallyReadRooms = <String>{};
  Completer<void>? delayLoadRoomsGate;

  @override
  Stream<List<RoomSummary>> get roomsStream => _customRoomsCtrl.stream;

  @override
  Stream<List<ChatMessage>> roomMessagesStream(String roomId) =>
      _customMsgCtrl.stream;

  List<RoomSummary> _effectiveRooms() {
    return _customRooms.map((r) {
      if (!r.isInvite && _locallyReadRooms.contains(r.id)) {
        return _copyRoom(r, unreadCount: 0);
      }
      return r;
    }).toList();
  }

  @override
  Future<List<RoomSummary>> loadRooms() async {
    if (delayLoadRoomsGate != null && !delayLoadRoomsGate!.isCompleted) {
      await delayLoadRoomsGate!.future;
    }
    return _effectiveRooms();
  }

  @override
  Future<List<ChatMessage>> loadMessages(String roomId, {int limit = 80}) async {
    return List<ChatMessage>.from(_customMsgs[roomId] ?? const []);
  }

  @override
  Future<void> markRead({required String roomId, required String eventId}) async {
    markReadCalls.add((roomId: roomId, eventId: eventId));
    _locallyReadRooms.add(roomId);
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required bool logoutDevices,
  }) async {}

  void pushIncomingMessage({
    required String roomId,
    required ChatMessage message,
    required int newUnreadCount,
  }) {
    _locallyReadRooms.remove(roomId);
    final list = List<ChatMessage>.from(_customMsgs[roomId] ?? const [])
      ..add(message);
    _customMsgs[roomId] = list;
    final idx = _customRooms.indexWhere((r) => r.id == roomId);
    if (idx != -1) {
      _customRooms[idx] = _copyRoom(
        _customRooms[idx],
        lastMessage: message.body,
        lastTimestampMs: message.timestampMs,
        unreadCount: newUnreadCount,
      );
    }
    _customMsgCtrl.add(list);
    _customRoomsCtrl.add(_effectiveRooms());
  }
}

List<RoomSummary> _sampleRooms({int adminUnread = 2, int saraUnread = 3}) => [
      RoomSummary(
        id: '!admin:example.org',
        displayName: 'Conduit Admin',
        lastMessage: 'Server ready',
        unreadCount: adminUnread,
        isDirect: false,
        isEncrypted: false,
        isAdminRoom: true,
        isPinned: true,
        memberCount: 2,
        lastTimestampMs: 1735130000000,
        canonicalAlias: '#admins:example.org',
      ),
      RoomSummary(
        id: '!dm:example.org',
        displayName: 'Sara',
        lastMessage: 'Are you free?',
        unreadCount: saraUnread,
        isDirect: true,
        isEncrypted: true,
        isAdminRoom: false,
        isPinned: false,
        memberCount: 2,
        lastTimestampMs: 1735129000000,
      ),
    ];

Map<String, List<ChatMessage>> _sampleMessages() => {
      '!admin:example.org': const [
        ChatMessage(
          id: '\$admin1',
          roomId: '!admin:example.org',
          senderId: '@conduit:example.org',
          senderName: 'conduit',
          body: 'Server ready',
          timestampMs: 1735130000000,
          isOwn: false,
          isNotice: true,
        ),
      ],
      '!dm:example.org': const [
        ChatMessage(
          id: '\$sara1',
          roomId: '!dm:example.org',
          senderId: '@sara:example.org',
          senderName: 'sara',
          body: 'Are you free?',
          timestampMs: 1735129000000,
          isOwn: false,
        ),
      ],
    };

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Item 9: Android unread clearing & mobile lifecycle', () {
    testWidgets(
      'Chats -> Settings -> open unread chat sets sidebarSection=chats, calls markRead, and zeroes badge immediately before delayed sync',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final matrix = _TrackingUnreadMatrixService(
          initialRooms: _sampleRooms(adminUnread: 2, saraUnread: 3),
          initialMessages: _sampleMessages(),
        );
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: _NoopLock(),
          storePathResolver: () async => '/tmp/brisk_item9_test1',
        );
        ctrl.animationsEnabled = false;
        await ctrl.initialize();
        // Start with timeline not visible on mobile Chat List before login.
        ctrl.setTimelineVisible(false);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'password123',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(
              Brightness.dark,
              BriskAccent.azure,
              preset: BriskThemePreset.nightBlue,
            ),
            home: MobileShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        // While on Chat List, timeline is NOT visible and no room was secretly marked read.
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomActivelyVisible('!admin:example.org'), isFalse);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isFalse);
        expect(matrix.markReadCalls, isEmpty);

        // Navigate to Settings tab.
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(ctrl.sidebarSection, AppSidebarSection.settings);
        expect(ctrl.isTimelineVisible, isFalse);

        // Delay loadRooms() to simulate slow /v3/sync after markRead.
        final delayedSync = Completer<void>();
        matrix.delayLoadRoomsGate = delayedSync;

        // Open unread chat directly while sidebarSection was Settings
        // (e.g. tapping a notification from Settings or returning to Chats).
        unawaited(ctrl.openNotificationTarget(roomId: '!dm:example.org'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(ctrl.sidebarSection, AppSidebarSection.chats);
        expect(ctrl.isTimelineVisible, isTrue);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isTrue);
        expect(
          matrix.markReadCalls.any((c) => c.roomId == '!dm:example.org'),
          isTrue,
        );

        // Press Back BEFORE delayed sync/loadRooms finishes: Sara's unread MUST already be 0!
        await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(ctrl.isTimelineVisible, isFalse);
        final sara = ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org');
        expect(sara.unreadCount, 0);

        // Complete the delayed loadRooms() -> Rust local-read latch keeps unread at 0.
        delayedSync.complete();
        await tester.pumpAndSettle();
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          0,
        );

        // Also verify Chats -> Settings -> Chats tab -> tap unread Admin chat.
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(ctrl.sidebarSection, AppSidebarSection.settings);

        await tester.tap(find.text('Chats').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Conduit Admin'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(ctrl.sidebarSection, AppSidebarSection.chats);
        expect(ctrl.isTimelineVisible, isTrue);
        expect(
          matrix.markReadCalls.any((c) => c.roomId == '!admin:example.org'),
          isTrue,
        );

        await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
        await tester.pumpAndSettle();
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!admin:example.org').unreadCount,
          0,
        );

        ctrl.dispose();
      },
    );

    testWidgets(
      'Fast reopen of a previously scrolled-up room clears scroll latch and marks read; Chat List keeps isRoomActivelyVisible false',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final matrix = _TrackingUnreadMatrixService(
          initialRooms: _sampleRooms(adminUnread: 0, saraUnread: 2),
          initialMessages: _sampleMessages(),
        );
        final ctrl = AppController(
          matrixService: matrix,
          secureStorage: InMemorySecureStorage(),
          appLockService: _NoopLock(),
          storePathResolver: () async => '/tmp/brisk_item9_test2',
        );
        ctrl.animationsEnabled = false;
        await ctrl.initialize();
        ctrl.setTimelineVisible(false);

        await ctrl.login(
          homeserverUrl: 'https://example.org',
          username: 'alice',
          password: 'password123',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(
              Brightness.dark,
              BriskAccent.azure,
              preset: BriskThemePreset.nightBlue,
            ),
            home: MobileShell(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        // While on Chat List (_showTimeline == false), isRoomActivelyVisible is false.
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isFalse);

        // Open Sara -> marks initial messages read.
        await tester.tap(find.text('Sara'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(ctrl.isTimelineVisible, isTrue);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isTrue);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          0,
        );

        // Simulate user scrolled up in Sara's timeline.
        ctrl.setTimelineScrolledUp('!dm:example.org', true);
        expect(ctrl.isTimelineScrolledUp('!dm:example.org'), isTrue);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isFalse);

        final callsBeforeIncoming = matrix.markReadCalls.length;

        // A new message arrives while scrolled up -> MUST NOT mark read automatically.
        matrix.pushIncomingMessage(
          roomId: '!dm:example.org',
          message: const ChatMessage(
            id: '\$sara2',
            roomId: '!dm:example.org',
            senderId: '@sara:example.org',
            senderName: 'sara',
            body: 'Ping again!',
            timestampMs: 1735129500000,
            isOwn: false,
          ),
          newUnreadCount: 1,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(matrix.markReadCalls.length, callsBeforeIncoming);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          1,
        );

        // Navigate back to Chat List -> closing timeline MUST NOT mark read!
        await tester.tap(find.byIcon(LucideIcons.chevronLeftDir).first);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(ctrl.isTimelineVisible, isFalse);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isFalse);
        expect(matrix.markReadCalls.length, callsBeforeIncoming);
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          1,
        );

        // Fast reopen Sara -> clears stale scrolled-up state and marks $sara2 read!
        await tester.tap(find.text('Sara'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(ctrl.isTimelineScrolledUp('!dm:example.org'), isFalse);
        expect(ctrl.isRoomActivelyVisible('!dm:example.org'), isTrue);
        expect(
          matrix.markReadCalls.any(
            (c) => c.roomId == '!dm:example.org' && c.eventId == '\$sara2',
          ),
          isTrue,
        );
        expect(
          ctrl.allRooms.firstWhere((r) => r.id == '!dm:example.org').unreadCount,
          0,
        );

        ctrl.dispose();
      },
    );
  });

  group('Item 10: Compact back-button unread badge', () {
    testWidgets(
      'BriskBadge never stretches vertically inside bounded 55dp and 32dp rows',
      (tester) async {
        for (final rowHeight in [55.0, 32.0]) {
          for (final scale in [1.0, 1.3, 1.6, 2.0]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: BriskTheme.build(
                  Brightness.dark,
                  BriskAccent.azure,
                  preset: BriskThemePreset.nightBlue,
                ),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(390, 844),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: SizedBox(
                      height: rowHeight,
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.chevronLeftDir, size: 24),
                          SizedBox(width: 2),
                          BriskBadge(count: 7),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            final size = tester.getSize(find.byType(BriskBadge));
            final maxExpectedHeight = scale <= 1.0 ? 24.0 : 32.0;
            expect(
              size.height,
              lessThanOrEqualTo(maxExpectedHeight),
              reason:
                  'rowHeight=$rowHeight scale=$scale stretched BriskBadge to ${size.height}dp',
            );
            expect(
              size.height,
              greaterThanOrEqualTo(20.0),
              reason: 'BriskBadge must preserve minHeight 20dp',
            );
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets(
      'MobileTimelineView back-button unread badge stays compact with zero overflow across screen sizes, text scales, and EN/FA',
      (tester) async {
        const viewports = [
          Size(320, 568),
          Size(390, 844),
          Size(412, 915),
        ];
        const scales = [1.0, 1.3, 1.6, 2.0];
        const languages = [AppLanguage.en, AppLanguage.fa];

        for (final lang in languages) {
          final matrix = _TrackingUnreadMatrixService(
            initialRooms: _sampleRooms(adminUnread: 5, saraUnread: 0),
            initialMessages: _sampleMessages(),
          );
          final ctrl = AppController(
            matrixService: matrix,
            secureStorage: InMemorySecureStorage(),
            appLockService: _NoopLock(),
            storePathResolver: () async =>
                '/tmp/brisk_item10_${lang.name}',
          );
          ctrl.animationsEnabled = false;
          ctrl.language = lang;
          // Keep timeline hidden during login so !admin:example.org retains its
          // 5 unread messages (unreadElsewhere > 0 when viewing !dm:example.org).
          ctrl.setTimelineVisible(false);

          await tester.runAsync(() async {
            await ctrl.login(
              homeserverUrl: 'https://example.org',
              username: 'alice',
              password: 'password123',
            );
            await ctrl.selectRoom('!dm:example.org');
          });
          ctrl.setTimelineVisible(true);

          for (final viewport in viewports) {
            for (final scale in scales) {
              tester.view.physicalSize = viewport;
              tester.view.devicePixelRatio = 1.0;

              await tester.pumpWidget(
                MaterialApp(
                  theme: BriskTheme.build(
                    Brightness.dark,
                    BriskAccent.azure,
                    preset: BriskThemePreset.nightBlue,
                  ),
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: viewport,
                      textScaler: TextScaler.linear(scale),
                    ),
                    child: Directionality(
                      textDirection: ctrl.strings.direction,
                      child: Scaffold(
                        body: MobileTimelineView(
                          controller: ctrl,
                          onBack: () {},
                          onOpenProfile: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));

              final badgeFinder = find.byType(BriskBadge);
              expect(
                badgeFinder,
                findsAtLeastNWidgets(1),
                reason:
                    'Expected back-button unread badge for lang=${lang.name} viewport=$viewport scale=$scale',
              );

              final badgeSize = tester.getSize(badgeFinder.first);
              final maxAllowedHeight = scale <= 1.0 ? 24.0 : 32.0;
              expect(
                badgeSize.height,
                lessThanOrEqualTo(maxAllowedHeight),
                reason:
                    'lang=${lang.name} viewport=$viewport scale=$scale: badge height ${badgeSize.height}dp > ${maxAllowedHeight}dp',
              );
              expect(
                badgeSize.height,
                lessThan(40.0),
                reason: 'Badge must NEVER stretch into a 55dp vertical pill',
              );
              expect(
                tester.takeException(),
                isNull,
                reason:
                    'Overflow/exception at lang=${lang.name} viewport=$viewport scale=$scale',
              );
            }
          }

          // Unmount MobileTimelineView before disposing controller for next locale.
          await tester.pumpWidget(const SizedBox.shrink());
          ctrl.dispose();
        }

        tester.view.reset();
      },
    );
  });
}
