import 'dart:async';

import 'package:brisk/core/localization.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/app_lock_service.dart';
import 'package:brisk/services/devices_service.dart';
import 'package:brisk/services/models.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/settings/settings_primitives.dart';
import 'package:brisk/ui/settings_view.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _TestMatrixService extends FakeMatrixService {
  _TestMatrixService({
    this.pendingCount = 0,
    this.encryptionStatus,
    this.rooms = const [],
    this.rotateError,
  });

  int pendingCount;
  EncryptionStatus? encryptionStatus;
  List<RoomSummary> rooms;
  int logoutCalls = 0;
  int rotateCalls = 0;
  final String rotatedKey = 'EsTc12345678ABCDEFGH9012IJKL3456';
  Object? rotateError;
  final _roomsStreamCtrl = StreamController<List<RoomSummary>>.broadcast();

  @override
  Stream<List<RoomSummary>> get roomsStream => _roomsStreamCtrl.stream;

  void emitRooms(List<RoomSummary> next) {
    rooms = next;
    _roomsStreamCtrl.add(next);
  }

  @override
  Future<String> resetRecoveryKey() async {
    rotateCalls++;
    if (rotateError != null) throw rotateError!;
    return rotatedKey;
  }

  @override
  Future<int> countPendingSends() async => pendingCount;

  @override
  Future<EncryptionStatus> getEncryptionStatus() async =>
      encryptionStatus ??
      const EncryptionStatus(
        userId: '@alex:example.org',
        deviceId: 'DEV_MAC_01',
        recoveryState: 'disabled',
        backupState: 'disabled',
        isCrossSigningReady: false,
        backupExistsOnServer: false,
      );

  @override
  Future<List<RoomSummary>> loadRooms() async => rooms;

  @override
  Future<void> logout() async {
    logoutCalls++;
  }
}

class _FakeDevicesService extends DevicesService {
  _FakeDevicesService(this.items);

  final List<MatrixDeviceSession> items;

  @override
  Future<List<MatrixDeviceSession>> listDevices({
    required SessionInfo session,
  }) async =>
      items;
}

