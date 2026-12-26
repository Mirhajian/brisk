import 'dart:io';

import 'package:brisk/core/theme.dart';
import 'package:brisk/services/saved_messages_store.dart';
import 'package:brisk/ui/saved_messages_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late File storageFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('brisk_saved_messages_test_');
    storageFile = File('${tempDir.path}/brisk_saved_messages.json');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('SavedMessagesStore persistence & CRUD', () {
    test('loads cleanly when storage file does not exist', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      expect(store.isLoaded, isTrue);
      expect(store.items, isEmpty);
      expect(store.allTags, isEmpty);
    });

    test('recovers cleanly from malformed JSON', () async {
      await storageFile.writeAsString('{not valid json');
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      expect(store.isLoaded, isTrue);
      expect(store.items, isEmpty);
    });

    test('adds notes, extracts hashtags (ignoring URLs and code), and reloads', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final note = await store.addNote(
        'Ship design tokens #Work #Design_System #برنامه',
        tags: ['  #WORK ', 'sprint-1'],
        createdAt: DateTime.utc(2026, 12, 25, 10, 0),
      );
      expect(note.kind, SavedItemKind.note);
      expect(note.tags, ['work', 'sprint-1', 'design_system', 'برنامه']);

      final link = await store.addNote(
        'Read https://dart.dev/guides#null-safety later #docs',
        createdAt: DateTime.utc(2026, 12, 25, 10, 1),
      );
      expect(link.kind, SavedItemKind.link);
      expect(link.tags, ['docs']);

      final code = await store.addNote(
        '# Python comment\nprint("hi")',
        kind: SavedItemKind.code,
        tags: ['python'],
        createdAt: DateTime.utc(2026, 12, 25, 10, 2),
      );
      expect(code.kind, SavedItemKind.code);
      expect(code.tags, ['python']);

      expect(storageFile.existsSync(), isTrue);

      final reloaded = SavedMessagesStore(storageFile: storageFile);
      await reloaded.load();
      expect(reloaded.items.length, 3);
      expect(reloaded.items.first.id, code.id);
      expect(reloaded.findById(note.id)?.tags, note.tags);
      expect(reloaded.findById(link.id)?.kind, SavedItemKind.link);
      expect(reloaded.findById(code.id)?.tags, ['python']);
      expect(
        reloaded.allTags,
        ['design_system', 'docs', 'python', 'sprint-1', 'work', 'برنامه'],
      );
      expect(reloaded.tagCounts['work'], 1);
    });

    test('saves forwarded items with sender and room metadata', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final fwd = await store.addForwarded(
        text: 'Meet at 4pm #sync',
        sourceSender: 'Sara',
        sourceRoom: 'Lounge',
        createdAt: DateTime.utc(2026, 12, 25, 11, 0),
      );
      expect(fwd.kind, SavedItemKind.forwarded);
      expect(fwd.sourceSender, 'Sara');
      expect(fwd.sourceRoom, 'Lounge');
      expect(fwd.tags, ['sync']);

      final reloaded = SavedMessagesStore(storageFile: storageFile);
      await reloaded.load();
      final item = reloaded.findById(fwd.id);
      expect(item, isNotNull);
      expect(item!.sourceSender, 'Sara');
      expect(item.sourceRoom, 'Lounge');
    });

    test('manages checklist entries and toggles completion state', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final list = await store.addChecklist(
        title: 'Release prep #ops',
        entries: ['  Build macOS  ', '', 'Run tests', 'Tag commit'],
      );
      expect(list.kind, SavedItemKind.checklist);
      expect(list.checklist.length, 3);
      expect(list.tags, ['ops']);
      expect(list.checklist.every((e) => !e.done), isTrue);

      final toggled = await store.toggleChecklistItem(
        list.id,
        list.checklist[1].id,
      );
      expect(toggled, isTrue);
      expect(
        await store.toggleChecklistItem(list.id, 'missing_entry'),
        isFalse,
      );

      final reloaded = SavedMessagesStore(storageFile: storageFile);
      await reloaded.load();
      final reloadedList = reloaded.findById(list.id)!;
      expect(reloadedList.checklist[0].done, isFalse);
      expect(reloadedList.checklist[1].done, isTrue);
      expect(reloadedList.checklist[2].done, isFalse);
    });

    test('pins items to the top regardless of timestamp', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final older = await store.addNote(
        'Older item',
        createdAt: DateTime.utc(2026, 12, 20),
      );
      final newer = await store.addNote(
        'Newer item',
        createdAt: DateTime.utc(2026, 12, 25),
      );
      expect(store.items.map((e) => e.id).toList(), [newer.id, older.id]);

      await store.togglePin(older.id);
      expect(store.pinnedCount, 1);
      expect(store.items.map((e) => e.id).toList(), [older.id, newer.id]);

      final reloaded = SavedMessagesStore(storageFile: storageFile);
      await reloaded.load();
      expect(reloaded.items.map((e) => e.id).toList(), [older.id, newer.id]);
    });

    test('updates items, tags, reminders, and deletes/restores', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final item = await store.addNote('Initial note');
      final due = DateTime.utc(2026, 12, 28, 9, 30);

      await store.setReminder(item.id, due);
      expect(store.findById(item.id)?.reminderAt, due);

      await store.addTag(item.id, '#Focus');
      expect(await store.addTag(item.id, 'focus'), isFalse);
      expect(store.findById(item.id)?.tags, ['focus']);

      await store.updateItem(
        item.id,
        text: 'Updated text #Urgent',
        pinned: true,
      );
      final updated = store.findById(item.id)!;
      expect(updated.text, 'Updated text #Urgent');
      expect(updated.tags, ['focus', 'urgent']);
      expect(updated.pinned, isTrue);
      expect(updated.reminderAt, due);

      await store.removeTag(item.id, '#FOCUS');
      expect(store.findById(item.id)?.tags, ['urgent']);

      await store.setReminder(item.id, null);
      expect(store.findById(item.id)?.reminderAt, isNull);

      final deleted = await store.deleteItem(item.id);
      expect(deleted, isTrue);
      expect(store.items, isEmpty);

      await store.restoreItem(updated);
      expect(store.items.length, 1);
      expect(store.findById(item.id)?.text, 'Updated text #Urgent');
    });

    test('strictly isolates saved messages per account via switchAccount', () async {
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      expect(
        SavedMessagesStore.fileNameForAccount('@a:example.com'),
        'brisk_saved_messages_a_example_com.json',
      );
      expect(
        SavedMessagesStore.fileNameForAccount('@b:example.com'),
        'brisk_saved_messages_b_example_com.json',
      );
      expect(
        SavedMessagesStore.fileNameForAccount(null),
        'brisk_saved_messages_default.json',
      );

      final store = SavedMessagesStore(accountId: '@a:example.com');
      await store.load();
      expect(store.accountId, '@a:example.com');
      await store.addNote('Account A secret note #alpha');
      expect(store.items.map((e) => e.text).toList(), ['Account A secret note #alpha']);

      // Track listener notifications to ensure Account A items vanish immediately
      // when switching to Account B (never flicker/leak).
      var sawLeakDuringSwitch = false;
      void listener() {
        if (store.accountId == '@b:example.com' &&
            store.items.any((e) => e.text.contains('Account A'))) {
          sawLeakDuringSwitch = true;
        }
      }
      store.addListener(listener);

      await store.switchAccount('@b:example.com');
      expect(sawLeakDuringSwitch, isFalse);
      expect(store.accountId, '@b:example.com');
      expect(store.isLoaded, isTrue);
      expect(store.items, isEmpty);

      await store.addNote('Account B private note #beta');
      expect(store.items.map((e) => e.text).toList(), ['Account B private note #beta']);

      // Switch back to Account A and confirm only Account A's note loads.
      await store.switchAccount('@a:example.com');
      expect(store.items.length, 1);
      expect(store.items.single.text, 'Account A secret note #alpha');
      expect(store.allTags, ['alpha']);

      // Switch to null (default) account and confirm empty isolation.
      await store.switchAccount(null);
      expect(store.accountId, isNull);
      expect(store.items, isEmpty);

      // Verify separate files exist on disk.
      expect(
        File('${tempDir.path}/brisk_saved_messages_a_example_com.json').existsSync(),
        isTrue,
      );
      expect(
        File('${tempDir.path}/brisk_saved_messages_b_example_com.json').existsSync(),
        isTrue,
      );

      // Safe clear and dispose.
      store.removeListener(listener);
      store.clear();
      expect(store.isLoaded, isFalse);
      expect(store.items, isEmpty);
      store.dispose();
    });

    test('addMedia and addMediaAlbum persist cleanly without leaking filename into text', () async {
      final store = SavedMessagesStore(storageFile: storageFile);
      await store.load();

      final photo = await store.addMedia(
        path: '/tmp/IMG_20261226_123456.png',
        filename: 'IMG_20261226_123456.png',
        mimeType: 'image/png',
        mediaKind: 'image',
        compressed: true,
      );
      expect(photo.kind, SavedItemKind.media);
      expect(photo.text, isEmpty);
      expect(photo.mediaPath, '/tmp/IMG_20261226_123456.png');
      expect(photo.mediaFilename, 'IMG_20261226_123456.png');
      expect(photo.mediaMimeType, 'image/png');
      expect(photo.mediaKind, 'image');
      expect(photo.compressed, isTrue);
      expect(photo.hasMedia, isTrue);

      final doc = await store.addMedia(
        path: '/tmp/spec.pdf',
        filename: 'spec.pdf',
        mimeType: 'application/pdf',
        mediaKind: 'file',
        caption: '  Project spec #docs  ',
        compressed: false,
      );
      expect(doc.text, 'Project spec #docs');
      expect(doc.compressed, isFalse);
      expect(doc.tags, ['docs']);

      final album = await store.addMediaAlbum(
        items: const [
          (
            path: '/tmp/shot_1.jpg',
            filename: 'shot_1.jpg',
            mimeType: 'image/jpeg',
            mediaKind: 'image',
          ),
          (
            path: '/tmp/shot_2.png',
            filename: 'shot_2.png',
            mimeType: 'image/png',
            mediaKind: 'image',
          ),
        ],
        caption: '  Trip photos  ',
        compressed: false,
      );
      expect(album.kind, SavedItemKind.media);
      expect(album.text, 'Trip photos');
      expect(album.compressed, isFalse);
      expect(album.mediaItems.length, 2);
      expect(album.mediaItems[0]['filename'], 'shot_1.jpg');
      expect(album.mediaItems[1]['mediaKind'], 'image');

      final reloaded = SavedMessagesStore(storageFile: storageFile);
      await reloaded.load();
      expect(reloaded.items.length, 3);

      final reloadedPhoto = reloaded.findById(photo.id)!;
      expect(reloadedPhoto.text, isEmpty);
      expect(reloadedPhoto.mediaFilename, 'IMG_20261226_123456.png');
      expect(reloadedPhoto.mediaMimeType, 'image/png');
      expect(reloadedPhoto.mediaKind, 'image');
      expect(reloadedPhoto.compressed, isTrue);

      final reloadedDoc = reloaded.findById(doc.id)!;
      expect(reloadedDoc.text, 'Project spec #docs');
      expect(reloadedDoc.compressed, isFalse);

      final reloadedAlbum = reloaded.findById(album.id)!;
      expect(reloadedAlbum.text, 'Trip photos');
      expect(reloadedAlbum.compressed, isFalse);
      expect(reloadedAlbum.mediaItems.length, 2);
      expect(reloadedAlbum.mediaItems[1]['path'], '/tmp/shot_2.png');

      // Backward compatibility: old JSON items without media fields load cleanly.
      final legacyFile = File('${tempDir.path}/legacy.json');
      await legacyFile.writeAsString('''
{
  "version": 1,
  "items": [
    {
      "id": "old_1",
      "kind": "note",
      "text": "Legacy note",
      "createdAt": "2026-01-01T12:00:00.000Z",
      "tags": ["old"],
      "pinned": false
    }
  ]
}
''');
      final legacyStore = SavedMessagesStore(storageFile: legacyFile);
      await legacyStore.load();
      final legacy = legacyStore.findById('old_1')!;
      expect(legacy.mediaPath, isNull);
      expect(legacy.mediaFilename, isNull);
      expect(legacy.mediaMimeType, isNull);
      expect(legacy.mediaKind, isNull);
      expect(legacy.compressed, isTrue);
      expect(legacy.mediaItems, isEmpty);
      expect(legacy.hasMedia, isFalse);
    });
  });

  group('SavedMessagesView widget smoke tests', () {
    testWidgets('renders LTR English items, toggles checklist, and filters tags',
        (tester) async {
      tester.view.physicalSize = const Size(1360, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = SavedMessagesStore(storageFile: storageFile);
      await tester.runAsync(() async {
        await store.addForwarded(
          text: 'Check this spec #design',
          sourceSender: 'Sara',
          sourceRoom: 'Lounge',
        );
        await store.addNote(
          'https://flutter.dev/docs #flutter',
          reminderAt: DateTime.now().subtract(const Duration(hours: 2)),
        );
        await store.addNote(
          'flutter test',
          kind: SavedItemKind.code,
        );
        await store.addChecklist(
          title: 'Launch checklist',
          entries: ['Verify UI', 'Ship build'],
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
          home: Scaffold(
            body: SavedMessagesView(
              store: store,
              isRtl: false,
              animationsEnabled: false,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Saved Messages'), findsOneWidget);
      expect(find.text('From Sara · Lounge'), findsOneWidget);
      expect(find.text('Launch checklist'), findsOneWidget);
      expect(find.text('0/2'), findsOneWidget);

      await tester.tap(find.text('Verify UI'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
      expect(find.text('1/2'), findsOneWidget);

      // Filter by #design tag pill in filter row.
      await tester.ensureVisible(find.text('#design').first);
      await tester.pump();
      await tester.tap(find.text('#design').first);
      await tester.pump();
      expect(find.text('From Sara · Lounge'), findsOneWidget);
      expect(find.text('Launch checklist'), findsNothing);
    });

    testWidgets('renders RTL Persian layout cleanly', (tester) async {
      tester.view.physicalSize = const Size(420, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = SavedMessagesStore(storageFile: storageFile);
      await tester.runAsync(() async {
        await store.addNote(
          'یادداشت آزمایشی #کار',
          reminderAt: DateTime.now().add(const Duration(hours: 4)),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(Brightness.light, BriskAccent.ocean),
          home: Scaffold(
            body: SavedMessagesView(
              store: store,
              isRtl: true,
              animationsEnabled: false,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('پیام‌های ذخیره‌شده'), findsOneWidget);
      expect(find.text('یادداشت آزمایشی #کار'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'header click opens Info panel tabs (Links/Code/Tags/Pinned/Checklists/Reminders/Media)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = SavedMessagesStore(storageFile: storageFile);
        await tester.runAsync(() async {
          await store.addNote(
            'Reference https://dart.dev/guides #docs',
            pinned: true,
          );
          await store.addNote(
            'final x = 42;',
            kind: SavedItemKind.code,
          );
          await store.addChecklist(
            title: 'Sprint tasks',
            entries: ['Design', 'Implement'],
          );
          await store.addNote(
            'Call team',
            reminderAt: DateTime.now().add(const Duration(hours: 2)),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: Scaffold(
              body: SavedMessagesView(
                store: store,
                isRtl: false,
                animationsEnabled: false,
              ),
            ),
          ),
        );
        await tester.pump();

        // Tap the header to open Info view.
        await tester.tap(find.byKey(const ValueKey('saved-messages-header-trigger')));
        await tester.pump();

        expect(find.text('Saved Info'), findsOneWidget);
        expect(find.text('dart.dev'), findsOneWidget);
        expect(find.byTooltip('Open link'), findsOneWidget);
        expect(find.byTooltip('Copy'), findsOneWidget);

        // Code tab
        await tester.tap(find.byKey(const ValueKey('saved-info-tab-code')));
        await tester.pump();
        expect(find.text('final x = 42;'), findsOneWidget);

        // Media/Files tab empty state
        await tester.tap(find.byKey(const ValueKey('saved-info-tab-mediaFiles')));
        await tester.pump();
        expect(find.text('No saved media or files yet.'), findsOneWidget);

        // Checklists tab with progress bar
        await tester.tap(find.byKey(const ValueKey('saved-info-tab-checklists')));
        await tester.pump();
        expect(find.text('Sprint tasks'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        // Pinned tab
        await tester.tap(find.byKey(const ValueKey('saved-info-tab-pinned')));
        await tester.pump();
        expect(find.text('Reference https://dart.dev/guides #docs'), findsOneWidget);

        // Reminders tab
        final remindersTab = find.byKey(const ValueKey('saved-info-tab-reminders'));
        await tester.ensureVisible(remindersTab);
        await tester.pump();
        await tester.tap(remindersTab);
        await tester.pump();
        expect(find.text('Call team'), findsOneWidget);

        // Tags tab -> clicking #docs jumps back filtered to #docs
        final tagsTab = find.byKey(const ValueKey('saved-info-tab-tags'));
        await tester.ensureVisible(tagsTab);
        await tester.pump();
        await tester.tap(tagsTab);
        await tester.pump();
        expect(find.text('#docs'), findsOneWidget);
        await tester.tap(find.text('#docs'));
        await tester.pump();

        expect(find.text('Saved Info'), findsNothing);
        expect(find.text('Saved Messages'), findsOneWidget);
        // Appears in both the pinned banner and the filtered timeline bubble.
        expect(
          find.text('Reference https://dart.dev/guides #docs'),
          findsNWidgets(2),
        );
        expect(find.text('Sprint tasks'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders tappable @username and @username:domain.com mentions with hover pill and ignores emails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tapped = <String>[];
        final store = SavedMessagesStore(storageFile: storageFile);
        await tester.runAsync(() async {
          await store.addNote(
            'Ping @alice and @bob:example.com or email foo@bar.com',
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: Scaffold(
              body: SavedMessagesView(
                store: store,
                isRtl: false,
                animationsEnabled: false,
                onMentionTap: tapped.add,
                mentionResolver: (mention) {
                  if (mention == '@bob:example.com') {
                    return (
                      displayName: 'Bob Builder',
                      handle: '@bob',
                      avatarBytes: null,
                    );
                  }
                  return null;
                },
              ),
            ),
          ),
        );
        await tester.pump();

        // Tap @alice and @bob:example.com tokens
        expect(find.text('@alice'), findsOneWidget);
        expect(find.text('@bob:example.com'), findsOneWidget);
        expect(find.text('@bar.com'), findsNothing);

        await tester.tap(find.text('@alice'));
        await tester.tap(find.text('@bob:example.com'));
        expect(tapped, ['@alice', '@bob:example.com']);

        // Hover @bob:example.com to verify floating pill tooltip
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(find.text('@bob:example.com')));
        await tester.pump();

        expect(
          find.byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText().contains('Bob Builder (@bob)'),
          ),
          findsOneWidget,
        );

        await gesture.moveTo(Offset.zero);
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'uses 82px header clearance when showBackButton is true and renders image/album without filename captions',
      (tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = SavedMessagesStore(storageFile: storageFile);
        await tester.runAsync(() async {
          await store.addMedia(
            path: '${tempDir.path}/secret_camera_name.png',
            filename: 'secret_camera_name.png',
            mimeType: 'image/png',
            mediaKind: 'image',
          );
          await store.addMediaAlbum(
            items: [
              (
                path: '${tempDir.path}/album_a.jpg',
                filename: 'album_a.jpg',
                mimeType: 'image/jpeg',
                mediaKind: 'image',
              ),
              (
                path: '${tempDir.path}/album_b.jpg',
                filename: 'album_b.jpg',
                mimeType: 'image/jpeg',
                mediaKind: 'image',
              ),
            ],
            caption: 'Weekend shots',
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
            home: Scaffold(
              body: SavedMessagesView(
                store: store,
                isRtl: false,
                showBackButton: true,
                animationsEnabled: false,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pump();

        // Header height includes macOS traffic-light clearance when narrow.
        final headerBox = tester.getSize(
          find.ancestor(
            of: find.byKey(const ValueKey('saved-messages-header-trigger')),
            matching: find.byType(Container),
          ).first,
        );
        expect(headerBox.height, 82.0);

        // Real caption renders; image filenames do not.
        expect(find.text('Weekend shots'), findsOneWidget);
        expect(find.text('secret_camera_name.png'), findsNothing);
        expect(find.text('album_a.jpg'), findsNothing);
        expect(find.text('album_b.jpg'), findsNothing);

        // Open Info -> Media/Files tab and confirm real saved media items appear.
        await tester.tap(find.byKey(const ValueKey('saved-messages-header-trigger')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('saved-info-tab-mediaFiles')));
        await tester.pump();
        expect(find.text('Weekend shots'), findsOneWidget);
        expect(find.text('Photo'), findsOneWidget);
        expect(find.text('secret_camera_name.png'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
