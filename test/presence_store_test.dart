import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/presence_store.dart';
import 'package:brisk/ui/widgets/peer_profile_view.dart';
import 'package:brisk/ui/widgets/user_profile_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapApp(Widget child, {Brightness brightness = Brightness.dark}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Scaffold(body: child),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('formatLastSeen', () {
    final now = DateTime(2026, 12, 26, 14, 0);

    test('formats online in English and Persian', () {
      const info = UserPresenceInfo(
        userId: '@alice:example.org',
        state: OnlineState.online,
      );
      expect(formatLastSeen(info, isRtl: false, now: now), 'online');
      expect(formatLastSeen(info, isRtl: true, now: now), 'آنلاین');
    });

    test('formats exact relative times when privacy allows', () {
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(seconds: 25)),
          ),
          isRtl: false,
          now: now,
        ),
        'last seen just now',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(minutes: 5)),
          ),
          isRtl: false,
          now: now,
        ),
        'last seen 5 min ago',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(hours: 2)),
          ),
          isRtl: false,
          now: now,
        ),
        'last seen 2 hours ago',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: DateTime(2026, 12, 25, 19, 30),
          ),
          isRtl: false,
          now: now,
        ),
        'last seen yesterday',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(days: 3)),
          ),
          isRtl: false,
          now: now,
        ),
        'last seen 3 days ago',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(minutes: 5)),
          ),
          isRtl: true,
          now: now,
        ),
        'آخرین بازدید 5 دقیقه پیش',
      );
    });

    test('formats fuzzy buckets when privacy restricts exact time', () {
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            state: OnlineState.online,
          ),
          isRtl: false,
          privacy: LastSeenPrivacy.nobody,
          now: now,
        ),
        'last seen recently',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(hours: 3)),
          ),
          isRtl: false,
          privacy: LastSeenPrivacy.contacts,
          isContact: false,
          now: now,
        ),
        'last seen recently',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(days: 5)),
          ),
          isRtl: false,
          privacy: LastSeenPrivacy.nobody,
          now: now,
        ),
        'last seen within a week',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(days: 18)),
          ),
          isRtl: false,
          privacy: LastSeenPrivacy.nobody,
          now: now,
        ),
        'last seen within a month',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(days: 90)),
          ),
          isRtl: false,
          privacy: LastSeenPrivacy.nobody,
          now: now,
        ),
        'last seen a long time ago',
      );
      expect(
        formatLastSeen(
          UserPresenceInfo(
            userId: '@a:x',
            lastActiveAt: now.subtract(const Duration(days: 5)),
          ),
          isRtl: true,
          privacy: LastSeenPrivacy.nobody,
          now: now,
        ),
        'در این هفته دیده شده',
      );
    });
  });

  group('formatActivitySubtitle & formatActivityElapsed', () {
    test('formats rich activity subtitles cleanly', () {
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(userId: '@a:x'),
          isRtl: false,
        ),
        isNull,
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.videoCall,
            activityTitle: 'Lounge',
          ),
          isRtl: false,
        ),
        'In a video call · Lounge',
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.playing,
            activityTitle: 'Elden Ring',
          ),
          isRtl: false,
        ),
        'Playing Elden Ring',
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.listening,
            activityTitle: 'Lo-fi',
            activityDetail: 'Study Beats',
          ),
          isRtl: false,
        ),
        'Listening to Lo-fi · Study Beats',
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.custom,
            activityTitle: 'Grabbing coffee',
          ),
          isRtl: false,
        ),
        'Grabbing coffee',
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.custom,
          ),
          isRtl: false,
        ),
        isNull,
      );
      expect(
        formatActivitySubtitle(
          const UserPresenceInfo(
            userId: '@a:x',
            activityKind: ActivityKind.videoCall,
            activityTitle: 'اتاق تیم',
          ),
          isRtl: true,
        ),
        'در تماس تصویری · اتاق تیم',
      );
    });

    test('formats elapsed duration accurately', () {
      final now = DateTime(2026, 12, 26, 12, 10, 12);
      expect(
        formatActivityElapsed(
          now.subtract(const Duration(minutes: 4, seconds: 12)),
          now: now,
        ),
        '04:12',
      );
      expect(
        formatActivityElapsed(
          now.subtract(const Duration(hours: 1, minutes: 4, seconds: 12)),
          now: now,
        ),
        '1:04:12',
      );
      expect(
        formatActivityElapsed(now.add(const Duration(seconds: 10)), now: now),
        '00:00',
      );
      expect(formatActivityElapsed(null, now: now), '');
    });
  });

  group('PresenceStore', () {
    test('updates presence and merges fields cleanly', () async {
      final store = PresenceStore();
      addTearDown(store.dispose);
      await store.switchAccount('@alice:example.org');

      final t = DateTime(2026, 12, 26, 10, 0);
      store.updatePresence(
        userId: '@bob:example.org',
        state: OnlineState.online,
        lastActiveAt: t,
        bio: 'Rust & Flutter',
      );

      expect(store.isUserOnline('@bob:example.org'), isTrue);
      expect(store.profileFor('@bob:example.org')?.bio, 'Rust & Flutter');
      expect(store.profileFor('@bob:example.org')?.lastActiveAt, t);

      store.updatePresence(
        userId: '@bob:example.org',
        state: OnlineState.offline,
      );
      expect(store.isUserOnline('@bob:example.org'), isFalse);
      expect(store.profileFor('@bob:example.org')?.bio, 'Rust & Flutter');
    });

    test('typing indicators deduplicate and auto-expire', () async {
      final store = PresenceStore(typingExpiry: const Duration(milliseconds: 80));
      addTearDown(store.dispose);

      store.setTypingUsers('!room:x', ['@bob:x', '@bob:x', '@carol:x', '  ']);
      expect(store.typingUsersForRoom('!room:x'), ['@bob:x', '@carol:x']);

      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(store.typingUsersForRoom('!room:x'), isEmpty);
    });

    test('persists own profile per account with zero cross-account leak', () async {
      final fixedTime = DateTime(2026, 12, 26, 11, 30);
      final store = PresenceStore(clock: () => fixedTime);
      addTearDown(store.dispose);

      await store.switchAccount('@alice:example.org');
      await store.setMyBio('Designing Brisk');
      await store.setMyStatus('🎧', 'Focusing');
      await store.setMyActivity(
        kind: ActivityKind.listening,
        title: 'Lo-fi',
        detail: 'Night session',
      );
      await store.setLastSeenPrivacy(LastSeenPrivacy.contacts);
      store.updatePresence(userId: '@friend:example.org', state: OnlineState.online);
      store.setTypingUsers('!r:x', ['@friend:example.org']);

      // Switch to Bob: Alice's data MUST clear immediately and never leak.
      await store.switchAccount('@bob:example.org');
      expect(store.myBio, isEmpty);
      expect(store.myStatusEmoji, isEmpty);
      expect(store.myStatusText, isEmpty);
      expect(store.myActivityKind, ActivityKind.none);
      expect(store.lastSeenPrivacy, LastSeenPrivacy.everybody);
      expect(store.isUserOnline('@friend:example.org'), isFalse);
      expect(store.typingUsersForRoom('!r:x'), isEmpty);

      await store.setMyBio('Bob bio');
      await store.setLastSeenPrivacy(LastSeenPrivacy.nobody);

      // Fresh store restores Alice's exact state.
      final reloaded = PresenceStore();
      addTearDown(reloaded.dispose);
      await reloaded.switchAccount('@alice:example.org');
      expect(reloaded.myBio, 'Designing Brisk');
      expect(reloaded.myStatusEmoji, '🎧');
      expect(reloaded.myStatusText, 'Focusing');
      expect(reloaded.myActivityKind, ActivityKind.listening);
      expect(reloaded.myActivityTitle, 'Lo-fi');
      expect(reloaded.myActivityDetail, 'Night session');
      expect(reloaded.myActivityStartedAt, fixedTime);
      expect(reloaded.lastSeenPrivacy, LastSeenPrivacy.contacts);

      // Clear activity persists.
      await reloaded.clearMyActivity();
      expect(reloaded.myActivityKind, ActivityKind.none);
      expect(reloaded.myActivityStartedAt, isNull);

      // Switching to Bob restores Bob's state.
      await reloaded.switchAccount('@bob:example.org');
      expect(reloaded.myBio, 'Bob bio');
      expect(reloaded.lastSeenPrivacy, LastSeenPrivacy.nobody);

      // Signing out clears everything.
      await reloaded.switchAccount(null);
      expect(reloaded.currentAccountId, isNull);
      expect(reloaded.myProfile, isNull);
      expect(reloaded.profiles, isEmpty);
    });
  });

  group('UI widgets', () {
    testWidgets('UserProfileModal displays rich profile and saves inline edits',
        (tester) async {
      String? savedBio;
      String? savedEmoji;
      String? savedStatus;
      ActivityKind? savedKind;
      String? savedTitle;

      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: UserProfileModal(
              userId: '@alice:example.org',
              displayName: 'Alice',
              strings: const AppStrings(AppLanguage.en),
              isOwnProfile: true,
              presence: UserPresenceInfo(
                userId: '@alice:example.org',
                state: OnlineState.online,
                bio: 'Hello world',
                statusEmoji: '🎧',
                statusText: 'Deep work',
                activityKind: ActivityKind.videoCall,
                activityTitle: 'Lounge',
                activityStartedAt: DateTime.now().subtract(
                  const Duration(minutes: 4, seconds: 12),
                ),
              ),
              onMessage: () {},
              onVoiceCall: () {},
              onVideoCall: () {},
              onBioSaved: (bio) => savedBio = bio,
              onStatusSaved: (e, t) {
                savedEmoji = e;
                savedStatus = t;
              },
              onActivitySaved: (k, t, d) {
                savedKind = k;
                savedTitle = t;
              },
            ),
          ),
        ),
      );

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('@alice:example.org'), findsOneWidget);
      expect(find.text('online'), findsOneWidget);
      expect(find.text('Hello world'), findsOneWidget);
      expect(find.text('Deep work'), findsOneWidget);
      expect(find.text('In a video call · Lounge'), findsOneWidget);

      await tester.tap(find.text('Edit Profile'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Updated bio');
      final saveFinder = find.text('Save');
      await tester.ensureVisible(saveFinder);
      await tester.pumpAndSettle();
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();

      expect(savedBio, 'Updated bio');
      expect(savedEmoji, '🎧');
      expect(savedStatus, 'Deep work');
      expect(savedKind, ActivityKind.videoCall);
      expect(savedTitle, 'Lounge');
    });

    testWidgets('PeerProfileView shows presence, bio, activity and clickable members',
        (tester) async {
      String? tappedMemberId;

      await tester.pumpWidget(
        _wrapApp(
          PeerProfileView(
            room: const RoomSummary(
              id: '!team:example.org',
              displayName: 'Core Team',
              lastMessage: 'Hi',
              unreadCount: 0,
              isDirect: false,
              isEncrypted: true,
              isAdminRoom: false,
              isPinned: false,
              memberCount: 2,
            ),
            members: const [
              RoomMember(
                userId: '@alice:example.org',
                displayName: 'Alice',
                powerLevel: 100,
                role: 'Admin',
              ),
              RoomMember(
                userId: '@bob:example.org',
                displayName: 'Bob',
                powerLevel: 0,
                role: 'Member',
              ),
            ],
            memberPresences: const {
              '@alice:example.org': UserPresenceInfo(
                userId: '@alice:example.org',
                state: OnlineState.online,
                activityKind: ActivityKind.playing,
                activityTitle: 'Elden Ring',
              ),
            },
            peerPresence: const UserPresenceInfo(
              userId: '@alice:example.org',
              state: OnlineState.online,
              bio: 'Building fast encrypted chat',
              statusEmoji: '🚀',
              statusText: 'Shipping',
              activityKind: ActivityKind.coding,
              activityTitle: 'Brisk',
            ),
            messages: const [],
            isMuted: false,
            strings: const AppStrings(AppLanguage.en),
            onBack: () {},
            onToggleMute: () {},
            onMemberTap: (id) => tappedMemberId = id,
          ),
        ),
      );

      expect(find.text('Building fast encrypted chat'), findsOneWidget);
      expect(find.text('Shipping'), findsOneWidget);
      expect(find.text('Coding · Brisk'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Playing Elden Ring'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Playing Elden Ring'), findsOneWidget);

      await tester.tap(find.text('Alice'));
      await tester.pump();
      expect(tappedMemberId, '@alice:example.org');
    });
  });
}
