import 'dart:io';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/settings/sections/storage_section.dart';
import 'package:brisk/ui/widgets/media_send_dialog.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _FakeCacheMatrixService extends FakeMatrixService {
  CacheUsage usage = const CacheUsage(
    totalBytes: 12 * 1024 * 1024,
    messagesBytes: 2 * 1024 * 1024,
    imagesBytes: 6 * 1024 * 1024,
    videosBytes: 3 * 1024 * 1024,
    audioBytes: 512 * 1024,
    filesBytes: 256 * 1024,
    avatarsBytes: 256 * 1024,
    otherMediaBytes: 0,
    maxCacheSizeMb: 500,
    expiryDays: 30,
    byRoom: [
      RoomCacheUsage(
        roomId: '!dm:example.com',
        totalBytes: 8 * 1024 * 1024,
        itemCount: 4,
      ),
    ],
  );

  int? lastMaxMb;
  int? lastExpiryDays;
  ({bool clearMedia, bool clearMessages, String? roomId})? lastClear;

  @override
  Future<CacheUsage> getCacheUsage() async => usage;

  @override
  Future<CacheUsage> setCachePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async {
    lastMaxMb = maxCacheSizeMb;
    lastExpiryDays = expiryDays;
    usage = CacheUsage(
      totalBytes: usage.totalBytes,
      messagesBytes: usage.messagesBytes,
      imagesBytes: usage.imagesBytes,
      videosBytes: usage.videosBytes,
      audioBytes: usage.audioBytes,
      filesBytes: usage.filesBytes,
      avatarsBytes: usage.avatarsBytes,
      otherMediaBytes: usage.otherMediaBytes,
      maxCacheSizeMb: maxCacheSizeMb,
      expiryDays: expiryDays,
      byRoom: usage.byRoom,
    );
    return usage;
  }

  @override
  Future<CacheUsage> clearCache({
    bool clearMedia = true,
    bool clearMessages = false,
    String? roomId,
  }) async {
    lastClear = (
      clearMedia: clearMedia,
      clearMessages: clearMessages,
      roomId: roomId,
    );
    usage = CacheUsage(
      totalBytes: clearMessages ? 0 : usage.messagesBytes,
      messagesBytes: clearMessages ? 0 : usage.messagesBytes,
      imagesBytes: 0,
      videosBytes: 0,
      audioBytes: 0,
      filesBytes: 0,
      avatarsBytes: 0,
      otherMediaBytes: 0,
      maxCacheSizeMb: usage.maxCacheSizeMb,
      expiryDays: usage.expiryDays,
      byRoom: roomId != null
          ? usage.byRoom.where((r) => r.roomId != roomId).toList()
          : const [],
    );
    return usage;
  }
}

Future<AppController> _makeLoggedInController(
  _FakeCacheMatrixService matrix, {
  AppLanguage language = AppLanguage.en,
}) async {
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: InMemorySecureStorage(),
    storePathResolver: () async =>
        '${Directory.systemTemp.path}/brisk_storage_test',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
  );
  if (language == AppLanguage.fa) {
    ctrl.toggleLanguage();
  }
  await ctrl.login(
    homeserverUrl: 'https://example.org',
    username: 'alice',
    password: 'pw',
  );
  return ctrl;
}