Future<AppController> _buildController({
  required ServerCapabilities capabilities,
  bool hasAdmin = false,
  AppLanguage language = AppLanguage.en,
  BriskThemePreset preset = BriskThemePreset.dayCrisp,
  int pendingCount = 0,
  EncryptionStatus? encryptionStatus,
  _TestMatrixService? matrixOut,
}) async {
  final adminRooms = hasAdmin
      ? const [
          RoomSummary(
            id: '!admin:example.org',
            displayName: 'Server Admin',
            lastMessage: 'Ready',
            unreadCount: 0,
            isDirect: false,
            isEncrypted: true,
            encryptionState: RoomEncryptionState.encrypted,
            isAdminRoom: true,
            isPinned: false,
            memberCount: 2,
            lastTimestampMs: 1700000000000,
          ),
        ]
      : const <RoomSummary>[];
  final matrix = matrixOut ??
      _TestMatrixService(
        pendingCount: pendingCount,
        encryptionStatus: encryptionStatus,
        rooms: adminRooms,
      );
  matrix.rooms = adminRooms;
  const primary = SessionInfo(
    homeserverUrl: 'https://chat.example.org',
    userId: '@alex:example.org',
    deviceId: 'DEV_MAC_01',
    accessToken: 'tok_fake',
    serverName: 'example.org',
  );
  const secondary = SessionInfo(
    homeserverUrl: 'https://team.example.net',
    userId: '@alex.work:example.net',
    deviceId: 'DEV_WORK_02',
    accessToken: 'tok_fake_2',
    serverName: 'example.net',
  );
  final storage = InMemorySecureStorage();
  await storage.saveSession(primary);
  await storage.saveSession(secondary);
  await storage.setActiveAccount(primary.userId);
  final ctrl = AppController(
    matrixService: matrix,
    secureStorage: storage,
    initialServerCapabilities: capabilities,
    defaultHomeserverUrl: 'https://chat.example.org',
    storePathResolver: () async => '/tmp/brisk-settings-test',
    appLockService: AppLockService(
      read: (_) async => null,
      write: (_, _) async {},
      delete: (_) async {},
      canEvaluateBiometrics: () async => false,
    ),
    serverCapabilitiesService: ServerCapabilitiesService(
      sender: (_, _, _) async => (
        statusCode: 200,
        body: '{}',
        headers: const <String, String>{},
      ),
    ),
  );
  await ctrl.initialize();
  ctrl.language = language;
  ctrl.themePreset = preset;
  ctrl.session = primary;
  ctrl.accounts = const [primary, secondary];
  ctrl.myProfile = const MyProfile(
    userId: '@alex:example.org',
    displayName: 'Alex Carter',
  );
  ctrl.encryptionStatus = encryptionStatus ??
      const EncryptionStatus(
        userId: '@alex:example.org',
        deviceId: 'DEV_MAC_01',
        recoveryState: 'disabled',
        backupState: 'disabled',
        isCrossSigningReady: false,
        backupExistsOnServer: false,
      );
  if (hasAdmin) {
    matrix.emitRooms(adminRooms);
  }
  return ctrl;
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  required AppController controller,
  required Size size,
  SettingsCategory initialCategory = SettingsCategory.privacy,
  VoidCallback? onOpenAdmin,
  DevicesService? devicesService,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: BriskTheme.build(
        controller.themePreset.brightness,
        controller.accent,
        preset: controller.themePreset,
      ),
      home: Scaffold(
        body: InlineSettingsWorkspace(
          controller: controller,
          initialCategory: initialCategory,
          onOpenAdmin: onOpenAdmin,
          devicesService: devicesService ??
              _FakeDevicesService(const [
                MatrixDeviceSession(
                  deviceId: 'DEV_MAC_01',
                  displayName: 'MacBook Pro',
                  lastSeenIp: '198.51.100.12',
                  isCurrent: true,
                ),
                MatrixDeviceSession(
                  deviceId: 'DEV_AND_09',
                  displayName: 'Pixel 9',
                  lastSeenIp: '203.0.113.44',
                ),
              ]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Full-text search finds nested EN/FA items and respects capability/admin gating',
      (tester) async {
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: false,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        probedAt: DateTime.now(),
      ),
      hasAdmin: false,
    );
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
    );

    final searchField = find.byType(TextField).first;
    await tester.enterText(searchField, 'backup');
    await tester.pumpAndSettle();
    expect(find.text('Key Backup & Recovery Key'), findsOneWidget);

    await tester.enterText(searchField, 'last seen');
    await tester.pumpAndSettle();
    expect(find.text('Last Seen & Online'), findsNothing);
    expect(find.text('No matching settings'), findsOneWidget);

    await tester.enterText(searchField, 'admin');
    await tester.pumpAndSettle();
    expect(find.text('Admin Console'), findsNothing);

    await tester.enterText(searchField, 'فارسی');
    await tester.pumpAndSettle();
    expect(find.text('Language (English / فارسی)'), findsOneWidget);
  });

  testWidgets('Conduit hides presence privacy; Synapse shows it; unsupported backup hides cloud CTA',
      (tester) async {
    final conduitCtrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: false,
        supportsKeyBackup: false,
        supportsDevicesApi: true,
        serverSoftwareHint: 'Conduit',
        probedAt: DateTime.now(),
      ),
    );
    addTearDown(conduitCtrl.dispose);

    await _pumpSettings(
      tester,
      controller: conduitCtrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.privacy,
    );
    expect(find.text('Last seen & online'), findsNothing);
    expect(find.text('Enable key backup'), findsNothing);
    expect(find.text('Export room keys'), findsOneWidget);
    expect(find.text('Import room keys'), findsOneWidget);

    final synapseCtrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: true,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        serverSoftwareHint: 'Synapse',
        probedAt: DateTime.now(),
      ),
    );
    addTearDown(synapseCtrl.dispose);

    await _pumpSettings(
      tester,
      controller: synapseCtrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.privacy,
    );
    expect(find.text('Last seen & online'), findsOneWidget);
    expect(find.text('Enable key backup'), findsOneWidget);
  });

  testWidgets('Admin Console entry appears only for admins and invokes callback',
      (tester) async {
    var tapped = 0;
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(probedAt: DateTime.now()),
      hasAdmin: true,
    );
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
      onOpenAdmin: () => tapped++,
    );

    expect(find.text('Admin Console'), findsOneWidget);
    await tester.tap(find.text('Admin Console'));
    await tester.pumpAndSettle();
    expect(tapped, 1);
  });

  testWidgets('Safe Sign Out warns about BOTH missing key backup and unsent messages without popping inline shell',
      (tester) async {
    final matrix = _TestMatrixService(pendingCount: 3);
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsKeyBackup: true,
        probedAt: DateTime.now(),
      ),
      pendingCount: 3,
      matrixOut: matrix,
    );
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.privacy,
    );

    final dialogFuture = showSafeSignOutDialog(
      tester.element(find.byType(InlineSettingsWorkspace)),
      controller: ctrl,
      onOpenKeyBackup: () {},
      popParentOnConfirm: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('Encryption key backup is not active'), findsOneWidget);
    expect(find.textContaining('3 unsent messages queued'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await dialogFuture;
    expect(matrix.logoutCalls, 0);
    expect(find.byType(InlineSettingsWorkspace), findsOneWidget);
  });

  testWidgets('Zero BackdropFilter anywhere in Settings across Desktop, Tablet, and Mobile (EN & FA)',
      (tester) async {
    for (final spec in const [
      (Size(1280, 800), AppLanguage.en, BriskThemePreset.dayCrisp),
      (Size(820, 1080), AppLanguage.en, BriskThemePreset.nightBlue),
      (Size(390, 844), AppLanguage.fa, BriskThemePreset.nightBlue),
    ]) {
      final ctrl = await _buildController(
        capabilities: ServerCapabilities(
          supportsPresence: true,
          supportsKeyBackup: true,
          supportsDevicesApi: true,
          probedAt: DateTime.now(),
        ),
        hasAdmin: true,
        language: spec.$2,
        preset: spec.$3,
      );
      await _pumpSettings(
        tester,
        controller: ctrl,
        size: spec.$1,
        initialCategory: SettingsCategory.appearance,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
      ctrl.dispose();
    }
  });

  testWidgets('Create new recovery key confirms warning, shows grouped blocks, and gates Done behind save checkbox',
      (tester) async {
    final matrix = _TestMatrixService(
      encryptionStatus: const EncryptionStatus(
        userId: '@alex:example.org',
        deviceId: 'DEV_MAC_01',
        recoveryState: 'enabled',
        backupState: 'enabled',
        isCrossSigningReady: true,
        backupExistsOnServer: true,
      ),
    );
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: true,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        probedAt: DateTime.now(),
      ),
      encryptionStatus: matrix.encryptionStatus,
      matrixOut: matrix,
    );
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.privacy,
    );

    expect(find.text('Create new recovery key'), findsOneWidget);
    await tester.tap(find.text('Create new recovery key'));
    await tester.pumpAndSettle();

    expect(find.textContaining('old recovery key stop working'), findsOneWidget);
    await tester.tap(find.text('Create new key'));
    await tester.pumpAndSettle();

    expect(matrix.rotateCalls, 1);
    expect(find.text('EsTc 1234 5678 ABCD EFGH 9012 IJKL 3456'), findsOneWidget);

    // Done cannot close the dialog until the confirmation checkbox is checked.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Your new recovery key'), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Your new recovery key'), findsNothing);
  });

  testWidgets('Create new recovery key refuses safely with clear error when secrets are missing',
      (tester) async {
    final matrix = _TestMatrixService(
      encryptionStatus: const EncryptionStatus(
        userId: '@alex:example.org',
        deviceId: 'DEV_MAC_01',
        recoveryState: 'enabled',
        backupState: 'enabled',
        isCrossSigningReady: true,
        backupExistsOnServer: true,
      ),
      rotateError: Exception(
        'MISSING_SECRETS_BACKUP_KEY: Backup decryption key is missing on this device.',
      ),
    );
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: true,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        probedAt: DateTime.now(),
      ),
      encryptionStatus: matrix.encryptionStatus,
      matrixOut: matrix,
    );
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.privacy,
    );

    await tester.tap(find.text('Create new recovery key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create new key'));
    await tester.pumpAndSettle();

    expect(find.text('Could not create new recovery key'), findsOneWidget);
    expect(find.textContaining('Backup decryption key is missing'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });

  testWidgets('Account & Profile removes duplicate Accounts section and legacy QR row; switching navigates to Chats',
      (tester) async {
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: true,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        probedAt: DateTime.now(),
      ),
    );
    ctrl.setSidebarSection(AppSidebarSection.settings);
    addTearDown(ctrl.dispose);

    await _pumpSettings(
      tester,
      controller: ctrl,
      size: const Size(1280, 800),
      initialCategory: SettingsCategory.account,
    );

    expect(find.textContaining('Accounts ('), findsNothing);
    expect(find.text('QR code & handle'), findsNothing);
    expect(find.text('Switch account (2)'), findsOneWidget);
  });

  test('switchAccount navigates sidebarSection back to Chats', () async {
    final ctrl = await _buildController(
      capabilities: ServerCapabilities(
        supportsPresence: true,
        supportsKeyBackup: true,
        supportsDevicesApi: true,
        probedAt: DateTime.now(),
      ),
    );
    addTearDown(ctrl.dispose);
    ctrl.setSidebarSection(AppSidebarSection.settings);
    expect(ctrl.sidebarSection, AppSidebarSection.settings);

    await ctrl.switchAccount('@alex.work:example.net');
    expect(ctrl.sidebarSection, AppSidebarSection.chats);
  });
}
