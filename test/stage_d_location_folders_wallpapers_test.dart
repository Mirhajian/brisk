import 'dart:convert';
import 'dart:typed_data';

import 'package:brisk/core/link_launcher.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/core/wallpapers.dart';
import 'package:brisk/services/custom_folders_store.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/per_chat_wallpaper_store.dart';
import 'package:brisk/ui/widgets/custom_folder_dialog.dart';
import 'package:brisk/ui/widgets/location_contact_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// 1x1 transparent PNG so `FlutterMap` widget tests never touch the network.
final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeOfflineTileProvider extends TileProvider {
  _FakeOfflineTileProvider();

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
}

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

RoomSummary _room(String id, String name) => RoomSummary(
      id: id,
      displayName: name,
      lastMessage: 'Hello',
      unreadCount: 0,
      isDirect: false,
      isEncrypted: true,
      isAdminRoom: false,
      isPinned: false,
      memberCount: 3,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BriskLinkLauncher.urlLauncherOverride = null;
  });

  tearDown(() {
    BriskLinkLauncher.urlLauncherOverride = null;
  });

  group('GeoLocationData & ContactCardData parsing/validation', () {
    test('parses valid geo URIs and rejects out-of-range or malformed URIs', () {
      final tehran = GeoLocationData.tryParseGeoUri(
        'geo:35.6892,51.3890',
        label: 'Tehran',
      );
      expect(tehran, isNotNull);
      expect(tehran!.latitude, closeTo(35.6892, 0.0001));
      expect(tehran.longitude, closeTo(51.3890, 0.0001));
      expect(tehran.label, 'Tehran');
      expect(tehran.toGeoUri(), 'geo:35.689200,51.389000');
      expect(
        tehran.openStreetMapUrl,
        contains('https://www.openstreetmap.org/?mlat=35.689200&mlon=51.389000'),
      );

      final withAltitudeAndUncertainty = GeoLocationData.tryParseGeoUri(
        'geo:-33.8688,151.2093,12.5;u=10',
      );
      expect(withAltitudeAndUncertainty, isNotNull);
      expect(withAltitudeAndUncertainty!.latitude, closeTo(-33.8688, 0.0001));
      expect(withAltitudeAndUncertainty.longitude, closeTo(151.2093, 0.0001));

      // Strict range checks [-90..90], [-180..180]
      expect(GeoLocationData.tryParseGeoUri('geo:90.0001,10.0'), isNull);
      expect(GeoLocationData.tryParseGeoUri('geo:-91,10'), isNull);
      expect(GeoLocationData.tryParseGeoUri('geo:10,180.5'), isNull);
      expect(GeoLocationData.tryParseGeoUri('geo:10,-181'), isNull);
      expect(GeoLocationData.tryParseGeoUri('geo:NaN,51.3'), isNull);
      expect(GeoLocationData.tryParseGeoUri('https://example.com'), isNull);
      expect(GeoLocationData.tryParseGeoUri('geo:onlyone'), isNull);
    });

    test('serializes and parses ContactCardData JSON cleanly', () {
      const contact = ContactCardData(
        userId: '@sara:example.org',
        displayName: 'Sara Ahmadi',
      );
      final encoded = contact.toJsonString();
      final decoded = ContactCardData.fromJsonString(encoded);
      expect(decoded, contact);

      // Matrix event payload roundtrip
      final fromMatrix = ContactCardData.fromJson(contact.toMatrixJson());
      expect(fromMatrix, contact);

      // Reject invalid Matrix IDs
      expect(
        ContactCardData.fromJson(const {'userId': 'not-a-matrix-id'}),
        isNull,
      );
      expect(ContactCardData.fromJsonString('{invalid json'), isNull);
    });
  });

  group('Location & Contact widgets', () {
    testWidgets(
        'BriskLocationBubble renders map with OSM attribution and opens Maps via BriskLinkLauncher',
        (tester) async {
      Uri? launched;
      LaunchMode? mode;
      BriskLinkLauncher.urlLauncherOverride = (uri, m) async {
        launched = uri;
        mode = m;
        return true;
      };

      const loc = GeoLocationData(
        latitude: 35.6892,
        longitude: 51.3890,
        label: 'Azadi Square',
      );

      await tester.pumpWidget(
        _wrap(
          BriskLocationBubble(
            location: loc,
            tileProvider: _FakeOfflineTileProvider(),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Azadi Square'), findsOneWidget);
      expect(find.text(kOsmAttributionText), findsOneWidget);
      expect(find.text('Open in Maps'), findsOneWidget);

      await tester.tap(find.text('Open in Maps'));
      await tester.pump();
      expect(launched, isNotNull);
      expect(launched!.host, 'www.openstreetmap.org');
      expect(launched!.queryParameters['mlat'], '35.689200');
      expect(launched!.queryParameters['mlon'], '51.389000');
      expect(mode, LaunchMode.externalApplication);

      // Persian RTL check
      await tester.pumpWidget(
        _wrap(
          BriskLocationBubble(
            location: loc,
            isPersian: true,
            isOutgoing: true,
            tileProvider: _FakeOfflineTileProvider(),
          ),
          direction: TextDirection.rtl,
          brightness: Brightness.dark,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('باز کردن روی نقشه'), findsOneWidget);
    });

    testWidgets(
        'BriskLocationPickerDialog supports offline manual coordinates with validation & zero BackdropFilter',
        (tester) async {
      GeoLocationData? picked;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                picked = await showLocationPickerDialog(
                  context,
                  tileProvider: _FakeOfflineTileProvider(),
                );
              },
              child: const Text('Pick location'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Pick location'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text(kOsmAttributionText), findsOneWidget);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '95.0'); // out of range
      await tester.tap(find.text('Send location'));
      await tester.pump();
      expect(find.textContaining('-90..90'), findsOneWidget);

      await tester.enterText(fields.at(0), '48.8566');
      await tester.enterText(fields.at(1), '2.3522');
      await tester.enterText(fields.at(2), 'Paris');
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked!.latitude, closeTo(48.8566, 0.0001));
      expect(picked!.longitude, closeTo(2.3522, 0.0001));
      expect(picked!.label, 'Paris');
    });

    testWidgets(
        'BriskContactCardBubble displays contact and triggers DM callback in EN & FA',
        (tester) async {
      String? dmTarget;
      const contact = ContactCardData(
        userId: '@maryam:example.org',
        displayName: 'مریم رضایی',
      );

      await tester.pumpWidget(
        _wrap(
          BriskContactCardBubble(
            contact: contact,
            isPersian: false,
            onMessage: (userId) => dmTarget = userId,
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('مریم رضایی'), findsOneWidget);
      expect(find.text('@maryam:example.org'), findsOneWidget);

      await tester.tap(find.text('Message'));
      await tester.pump();
      expect(dmTarget, '@maryam:example.org');

      // Persian RTL variant
      dmTarget = null;
      await tester.pumpWidget(
        _wrap(
          BriskContactCardBubble(
            contact: contact,
            isPersian: true,
            isOutgoing: true,
            onMessage: (userId) => dmTarget = userId,
          ),
          direction: TextDirection.rtl,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.text('ارسال پیام'));
      await tester.pump();
      expect(dmTarget, '@maryam:example.org');
    });

    testWidgets(
        'showShareContactDialog selects existing contact with zero BackdropFilter',
        (tester) async {
      ContactCardData? shared;
      const contacts = <ContactCardData>[
        ContactCardData(userId: '@alice:example.org', displayName: 'Alice'),
        ContactCardData(userId: '@bob:example.org', displayName: 'Bob'),
      ];

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                shared = await showShareContactDialog(
                  context,
                  contacts: contacts,
                );
              },
              child: const Text('Share contact'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Share contact'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      expect(shared, contacts.first);
    });
  });

  group('CustomFoldersStore & showCustomFolderDialog', () {
    test('supports CRUD and strict per-account isolation', () async {
      final store = CustomFoldersStore();
      await store.loadForAccount('@alice:example.org');
      expect(store.folders, isEmpty);

      final work = await store.createFolder(
        name: 'Work',
        iconKey: 'work',
        roomIds: {'!r1:example.org'},
      );
      expect(store.folders, hasLength(1));
      expect(work.roomIds, {'!r1:example.org'});

      await store.setRoomMembership(work.id, '!r2:example.org', included: true);
      expect(
        store.folderById(work.id)!.roomIds,
        {'!r1:example.org', '!r2:example.org'},
      );

      // Account B sees empty folders (strict isolation).
      await store.loadForAccount('@bob:example.org');
      expect(store.folders, isEmpty);
      await store.createFolder(name: 'Family', iconKey: 'heart');
      expect(store.folders.single.name, 'Family');

      // Reload Account A from SharedPreferences.
      final freshStore = CustomFoldersStore();
      await freshStore.loadForAccount('@alice:example.org');
      expect(freshStore.folders, hasLength(1));
      expect(freshStore.folders.single.name, 'Work');
      expect(
        freshStore.folders.single.roomIds,
        {'!r1:example.org', '!r2:example.org'},
      );

      // Delete folder in Account A does not touch Account B.
      final deleted = await freshStore.deleteFolder(work.id);
      expect(deleted, isTrue);
      expect(freshStore.folders, isEmpty);

      await freshStore.loadForAccount('@bob:example.org');
      expect(freshStore.folders.single.name, 'Family');
    });

    testWidgets(
        'showCustomFolderDialog creates, edits, and deletes folders in EN & FA with zero BackdropFilter',
        (tester) async {
      CustomFolderDialogResult? result;
      final rooms = <RoomSummary>[
        _room('!design:example.org', 'Design Team'),
        _room('!ops:example.org', 'Ops Alerts'),
      ];

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showCustomFolderDialog(
                  context,
                  availableRooms: rooms,
                );
              },
              child: const Text('New folder'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('New folder'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'Engineering');
      await tester.tap(find.text('Design Team'));
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.deleted, isFalse);
      expect(result!.folder.name, 'Engineering');
      expect(result!.folder.roomIds, {'!design:example.org'});

      // Edit & delete in Persian RTL
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showCustomFolderDialog(
                  context,
                  existingFolder: result!.folder,
                  availableRooms: rooms,
                  isPersian: true,
                );
              },
              child: const Text('ویرایش پوشه'),
            ),
          ),
          direction: TextDirection.rtl,
        ),
      );

      await tester.tap(find.text('ویرایش پوشه'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.text('حذف پوشه'));
      await tester.pumpAndSettle();
      expect(result!.deleted, isTrue);
    });
  });

  group('PerChatWallpaperStore & showPerChatWallpaperPicker', () {
    test('persists per-room wallpaper overrides isolated per account', () async {
      final store = PerChatWallpaperStore();
      await store.loadForAccount('@alice:example.org');

      expect(
        store.resolveForRoom('!r1:example.org', fallback: ChatWallpaper.solid),
        ChatWallpaper.solid,
      );

      await store.setRoomWallpaper('!r1:example.org', ChatWallpaper.forest);
      expect(store.wallpaperForRoom('!r1:example.org'), ChatWallpaper.forest);
      expect(store.wallpaperIdForRoom('!r1:example.org'), 'forest');

      // Account B is isolated.
      await store.loadForAccount('@bob:example.org');
      expect(store.wallpaperForRoom('!r1:example.org'), isNull);
      await store.setRoomWallpaper('!r1:example.org', ChatWallpaper.minimalDots);
      expect(
        store.wallpaperForRoom('!r1:example.org'),
        ChatWallpaper.minimalDots,
      );

      // Reload Account A and reset override to global default.
      final reloaded = PerChatWallpaperStore();
      await reloaded.loadForAccount('@alice:example.org');
      expect(reloaded.wallpaperForRoom('!r1:example.org'), ChatWallpaper.forest);

      await reloaded.setRoomWallpaper('!r1:example.org', null);
      expect(reloaded.wallpaperForRoom('!r1:example.org'), isNull);
      expect(
        reloaded.resolveForRoom('!r1:example.org', fallback: ChatWallpaper.dusk),
        ChatWallpaper.dusk,
      );
    });

    testWidgets(
        'showPerChatWallpaperPicker selects custom wallpaper and global default in EN & FA with zero BackdropFilter',
        (tester) async {
      PerChatWallpaperSelection? selection;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                selection = await showPerChatWallpaperPicker(
                  context,
                  roomName: 'Design Team',
                  globalDefault: ChatWallpaper.solid,
                );
              },
              child: const Text('Pick wallpaper'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Pick wallpaper'));
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.text('Quiet Pine'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(selection, const PerChatWallpaperSelection.custom(ChatWallpaper.forest));

      // Persian RTL reset to global default
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                selection = await showPerChatWallpaperPicker(
                  context,
                  currentOverride: ChatWallpaper.forest,
                  globalDefault: ChatWallpaper.aurora,
                  isPersian: true,
                );
              },
              child: const Text('انتخاب پس‌زمینه'),
            ),
          ),
          direction: TextDirection.rtl,
          brightness: Brightness.dark,
        ),
      );

      await tester.tap(find.text('انتخاب پس‌زمینه'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      await tester.tap(find.textContaining('استفاده از پیش‌فرض سراسری'));
      await tester.pump();
      await tester.tap(find.text('اعمال'));
      await tester.pumpAndSettle();
      expect(selection, const PerChatWallpaperSelection.useDefault());
    });
  });
}