ThemeData _theme(Brightness brightness) => BriskTheme.build(
      brightness,
      BriskAccent.azure,
      preset: brightness == Brightness.dark
          ? BriskThemePreset.nightBlue
          : BriskThemePreset.dayCrisp,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('StorageSettingsSection renders EN light & updates limits / clears safely',
      (tester) async {
    final matrix = _FakeCacheMatrixService();
    final ctrl = await _makeLoggedInController(matrix);
    addTearDown(ctrl.dispose);

    // Put a draft in a room and confirm clearing cache leaves it untouched.
    ctrl.updateDraft('!dm:example.com', 'Keep this draft safe');

    final toasts = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: ctrl,
              builder: (_, _) => StorageSettingsSection(
                controller: ctrl,
                onShowToast: (msg, {bool isError = false}) => toasts.add(msg),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('12.0 MB'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Images'), findsOneWidget);
    expect(find.text('Videos'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Avatars'), findsOneWidget);
    expect(find.text('Usage by chat'), findsOneWidget);

    // Update cache size limit to 250 MB.
    await tester.ensureVisible(find.text('250 MB'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('250 MB'));
    await tester.pumpAndSettle();
    expect(matrix.lastMaxMb, 250);
    expect(matrix.lastExpiryDays, 30);

    // Clear all cache -> confirm dialog assures keys, drafts, and queued sends stay safe.
    await tester.ensureVisible(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.textContaining('encryption keys, drafts, and unsent messages'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Clear').evaluate().isNotEmpty
        ? find.widgetWithText(ElevatedButton, 'Clear')
        : find.text('Clear').last);
    await tester.pumpAndSettle();

    expect(matrix.lastClear?.clearMedia, isTrue);
    expect(matrix.lastClear?.clearMessages, isTrue);
    expect(ctrl.draftFor('!dm:example.com'), 'Keep this draft safe');
  });

  testWidgets('StorageSettingsSection renders cleanly in Persian RTL dark mode',
      (tester) async {
    final matrix = _FakeCacheMatrixService();
    final ctrl = await _makeLoggedInController(matrix, language: AppLanguage.fa);
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(Brightness.dark),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => StorageSettingsSection(
                  controller: ctrl,
                  onShowToast: (_, {bool isError = false}) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('فضای کش‌شده'), findsOneWidget);
    expect(find.text('مصرف به تفکیک گفتگو'), findsOneWidget);
    expect(find.text('محدودیت و پاک‌سازی خودکار'), findsOneWidget);
    expect(find.text('۱۲.۰ MB'), findsOneWidget);
  });

  test('deleteAccountStoreDirectory enforces strict owner and parent guards',
      () async {
    final supportDir =
        await Directory.systemTemp.createTemp('brisk_store_guard_');
    addTearDown(() async {
      if (await supportDir.exists()) await supportDir.delete(recursive: true);
    });

    final sep = Platform.pathSeparator;
    final storeA =
        Directory('${supportDir.path}${sep}matrix_store__alice_example_org');
    final storeB =
        Directory('${supportDir.path}${sep}matrix_store__bob_example_org');
    await storeA.create();
    await storeB.create();
    await File('${storeA.path}$sep.owner').writeAsString('@alice:example.org');
    await File('${storeB.path}$sep.owner').writeAsString('@bob:example.org');

    // Wrong owner must NEVER delete Account B.
    final wrongOwner = await AppController.deleteAccountStoreDirectory(
      '@alice:example.org',
      storeB.path,
      supportDir: supportDir,
    );
    expect(wrongOwner, isFalse);
    expect(await storeB.exists(), isTrue);

    // Outside supportDir must NEVER delete.
    final outside = await Directory.systemTemp.createTemp('brisk_outside_');
    addTearDown(() async {
      if (await outside.exists()) await outside.delete(recursive: true);
    });
    final outsideDeleted = await AppController.deleteAccountStoreDirectory(
      '@alice:example.org',
      outside.path,
      supportDir: supportDir,
    );
    expect(outsideDeleted, isFalse);
    expect(await outside.exists(), isTrue);

    // Matching owner inside supportDir deletes cleanly without touching Account B.
    final deletedA = await AppController.deleteAccountStoreDirectory(
      '@alice:example.org',
      storeA.path,
      supportDir: supportDir,
    );
    expect(deletedA, isTrue);
    expect(await storeA.exists(), isFalse);
    expect(await storeB.exists(), isTrue);
  });

  test('managed temp cleanup removes brisk_paste_* and brisk_edited_* only',
      () async {
    final sep = Platform.pathSeparator;
    final pasteFile = File(
      '${Directory.systemTemp.path}${sep}brisk_paste_test_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    final editedFile = File(
      '${Directory.systemTemp.path}${sep}brisk_edited_test_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    final unrelated = File(
      '${Directory.systemTemp.path}${sep}user_photo_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await pasteFile.writeAsBytes([1, 2]);
    await editedFile.writeAsBytes([3, 4]);
    await unrelated.writeAsBytes([5, 6]);
    addTearDown(() async {
      if (await unrelated.exists()) await unrelated.delete();
    });

    expect(isBriskEditedTempPath(pasteFile.path), isTrue);
    expect(isBriskEditedTempPath(editedFile.path), isTrue);
    expect(isBriskEditedTempPath(unrelated.path), isFalse);

    await cleanupBriskEditedTempFiles([
      pasteFile.path,
      editedFile.path,
      unrelated.path,
    ]);
    expect(await pasteFile.exists(), isFalse);
    expect(await editedFile.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });
}
