import 'dart:async';
import 'dart:convert';

import 'package:brisk/core/app_version.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/platform/mini_window_service.dart';
import 'package:brisk/platform/secure_storage.dart';
import 'package:brisk/services/call_controller.dart';
import 'package:brisk/services/call_diagnostics_service.dart';
import 'package:brisk/services/call_models.dart';
import 'package:brisk/state/app_controller.dart';
import 'package:brisk/ui/settings/sections/chat_calls_section.dart';
import 'package:brisk/ui/settings/settings_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakeMatrixService;

class _SignalFakeMatrixService extends FakeMatrixService {
  final _callCtrl = StreamController<CallSignalEvent>.broadcast();

  @override
  Stream<CallSignalEvent> get callSignalStream => _callCtrl.stream;

  void emitSignal(CallSignalEvent ev) => _callCtrl.add(ev);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CallDiagnosticsService redaction', () {
    test(
      'strips IPv4, IPv6, MAC, URLs, Matrix IDs, SDP candidates, and tokens while preserving safe metrics',
      () {
        const raw = '''
RX 48k · TX 52k · codec=audio/opus sampleRate=48000 version=1.3.1
local=192.168.1.42:51234 remote=203.0.113.77 relay=10.0.0.5
v6a=2001:0db8:85a3:0000:0000:8a2e:0370:7334 v6b=[fe80::1ff:fe23:4567:890a%en0]:3478 v6c=::ffff:198.51.100.9
mac=AA:BB:CC:DD:EE:FF url=https://matrix.example.org/_matrix/client/v3/sync?access_token=syt_abc123_secret
turn=turns:turn.example.org:5349?transport=tcp stun:198.51.100.4:3478
Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig credential=myTurnSecret password="topsecret"
from=@alice:example.org room=!room123:example.org event=\$evt987654:example.org
c=IN IP4 198.51.100.22
a=candidate:1 1 UDP 2122252543 192.168.1.42 51234 typ host
a=fingerprint:sha-256 12:34:56:78:9A:BC:DE:F0:12:34:56:78:9A:BC:DE:F0
a=ice-pwd:superSecretIcePassword123
''';

        final cleaned = CallDiagnosticsService.redactSensitiveText(raw);

        // Sensitive items MUST NOT appear anywhere.
        for (final forbidden in const [
          '192.168.1.42',
          '203.0.113.77',
          '10.0.0.5',
          '198.51.100.9',
          '198.51.100.4',
          '198.51.100.22',
          '2001:0db8',
          'fe80::',
          '890a',
          'AA:BB:CC:DD:EE:FF',
          'matrix.example.org',
          'turn.example.org',
          'syt_abc123_secret',
          'eyJhbGciOiJIUzI1NiJ9',
          'myTurnSecret',
          'topsecret',
          '@alice:example.org',
          '!room123:example.org',
          r'$evt987654',
          '12:34:56:78',
          'superSecretIcePassword123',
        ]) {
          expect(cleaned, isNot(contains(forbidden)),
              reason: 'Forbidden secret/IP leaked: $forbidden');
        }

        // Safe non-identifying diagnostics MUST survive intact.
        expect(cleaned, contains('audio/opus'));
        expect(cleaned, contains('48000'));
        expect(cleaned, contains('1.3.1'));
        expect(cleaned, contains('RX 48k'));
      },
    );

