import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brisk/core/app_version.dart';
import 'package:brisk/services/app_update_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

AppUpdateInfo _sampleUpdate({
  String version = '1.4.0',
  String assetName = 'Brisk-macOS-arm64-v1.4.0.dmg',
  String downloadUrl =
      'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-macOS-arm64-v1.4.0.dmg',
  int sizeBytes = 1024,
  bool includeChecksum = true,
  String checksumUrl =
      'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-macOS-arm64-v1.4.0.dmg.sha256',
}) {
  return AppUpdateInfo(
    version: version,
    tagName: 'v$version',
    releaseNotes: 'Bug fixes and improvements.',
    htmlUrl: 'https://github.com/Mirhajian/brisk/releases/tag/v$version',
    publishedAt: DateTime.utc(2026, 12, 28),
    asset: UpdateAsset(
      name: assetName,
      downloadUrl: downloadUrl,
      sizeBytes: sizeBytes,
    ),
    checksumAsset: includeChecksum
        ? UpdateAsset(
            name: '$assetName.sha256',
            downloadUrl: checksumUrl,
            sizeBytes: 96,
          )
        : null,
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('brisk_update_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('version constants & semver comparison', () {
    test('constants match expected release identity', () {
      expect(kBriskAppVersion, '1.3.1+6');
      expect(kBriskAppVersionName, '1.3.1');
      expect(kBriskGithubRepo, 'Mirhajian/brisk');
    });

    test('normalizes version names cleanly', () {
      expect(AppUpdateService.normalizeVersionName('v1.3.1+6'), '1.3.1');
      expect(AppUpdateService.normalizeVersionName('V2.0.0'), '2.0.0');
      expect(AppUpdateService.normalizeVersionName('1.3.1'), '1.3.1');
    });

    test('compares semver versions accurately', () {
      expect(AppUpdateService.isNewerVersion('v1.3.2', '1.3.1+6'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.4.0', '1.3.1+6'), isTrue);
      expect(AppUpdateService.isNewerVersion('2.0.0', '1.3.1+6'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.3.1', '1.3.1+6'), isFalse);
      expect(AppUpdateService.isNewerVersion('v1.3.0', '1.3.1+6'), isFalse);
      expect(AppUpdateService.isNewerVersion('v1.2.9', '1.3.1+6'), isFalse);
      expect(
        AppUpdateService.isNewerVersion('v1.4.0-beta.1', '1.3.1+6'),
        isFalse,
      );
      expect(AppUpdateService.isNewerVersion('invalid', '1.3.1+6'), isFalse);
    });
  });

  group('asset selection & release JSON parsing', () {
    final fullAssetsJson = <Map<String, dynamic>>[
      {
        'name': 'Brisk-macOS-arm64-v1.4.0.dmg',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-macOS-arm64-v1.4.0.dmg',
        'size': 50000000,
      },
      {
        'name': 'Brisk-macOS-arm64-v1.4.0.dmg.sha256',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-macOS-arm64-v1.4.0.dmg.sha256',
        'size': 100,
      },
      {
        'name': 'Brisk-Windows-x64-Setup-v1.4.0.exe',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-Windows-x64-Setup-v1.4.0.exe',
        'size': 45000000,
      },
      {
        'name': 'Brisk-Windows-x64-Setup-v1.4.0.exe.sha256',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-Windows-x64-Setup-v1.4.0.exe.sha256',
        'size': 104,
      },
      {
        'name': 'Brisk-Android-arm64-v1.4.0.apk',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-Android-arm64-v1.4.0.apk',
        'size': 35000000,
      },
      {
        'name': 'Brisk-Android-arm64-v1.4.0.apk.sha256',
        'browser_download_url':
            'https://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-Android-arm64-v1.4.0.apk.sha256',
        'size': 98,
      },
      {
        'name': 'Brisk-Linux-x64-v1.4.0.AppImage',
        'browser_download_url': 'http://insecure.example.com/file.AppImage',
        'size': 40000000,
      },
    ];

    Map<String, dynamic> makeRelease({
      bool prerelease = false,
      bool draft = false,
      String tag = 'v1.4.0',
      List<Map<String, dynamic>>? assets,
    }) {
      return {
        'tag_name': tag,
        'body': 'Release notes',
        'html_url': 'https://github.com/Mirhajian/brisk/releases/tag/$tag',
        'published_at': '2026-12-28T12:00:00Z',
        'prerelease': prerelease,
        'draft': draft,
        'assets': assets ?? fullAssetsJson,
      };
    }

    test('selects macOS DMG and matching sha256', () {
      final info = AppUpdateService.parseReleaseJson(
        makeRelease(),
        UpdatePlatform.macos,
      );
      expect(info, isNotNull);
      expect(info!.version, '1.4.0');
      expect(info.asset.name, 'Brisk-macOS-arm64-v1.4.0.dmg');
      expect(
        info.checksumAsset?.name,
        'Brisk-macOS-arm64-v1.4.0.dmg.sha256',
      );
    });

    test('selects Windows EXE and matching sha256', () {
      final info = AppUpdateService.parseReleaseJson(
        makeRelease(),
        UpdatePlatform.windows,
      );
      expect(info, isNotNull);
      expect(info!.asset.name, 'Brisk-Windows-x64-Setup-v1.4.0.exe');
      expect(
        info.checksumAsset?.name,
        'Brisk-Windows-x64-Setup-v1.4.0.exe.sha256',
      );
    });

    test('selects Android APK and matching sha256', () {
      final info = AppUpdateService.parseReleaseJson(
        makeRelease(),
        UpdatePlatform.android,
      );
      expect(info, isNotNull);
      expect(info!.asset.name, 'Brisk-Android-arm64-v1.4.0.apk');
      expect(
        info.checksumAsset?.name,
        'Brisk-Android-arm64-v1.4.0.apk.sha256',
      );
    });

    test('returns null for unsupported platform, drafts, and prereleases', () {
      expect(
        AppUpdateService.parseReleaseJson(
          makeRelease(),
          UpdatePlatform.unsupported,
        ),
        isNull,
      );
      expect(
        AppUpdateService.parseReleaseJson(
          makeRelease(draft: true),
          UpdatePlatform.macos,
        ),
        isNull,
      );
      expect(
        AppUpdateService.parseReleaseJson(
          makeRelease(prerelease: true),
          UpdatePlatform.macos,
        ),
        isNull,
      );
      expect(
        AppUpdateService.parseReleaseJson(
          makeRelease(tag: 'v1.4.0-rc.1'),
          UpdatePlatform.macos,
        ),
        isNull,
      );
    });

    test('drops non-HTTPS asset URLs', () {
      final info = AppUpdateService.parseReleaseJson(
        makeRelease(
          assets: [
            {
              'name': 'Brisk-macOS-arm64-v1.4.0.dmg',
              'browser_download_url':
                  'http://github.com/Mirhajian/brisk/releases/download/v1.4.0/Brisk-macOS-arm64-v1.4.0.dmg',
              'size': 100,
            },
          ],
        ),
        UpdatePlatform.macos,
      );
      expect(info, isNull);
    });

    test('parses SHA-256 token cleanly', () {
      final hash = _sha256Hex(utf8.encode('hello brisk'));
      expect(
        AppUpdateService.parseSha256FromText('$hash  Brisk.dmg\n'),
        hash,
      );
      expect(
        AppUpdateService.parseSha256FromText(hash.toUpperCase()),
        hash,
      );
      expect(AppUpdateService.parseSha256FromText('not-a-hash file'), isNull);
      expect(AppUpdateService.parseSha256FromText(''), isNull);
      expect(AppUpdateService.parseSha256FromText(null), isNull);
    });
  });

  group('download & mandatory SHA-256 verification', () {
    test('checksum match transitions to readyToInstall', () async {
      final payload = utf8.encode('valid-binary-content-123456');
      final expectedHash = _sha256Hex(payload);
      final update = _sampleUpdate(sizeBytes: payload.length);
      final progressValues = <double>[];

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          onProgress(payload.length ~/ 2, payload.length);
          await File(destPath).writeAsBytes(payload);
          onProgress(payload.length, payload.length);
          return destPath;
        },
        checksumFetcher: (asset) async =>
            '${expectedHash.toUpperCase()}  ${update.asset.name}\n',
      );
      service.addListener(() {
        if (service.status == UpdateStatus.downloading) {
          progressValues.add(service.downloadProgress);
        }
      });

      await service.checkForUpdates(manual: true);
      expect(service.status, UpdateStatus.available);
      expect(service.showBanner, isTrue);

      await service.downloadUpdate();
      expect(service.status, UpdateStatus.readyToInstall);
      expect(service.checksumVerified, isTrue);
      expect(service.downloadProgress, 1.0);
      expect(service.downloadedFilePath, isNotNull);
      expect(File(service.downloadedFilePath!).existsSync(), isTrue);
      expect(service.errorMessage, isNull);
      expect(progressValues, isNotEmpty);

      service.dispose();
    });

    test('checksum mismatch deletes downloaded file and sets error', () async {
      final payload = utf8.encode('tampered-binary-content');
      final wrongHash = _sha256Hex(utf8.encode('expected-original-content'));
      final update = _sampleUpdate(sizeBytes: payload.length);
      String? writtenPath;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          writtenPath = destPath;
          await File(destPath).writeAsBytes(payload);
          return destPath;
        },
        checksumFetcher: (asset) async => '$wrongHash  ${update.asset.name}',
      );

      await service.checkForUpdates(manual: true);
      await service.downloadUpdate();

      expect(service.status, UpdateStatus.error);
      expect(service.checksumVerified, isFalse);
      expect(service.downloadedFilePath, isNull);
      expect(service.errorMessage, contains('SHA-256'));
      expect(writtenPath, isNotNull);
      expect(File(writtenPath!).existsSync(), isFalse);

      service.dispose();
    });

    test('missing checksum asset refuses update with error', () async {
      final update = _sampleUpdate(includeChecksum: false);
      var downloaderCalled = false;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          downloaderCalled = true;
          return destPath;
        },
      );

      await service.checkForUpdates(manual: true);
      await service.downloadUpdate();

      expect(downloaderCalled, isFalse);
      expect(service.status, UpdateStatus.error);
      expect(service.checksumVerified, isFalse);
      expect(service.errorMessage, contains('SHA-256'));

      service.dispose();
    });

    test('cancelDownload aborts download, cleans up file, resets to available',
        () async {
      final update = _sampleUpdate(sizeBytes: 1000);
      final completer = Completer<String>();
      String? writtenPath;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          writtenPath = destPath;
          await File(destPath).writeAsBytes([1, 2, 3, 4]);
          onProgress(4, 1000);
          return completer.future;
        },
        checksumFetcher: (asset) async => _sha256Hex([1, 2, 3, 4]),
      );

      await service.checkForUpdates(manual: true);
      final downloadFuture = service.downloadUpdate();
      await Future<void>.delayed(Duration.zero);

      expect(service.status, UpdateStatus.downloading);
      service.cancelDownload();

      expect(service.status, UpdateStatus.available);
      expect(service.downloadProgress, 0.0);
      expect(service.receivedBytes, 0);

      completer.complete(writtenPath!);
      await downloadFuture;

      expect(service.status, UpdateStatus.available);
      expect(service.checksumVerified, isFalse);
      expect(File(writtenPath!).existsSync(), isFalse);

      service.dispose();
    });
  });

  group('banner, skip version, auto-download, offline error', () {
    test('skipAvailableVersion hides banner and suppresses background checks',
        () async {
      final update = _sampleUpdate(version: '1.4.0');
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
      );

      await service.initialize();
      await service.checkForUpdates(manual: true);
      expect(service.showBanner, isTrue);

      await service.skipAvailableVersion();
      expect(service.skippedVersion, '1.4.0');
      expect(service.showBanner, isFalse);

      // Simulate restart with persisted SharedPreferences.
      final service2 = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
      );
      await service2.initialize();
      expect(service2.skippedVersion, '1.4.0');

      await service2.checkForUpdates(manual: false);
      expect(service2.status, UpdateStatus.upToDate);
      expect(service2.showBanner, isFalse);

      // Manual check surfaces skipped version again.
      await service2.checkForUpdates(manual: true);
      expect(service2.status, UpdateStatus.available);
      expect(service2.showBanner, isTrue);
      expect(service2.skippedVersion, isNull);

      service.dispose();
      service2.dispose();
    });

    test('dismissBanner hides banner without skipping version', () async {
      final update = _sampleUpdate(version: '1.5.0');
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
      );

      await service.checkForUpdates(manual: true);
      expect(service.hasActionableUpdate, isTrue);
      expect(service.showBanner, isTrue);

      service.dismissBanner();
      expect(service.bannerDismissed, isTrue);
      expect(service.hasActionableUpdate, isTrue);
      expect(service.showBanner, isFalse);
      expect(service.skippedVersion, isNull);

      service.dispose();
    });

    test('autoDownloadEnabled downloads and verifies automatically', () async {
      final payload = utf8.encode('auto-downloaded-update');
      final hash = _sha256Hex(payload);
      final update = _sampleUpdate(sizeBytes: payload.length);

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.windows,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          await File(destPath).writeAsBytes(payload);
          return destPath;
        },
        checksumFetcher: (asset) async => hash,
      );

      await service.setAutoDownloadEnabled(true);
      await service.checkForUpdates(manual: false);

      expect(service.status, UpdateStatus.readyToInstall);
      expect(service.checksumVerified, isTrue);
      expect(service.autoDownloadEnabled, isTrue);

      service.dispose();
    });

    test('offline error transitions to error with user-friendly message',
        () async {
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async =>
            throw const SocketException('Network unreachable'),
      );

      await service.checkForUpdates(manual: true);
      expect(service.status, UpdateStatus.error);
      expect(service.errorMessage, contains('GitHub'));
      expect(service.lastCheckedAt, isNull);

      service.dispose();
    });
  });

  group('restartAndInstall', () {
    test('macOS invokes installer launcher and exits app', () async {
      final payload = utf8.encode('macos-dmg');
      final hash = _sha256Hex(payload);
      final update = _sampleUpdate(sizeBytes: payload.length);
      String? launchedPath;
      UpdatePlatform? launchedPlatform;
      var exited = false;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          await File(destPath).writeAsBytes(payload);
          return destPath;
        },
        checksumFetcher: (asset) async => hash,
        installerLauncher: (filePath, platform) async {
          launchedPath = filePath;
          launchedPlatform = platform;
          return true;
        },
        exitAppCallback: () async {
          exited = true;
        },
      );

      await service.checkForUpdates(manual: true);
      await service.downloadUpdate();
      final ok = await service.restartAndInstall();

      expect(ok, isTrue);
      expect(launchedPath, service.downloadedFilePath);
      expect(launchedPlatform, UpdatePlatform.macos);
      expect(exited, isTrue);

      service.dispose();
    });

    test('Android invokes installer launcher and does NOT exit app', () async {
      final payload = utf8.encode('android-apk');
      final hash = _sha256Hex(payload);
      final update = _sampleUpdate(
        assetName: 'Brisk-Android-arm64-v1.4.0.apk',
        sizeBytes: payload.length,
      );
      var launched = false;
      var exited = false;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.android,
        releaseFetcher: () async => update,
        updatesDirResolver: () async => tempDir.path,
        fileDownloader: (asset, destPath, onProgress, isCancelled) async {
          await File(destPath).writeAsBytes(payload);
          return destPath;
        },
        checksumFetcher: (asset) async => hash,
        installerLauncher: (filePath, platform) async {
          launched = platform == UpdatePlatform.android;
          return true;
        },
        exitAppCallback: () async {
          exited = true;
        },
      );

      await service.checkForUpdates(manual: true);
      await service.downloadUpdate();
      final ok = await service.restartAndInstall();

      expect(ok, isTrue);
      expect(launched, isTrue);
      expect(exited, isFalse);
      expect(service.status, UpdateStatus.readyToInstall);

      service.dispose();
    });

    test('refuses to install when checksum was not verified', () async {
      final fakeFile = File('${tempDir.path}/fake.dmg');
      await fakeFile.writeAsBytes([1, 2, 3]);
      var launched = false;

      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        installerLauncher: (filePath, platform) async {
          launched = true;
          return true;
        },
      );
      service.setTestState(
        status: UpdateStatus.readyToInstall,
        availableUpdate: _sampleUpdate(),
        downloadedFilePath: fakeFile.path,
        checksumVerified: false,
      );

      final ok = await service.restartAndInstall();
      expect(ok, isFalse);
      expect(launched, isFalse);
      expect(service.status, UpdateStatus.error);

      service.dispose();
    });

    test('async completion after dispose does not throw', () async {
      final completer = Completer<AppUpdateInfo?>();
      final service = AppUpdateService(
        platformOverride: UpdatePlatform.macos,
        releaseFetcher: () => completer.future,
      );

      final checkFuture = service.checkForUpdates(manual: true);
      service.dispose();
      completer.complete(_sampleUpdate());

      await expectLater(checkFuture, completes);
    });
  });
}
