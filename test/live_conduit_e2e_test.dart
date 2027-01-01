import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/services/models.dart';
import 'package:brisk/services/moderation_account_service.dart';
import 'package:brisk/services/qr_contact_service.dart';
import 'package:brisk/services/server_capabilities_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';

import 'widget_test.dart' show FakeMatrixService;

Future<({int statusCode, Map<String, dynamic> json, String raw})> _httpJson(
  String method,
  String url, {
  String? token,
  Map<String, Object?>? body,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    req.headers.set('Accept', 'application/json');
    if (token != null) {
      req.headers.set('Authorization', 'Bearer $token');
    }
    if (body != null) {
      req.headers.set('Content-Type', 'application/json');
      req.add(utf8.encode(jsonEncode(body)));
    }
    final resp = await req.close();
    final raw = await resp.transform(utf8.decoder).join();
    Map<String, dynamic> decoded = {};
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) decoded = parsed;
    } catch (_) {}
    return (statusCode: resp.statusCode, json: decoded, raw: raw);
  } finally {
    client.close(force: true);
  }
}

Future<SessionInfo> _registerUser({
  required String baseUrl,
  required String username,
  required String password,
}) async {
  final url = '$baseUrl/_matrix/client/v3/register';
  final step1 = await _httpJson(
    'POST',
    url,
    body: {
      'username': username,
      'password': password,
      'inhibit_login': false,
    },
  );
  if (step1.statusCode == 200) {
    return SessionInfo(
      homeserverUrl: baseUrl,
      userId: step1.json['user_id'] as String,
      deviceId: step1.json['device_id'] as String,
      accessToken: step1.json['access_token'] as String,
      serverName: (step1.json['user_id'] as String).split(':').last,
    );
  }
  expect(step1.statusCode, 401, reason: 'Expected UIAA 401: ${step1.raw}');
  final session = step1.json['session'] as String?;
  final step2 = await _httpJson(
    'POST',
    url,
    body: {
      'username': username,
      'password': password,
      'inhibit_login': false,
      'auth': {
        'type': 'm.login.dummy',
        if (session != null) 'session': session,
      },
    },
  );
  expect(step2.statusCode, 200, reason: 'Register failed: ${step2.raw}');
  return SessionInfo(
    homeserverUrl: baseUrl,
    userId: step2.json['user_id'] as String,
    deviceId: step2.json['device_id'] as String,
    accessToken: step2.json['access_token'] as String,
    serverName: (step2.json['user_id'] as String).split(':').last,
  );
}