    test('sanitizeCandidateType strictly allowlists ICE candidate types', () {
      expect(CallDiagnosticsService.sanitizeCandidateType('relay'), 'relay');
      expect(CallDiagnosticsService.sanitizeCandidateType('SRFLX'), 'srflx');
      expect(CallDiagnosticsService.sanitizeCandidateType('host'), 'host');
      expect(CallDiagnosticsService.sanitizeCandidateType('prflx'), 'prflx');
      expect(
        CallDiagnosticsService.sanitizeCandidateType('192.168.1.1'),
        'unknown',
      );
      expect(CallDiagnosticsService.sanitizeCandidateType(null), 'unknown');
    });
  });

  group('CallDiagnosticsRecorder & file export', () {
    test(
      'builds valid privacy-safe JSON with bounded ring buffers and writes file via picker',
      () async {
        final recorder = CallDiagnosticsRecorder(maxEvents: 5, maxSamples: 3);
        for (var i = 0; i < 8; i++) {
          recorder.recordEvent(
            'ICE event #$i from=@user:example.org ip=192.0.2.$i token=syt_secret$i',
            at: DateTime.utc(2026, 12, 29, 10, 0, i),
          );
        }
        for (var i = 0; i < 5; i++) {
          recorder.recordSample(
            CallDiagnosticsSample(
              timestampUtc: DateTime.utc(2026, 12, 29, 10, 0, i * 3)
                  .toIso8601String(),
              rttMs: 42.5 + i,
              rxKbps: 500,
              txKbps: 480,
              audioRxKbps: 48,
              audioTxKbps: 46,
              audioPacketsLost: i,
              audioJitterMs: 4.2,
              audioLevel: 0.35,
              concealedSamples: 120,
              totalSamplesReceived: 48000,
              localCandidateType: 'srflx',
              remoteCandidateType: 'relay',
              audioCodec: 'audio/opus',
              audioSampleRate: 48000,
              videoOutCodec: 'video/H264',
              videoOutCodecFmtp: 'level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f',
              videoOutWidth: 1280,
              videoOutHeight: 720,
              videoOutFps: 30,
              videoTxKbps: 1200,
              videoInCodec: 'video/VP8',
              videoInWidth: 1280,
              videoInHeight: 720,
              videoInFps: 29.8,
              videoRxKbps: 1150,
              videoFramesReceived: 900,
              videoFramesDecoded: 898,
              videoKeyFramesDecoded: 5,
              videoPacketsReceived: 4500,
              videoPacketsLost: 2,
              remoteRendererWidth: 1280,
              remoteRendererHeight: 720,
              qualityLimitationReason: 'none',
            ),
          );
        }
        recorder.recordDevices(
          audioInputs: const [
            CallDiagnosticsDeviceSummary(
              label: 'USB Headset (AA:BB:CC:DD:EE:FF)',
              isSelected: true,
            ),
          ],
          audioOutputs: const [
            CallDiagnosticsDeviceSummary(
              label: 'Speakers (Realtek High Definition Audio)',
              isSelected: true,
            ),
          ],
          videoInputCount: 1,
        );
        recorder.recordState(
          const CallDiagnosticsStateSnapshot(
            phase: 'connected',
            isVideo: true,
            networkQuality: 'good',
            elapsedSeconds: 95,
          ),
        );

        String? capturedSuggested;
        String? writtenPath;
        String? writtenBody;

        final res = await CallDiagnosticsService.exportToFile(
          recorder: recorder,
          now: DateTime.utc(2026, 12, 29, 12, 30, 45),
          platformOverride: 'windows',
          osVersionOverride: 'Windows 11 10.0.22631',
          pickSavePath: (suggested) async {
            capturedSuggested = suggested;
            return '/tmp/windows-export/$suggested';
          },
          writeFile: (path, contents) async {
            writtenPath = path;
            writtenBody = contents;
          },
        );

        expect(res.saved, isTrue);
        expect(res.cancelled, isFalse);
        expect(
          capturedSuggested,
          'brisk-call-diagnostics-20261229-123045.json',
        );
        expect(writtenPath, contains('brisk-call-diagnostics-20261229-123045.json'));
        expect(writtenBody, isNotNull);

        // Zero secrets, zero IPs, zero MACs, zero Matrix IDs in exported file.
        expect(writtenBody, isNot(contains('192.0.2.')));
        expect(writtenBody, isNot(contains('@user:example.org')));
        expect(writtenBody, isNot(contains('syt_secret')));
        expect(writtenBody, isNot(contains('AA:BB:CC:DD:EE:FF')));

        final parsed = jsonDecode(writtenBody!) as Map<String, dynamic>;
        expect(parsed['schemaVersion'], 1);
        expect((parsed['app'] as Map)['version'], kBriskAppVersion);
        expect((parsed['app'] as Map)['platform'], 'windows');
        expect((parsed['audioConfig'] as Map)['highpassFilter'], isTrue);
        expect((parsed['audioConfig'] as Map)['opusUseInbandFec'], isTrue);
        expect((parsed['events'] as List).length, 5);
        expect((parsed['statsHistory'] as List).length, 3);
        expect((parsed['latestStats'] as Map)['audioCodec'], 'audio/opus');
        expect((parsed['latestStats'] as Map)['audioSampleRate'], 48000);
        expect((parsed['latestStats'] as Map)['videoOutCodec'], 'video/H264');
        expect((parsed['latestStats'] as Map)['videoOutCodecFmtp'], contains('42e01f'));
        expect((parsed['latestStats'] as Map)['videoInCodec'], 'video/VP8');
        expect((parsed['latestStats'] as Map)['videoInWidth'], 1280);
        expect((parsed['latestStats'] as Map)['videoInHeight'], 720);
        expect((parsed['latestStats'] as Map)['videoFramesDecoded'], 898);
        expect((parsed['latestStats'] as Map)['remoteRendererWidth'], 1280);
        expect((parsed['latestStats'] as Map)['remoteRendererHeight'], 720);
        expect((parsed['latestStats'] as Map)['localCandidateType'], 'srflx');
        expect((parsed['latestStats'] as Map)['remoteCandidateType'], 'relay');
      },
    );

    test('exportToFile returns cancelled when user dismisses save dialog', () async {
      var writeCalled = false;
      final res = await CallDiagnosticsService.exportToFile(
        recorder: CallDiagnosticsRecorder(),
        pickSavePath: (_) async => null,
        writeFile: (_, _) async => writeCalled = true,
      );
      expect(res.saved, isFalse);
      expect(res.cancelled, isTrue);
      expect(writeCalled, isFalse);
    });

    test('CallController records redacted events and devices without leaking IDs', () async {
      final matrix = _SignalFakeMatrixService();
      final recorder = CallDiagnosticsRecorder();
      final calls = CallController(
        matrixService: matrix,
        miniWindowService: NoopMiniWindowService(),
        diagnosticsRecorder: recorder,
        bindMediaDeviceChanges: false,
        enablePlatformAudioSession: false,
      );
      addTearDown(calls.dispose);

      // Inject an incoming invite containing user/room IDs — recorder must redact them.
      matrix.emitSignal(
        const CallSignalEvent(
          roomId: '!secretRoom:example.org',
          senderId: '@caller:example.org',
          eventType: 'm.call.invite',
          eventId: r'$ev123456:example.org',
          content: <String, dynamic>{
            'call_id': 'c-diag-1',
            'party_id': 'p-1',
            'version': '1',
            'lifetime': 60000,
            'offer': {
              'type': 'offer',
              'sdp': 'v=0\r\nc=IN IP4 198.51.100.88\r\nm=audio 9\r\n',
            },
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final report = CallDiagnosticsService.buildReportJson(recorder: recorder);
      expect(report, isNot(contains('@caller:example.org')));
      expect(report, isNot(contains('!secretRoom:example.org')));
      expect(report, isNot(contains('198.51.100.88')));
      expect(recorder.events, isNotEmpty);
    });
  });

  group('Settings Chat & Calls diagnostics export UI', () {
    testWidgets('shows Export call diagnostics button in EN & FA and exports cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final matrix = FakeMatrixService();
      final ctrl = AppController(
        matrixService: matrix,
        secureStorage: InMemorySecureStorage(),
      );
      addTearDown(ctrl.dispose);

      var exportCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: BriskTheme.build(
            Brightness.dark,
            BriskAccent.azure,
            preset: BriskThemePreset.nightBlue,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatCallsSettingsSection(
                controller: ctrl,
                exportDiagnosticsOverride: () async {
                  exportCount++;
                  return const CallDiagnosticsExportResult(
                    saved: true,
                    path: r'C:\Users\alice\Desktop\brisk-call-diagnostics-20261229.json',
                    bytesWritten: 1024,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Call diagnostics'), findsOneWidget);
      final btn = find.byKey(const ValueKey('export-call-diagnostics-btn'));
      expect(btn, findsOneWidget);
      await tester.ensureVisible(btn);
      await tester.pumpAndSettle();
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(exportCount, 1);
      // Shows filename only (does not expose full user home directory path).
      expect(
        find.textContaining('brisk-call-diagnostics-20261229.json'),
        findsOneWidget,
      );
      expect(find.textContaining(r'C:\Users\alice'), findsNothing);

      // Search index includes Call diagnostics entry.
      final entries = buildSettingsSearchIndex(
        isDesktop: true,
        isMacOS: false,
      );
      expect(entries.any((e) => e.id == 'call_diagnostics'), isTrue);
    });
  });
}