Uint8List _renderQrPng(String payload) {
  final qrCode = QrCode(
    payload: QrPayload.fromString(payload),
    errorCorrectLevel: QrErrorCorrectLevel.medium,
  );
  final qrImage = QrImage(qrCode);
  const scale = 6;
  const quiet = 4;
  final total = (qrImage.moduleCount + quiet * 2) * scale;
  final canvas = img.Image(width: total, height: total);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  for (var y = 0; y < qrImage.moduleCount; y++) {
    for (var x = 0; x < qrImage.moduleCount; x++) {
      if (qrImage.isDark(y, x)) {
        img.fillRect(
          canvas,
          x1: (x + quiet) * scale,
          y1: (y + quiet) * scale,
          x2: (x + quiet + 1) * scale - 1,
          y2: (y + quiet + 1) * scale - 1,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
  }
  return Uint8List.fromList(img.encodePng(canvas));
}

void main() {
  final liveUrl = Platform.environment['BRISK_LIVE_CONDUIT_URL']?.trim() ?? '';

  test(
    'Live two-client throwaway Conduit 0.10.12 E2E: QR DM, report message/user, and account deactivation',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final base = liveUrl.replaceAll(RegExp(r'/+$'), '');
      final suffix = DateTime.now().millisecondsSinceEpoch;

      // 1. Register two throwaway accounts: Alice (first user => Conduit admin) & Bob.
      final alice = await _registerUser(
        baseUrl: base,
        username: 'alice_e2e_$suffix',
        password: 'AliceThrowawayPass!$suffix',
      );
      final bobPassword = 'BobThrowawayPass!$suffix';
      final bob = await _registerUser(
        baseUrl: base,
        username: 'bob_e2e_$suffix',
        password: bobPassword,
      );

      // 2. Verify live Conduit 0.10.12 ServerCapabilities gating for reportUser.
      final caps = await ServerCapabilitiesService().probe(
        session: alice,
        matrixService: FakeMatrixService(),
      );
      expect(caps.matrixVersions, isNotEmpty);
      expect(caps.supportsReportMessage, isTrue);
      expect(
        caps.supportsReportUser,
        isFalse,
        reason: 'Conduit 0.10.12 advertises up to v1.11, not v1.13: ${caps.matrixVersions}',
      );

      // 3. QR Contact -> Scan (PNG round-trip) -> Create real DM room between Alice and Bob.
      final bobQrLink = QrContactService.buildMatrixToContactLink(bob.userId);
      expect(bobQrLink, 'https://matrix.to/#/${bob.userId}');
      expect(bobQrLink.contains(bob.accessToken), isFalse);

      final qrPng = _renderQrPng(bobQrLink);
      final decodedQr = QrContactService.decodeQrFromImageBytes(qrPng);
      expect(decodedQr, bobQrLink);
      final parsedQr = QrContactService.parsePayload(
        decodedQr!,
        currentUserId: alice.userId,
      );
      expect(parsedQr.isValid, isTrue);
      expect(parsedQr.userId, bob.userId);

      // Alice creates DM with scanned & confirmed Bob userId.
      final createRes = await _httpJson(
        'POST',
        '$base/_matrix/client/v3/createRoom',
        token: alice.accessToken,
        body: {
          'is_direct': true,
          'preset': 'trusted_private_chat',
          'invite': [parsedQr.userId],
        },
      );
      expect(createRes.statusCode, 200, reason: createRes.raw);
      final roomId = createRes.json['room_id'] as String;

      // Bob joins the DM room.
      final joinRes = await _httpJson(
        'POST',
        '$base/_matrix/client/v3/join/${Uri.encodeComponent(roomId)}',
        token: bob.accessToken,
        body: {},
      );
      expect(joinRes.statusCode, 200, reason: joinRes.raw);

      // Alice sends a message in the QR-created DM.
      final sendRes = await _httpJson(
        'PUT',
        '$base/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/send/m.room.message/txn_$suffix',
        token: alice.accessToken,
        body: {
          'msgtype': 'm.text',
          'body': 'Hello Bob from QR DM!',
        },
      );
      expect(sendRes.statusCode, 200, reason: sendRes.raw);
      final eventId = sendRes.json['event_id'] as String;

      // Bob verifies message arrival via /v3/sync.
      final bobSync = await _httpJson(
        'GET',
        '$base/_matrix/client/v3/sync?timeout=1000',
        token: bob.accessToken,
      );
      expect(bobSync.statusCode, 200);
      expect(bobSync.raw, contains('Hello Bob from QR DM!'));

      // 4. Report message (with >250 char input to verify Conduit 250-char normalization!)
      //    and verify Report user returns unsupportedByServer == true on Conduit 0.10.12.
      final moderation = ModerationAccountService();
      final overlongReason = 'Spam test ' + List.filled(280, 'x').join();
      await moderation.reportMessage(
        session: bob,
        roomId: roomId,
        eventId: eventId,
        reason: overlongReason,
      );

      // Confirm Alice (Conduit admin) received the report notice in #admins room!
      final aliceSyncAfterReport = await _httpJson(
        'GET',
        '$base/_matrix/client/v3/sync?timeout=1000',
        token: alice.accessToken,
      );
      expect(aliceSyncAfterReport.statusCode, 200);
      expect(
        aliceSyncAfterReport.raw,
        contains(eventId),
        reason: 'Conduit #admins room should receive reported event ID $eventId',
      );

      // Report user must fail with unsupportedByServer == true on Conduit 0.10.12.
      await expectLater(
        () => moderation.reportUser(
          session: bob,
          userId: alice.userId,
          reason: 'Testing unsupported user report on Conduit',
        ),
        throwsA(
          isA<ModerationAccountException>()
              .having((e) => e.unsupportedByServer, 'unsupportedByServer', true),
        ),
      );

      // 5. Deactivate Bob's throwaway account via 2-step UIAA password flow.
      // Wrong password must fail cleanly and keep Bob's session alive.
      await expectLater(
        () => moderation.deactivateAccount(
          session: bob,
          password: 'DefinitelyWrongPassword!',
          erase: false,
        ),
        throwsA(
          isA<ModerationAccountException>()
              .having((e) => e.wrongPassword, 'wrongPassword', true),
        ),
      );
      final whoamiBefore = await _httpJson(
        'GET',
        '$base/_matrix/client/v3/account/whoami',
        token: bob.accessToken,
      );
      expect(whoamiBefore.statusCode, 200);

      // Correct password permanently deactivates Bob.
      final deactivateRes = await moderation.deactivateAccount(
        session: bob,
        password: bobPassword,
        erase: false,
      );
      expect(deactivateRes.idServerUnbindResult, isNotNull);

      // Token must be immediately revoked (401).
      final whoamiAfter = await _httpJson(
        'GET',
        '$base/_matrix/client/v3/account/whoami',
        token: bob.accessToken,
      );
      expect(whoamiAfter.statusCode, 401, reason: whoamiAfter.raw);

      // Fresh password login as deactivated Bob must be rejected (403).
      final relogin = await _httpJson(
        'POST',
        '$base/_matrix/client/v3/login',
        body: {
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': bob.userId},
          'password': bobPassword,
        },
      );
      expect(relogin.statusCode, 403, reason: relogin.raw);

      // Alice verifies Bob left the DM room upon deactivation.
      final membersAfter = await _httpJson(
        'GET',
        '$base/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/joined_members',
        token: alice.accessToken,
      );
      expect(membersAfter.statusCode, 200);
      final joinedMap = (membersAfter.json['joined'] as Map?) ?? {};
      expect(joinedMap.containsKey(bob.userId), isFalse);
      expect(joinedMap.containsKey(alice.userId), isTrue);

      // ignore: avoid_print
      print(
        'LIVE_CONDUIT_E2E_PASSED: versions=${caps.matrixVersions} '
        'qrDmRoom=$roomId reportedEvent=$eventId deactivatedUser=${bob.userId}',
      );
    },
    skip: liveUrl.isEmpty
        ? 'Set BRISK_LIVE_CONDUIT_URL to run against a throwaway local Conduit server'
        : false,
  );
}
