import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_version.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  installing,
  error,
}

enum UpdatePlatform { macos, windows, android, unsupported }

class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
}

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.htmlUrl,
    required this.publishedAt,
    required this.asset,
    required this.checksumAsset,
  });

  final String version;
  final String tagName;
  final String releaseNotes;
  final String htmlUrl;
  final DateTime? publishedAt;
  final UpdateAsset asset;
  final UpdateAsset? checksumAsset;
}

class _ParsedSemver implements Comparable<_ParsedSemver> {
  const _ParsedSemver({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease = const <String>[],
  });

  static final RegExp _numericIdentPattern = RegExp(r'^\d+$');

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  bool get isPrerelease => prerelease.isNotEmpty;

  @override
  int compareTo(_ParsedSemver other) {
    final majorCmp = major.compareTo(other.major);
    if (majorCmp != 0) return majorCmp;
    final minorCmp = minor.compareTo(other.minor);
    if (minorCmp != 0) return minorCmp;
    final patchCmp = patch.compareTo(other.patch);
    if (patchCmp != 0) return patchCmp;

    // SemVer 2.0.0 §11.3: a normal version has higher precedence than a
    // pre-release version with the same major.minor.patch.
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;

    // SemVer 2.0.0 §11.4: compare dot-separated pre-release identifiers from
    // left to right until a difference is found.
    final minLen = prerelease.length < other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
    for (var i = 0; i < minLen; i++) {
      final segA = prerelease[i];
      final segB = other.prerelease[i];
      if (segA == segB) continue;

      final aIsNum = _numericIdentPattern.hasMatch(segA);
      final bIsNum = _numericIdentPattern.hasMatch(segB);
      if (aIsNum && bIsNum) {
        final cmp = BigInt.parse(segA).compareTo(BigInt.parse(segB));
        if (cmp != 0) return cmp;
      } else if (aIsNum != bIsNum) {
        // Numeric identifiers always have lower precedence than non-numeric.
        return aIsNum ? -1 : 1;
      } else {
        final cmp = segA.compareTo(segB);
        if (cmp != 0) return cmp;
      }
    }

    // Larger set of pre-release fields has higher precedence if all preceding
    // identifiers are equal.
    return prerelease.length.compareTo(other.prerelease.length);
  }
}

class _UpdateException implements Exception {
  const _UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Cross-platform GitHub Releases auto-update service with mandatory SHA-256
/// verification before installation.
class AppUpdateService extends ChangeNotifier {
  AppUpdateService({
    this._currentVersion = kBriskAppVersion,
    this._githubRepo = kBriskGithubRepo,
    UpdatePlatform? platformOverride,
    this._releaseFetcher,
    this._fileDownloader,
    this._checksumFetcher,
    this._installerLauncher,
    this._updatesDirResolver,
    this._exitAppCallback,
  }) : _platform = platformOverride ?? _detectPlatform();

  static const String _kPrefAutoCheck = 'brisk.update.auto_check_enabled';
  static const String _kPrefAutoDownload = 'brisk.update.auto_download_enabled';
  static const String _kPrefSkippedVersion = 'brisk.update.skipped_version';
  static const String _kPrefLastCheckedAt = 'brisk.update.last_checked_at';

  static const Duration _checkInterval = Duration(hours: 6);
  static const Duration _requestTimeout = Duration(seconds: 15);
  static const int _maxRedirects = 5;
  static const int _maxChecksumBytes = 16 * 1024;
  static const MethodChannel _nativeChannel =
      MethodChannel('io.github.mirhajian.brisk/native');

  static final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _semverPattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  final String _currentVersion;
  final String _githubRepo;
  final UpdatePlatform _platform;
  final Future<AppUpdateInfo?> Function()? _releaseFetcher;
  final Future<String> Function(
    UpdateAsset asset,
    String destPath,
    void Function(int received, int total) onProgress,
    bool Function() isCancelled,
  )? _fileDownloader;
  final Future<String?> Function(UpdateAsset asset)? _checksumFetcher;
  final Future<bool> Function(String filePath, UpdatePlatform platform)?
      _installerLauncher;
  final Future<String> Function()? _updatesDirResolver;
  final Future<void> Function()? _exitAppCallback;

  UpdateStatus _status = UpdateStatus.idle;
  AppUpdateInfo? _availableUpdate;
  double _downloadProgress = 0.0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _errorMessage;
  String? _downloadedFilePath;
  bool _checksumVerified = false;
  bool _autoCheckEnabled = true;
  bool _autoDownloadEnabled = false;
  String? _skippedVersion;
  DateTime? _lastCheckedAt;
  bool _bannerDismissed = false;

  bool _cancelRequested = false;
  bool _disposed = false;
  bool _initialized = false;
  Timer? _periodicTimer;
  HttpClient? _activeHttpClient;

  UpdateStatus get status => _status;
  AppUpdateInfo? get availableUpdate => _availableUpdate;
  double get downloadProgress => _downloadProgress;
  int get receivedBytes => _receivedBytes;
  int get totalBytes => _totalBytes;
  String? get errorMessage => _errorMessage;
  String? get downloadedFilePath => _downloadedFilePath;
  bool get checksumVerified => _checksumVerified;
  bool get autoCheckEnabled => _autoCheckEnabled;
  bool get autoDownloadEnabled => _autoDownloadEnabled;
  String? get skippedVersion => _skippedVersion;
  DateTime? get lastCheckedAt => _lastCheckedAt;
  bool get bannerDismissed => _bannerDismissed;
  String get currentVersionName => normalizeVersionName(_currentVersion);
  UpdatePlatform get platform => _platform;

  bool get hasActionableUpdate =>
      _availableUpdate != null &&
      (_status == UpdateStatus.available ||
          _status == UpdateStatus.downloading ||
          _status == UpdateStatus.verifying ||
          _status == UpdateStatus.readyToInstall);

  bool get showBanner =>
      hasActionableUpdate &&
      !_bannerDismissed &&
      normalizeVersionName(_availableUpdate!.version) !=
          (_skippedVersion == null ? null : normalizeVersionName(_skippedVersion!));

  Future<void> initialize() async {
    if (_disposed || _initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      _autoCheckEnabled = prefs.getBool(_kPrefAutoCheck) ?? true;
      _autoDownloadEnabled = prefs.getBool(_kPrefAutoDownload) ?? false;
      _skippedVersion = prefs.getString(_kPrefSkippedVersion);
      final lastCheckedMs = prefs.getInt(_kPrefLastCheckedAt);
      if (lastCheckedMs != null) {
        _lastCheckedAt = DateTime.fromMillisecondsSinceEpoch(lastCheckedMs);
      }
    } catch (_) {
      // Keep safe defaults if preferences are unavailable.
    }

    _configurePeriodicTimer();
    _notify();
  }

  Future<void> checkForUpdates({bool manual = false}) async {
    if (_disposed) return;
    if (_status == UpdateStatus.checking ||
        _status == UpdateStatus.downloading ||
        _status == UpdateStatus.verifying ||
        _status == UpdateStatus.installing) {
      return;
    }

    if (_platform == UpdatePlatform.unsupported) {
      if (manual) {
        _status = UpdateStatus.error;
        _errorMessage = 'Auto-update is not supported on this platform.';
        _notify();
      }
      return;
    }

    _status = UpdateStatus.checking;
    _errorMessage = null;
    _notify();

    try {
      final info = await (_releaseFetcher != null
          ? _releaseFetcher()
          : _defaultReleaseFetcher());

      if (_disposed) return;

      _lastCheckedAt = DateTime.now();
      unawaited(_persistLastCheckedAt(_lastCheckedAt!));

      if (info == null || !isNewerVersion(info.version, _currentVersion)) {
        _availableUpdate = null;
        _downloadedFilePath = null;
        _checksumVerified = false;
        _downloadProgress = 0.0;
        _receivedBytes = 0;
        _totalBytes = 0;
        _status = UpdateStatus.upToDate;
        _notify();
        return;
      }

      final normalizedIncoming = normalizeVersionName(info.version);
      final normalizedSkipped = _skippedVersion == null
          ? null
          : normalizeVersionName(_skippedVersion!);

      if (normalizedSkipped != null && normalizedSkipped == normalizedIncoming) {
        if (manual) {
          _skippedVersion = null;
          unawaited(_persistSkippedVersion(null));
        } else {
          _availableUpdate = info;
          _bannerDismissed = true;
          _status = UpdateStatus.upToDate;
          _notify();
          return;
        }
      }

      if (_availableUpdate != null &&
          normalizeVersionName(_availableUpdate!.version) ==
              normalizedIncoming &&
          _status == UpdateStatus.readyToInstall &&
          _checksumVerified &&
          _downloadedFilePath != null &&
          File(_downloadedFilePath!).existsSync()) {
        _bannerDismissed = false;
        _notify();
        return;
      }

      _availableUpdate = info;
      _downloadedFilePath = null;
      _checksumVerified = false;
      _downloadProgress = 0.0;
      _receivedBytes = 0;
      _totalBytes = info.asset.sizeBytes;
      _bannerDismissed = false;
      _status = UpdateStatus.available;
      _notify();

      if (_autoDownloadEnabled && !_disposed) {
        await downloadUpdate();
      }
    } catch (e) {
      if (_disposed) return;
      _status = UpdateStatus.error;
      _errorMessage = _formatError(e);
      _notify();
    }
  }

  Future<void> downloadUpdate() async {
    if (_disposed) return;
    final update = _availableUpdate;
    if (update == null) {
      _status = UpdateStatus.error;
      _errorMessage = 'No update available to download.';
      _notify();
      return;
    }
    if (_status == UpdateStatus.downloading ||
        _status == UpdateStatus.verifying ||
        _status == UpdateStatus.installing) {
      return;
    }

    if (!isSecureHttpsUrl(update.asset.downloadUrl)) {
      _failVerificationOrDownload(
        null,
        'Update download URL must use HTTPS.',
      );
      return;
    }

    final checksumAsset = update.checksumAsset;
    if (checksumAsset == null) {
      _failVerificationOrDownload(
        null,
        'Missing SHA-256 checksum file for this release. Update refused for security.',
      );
      return;
    }

    if (!isSecureHttpsUrl(checksumAsset.downloadUrl)) {
      _failVerificationOrDownload(
        null,
        'Checksum download URL must use HTTPS.',
      );
      return;
    }

    _cancelRequested = false;
    _errorMessage = null;
    _checksumVerified = false;
    _downloadedFilePath = null;
    _receivedBytes = 0;
    _totalBytes = update.asset.sizeBytes;
    _downloadProgress = 0.0;
    _status = UpdateStatus.downloading;
    _notify();

    String? destPath;
    String? actualFilePath;

    try {
      final updatesDir = await (_updatesDirResolver != null
          ? _updatesDirResolver()
          : _defaultUpdatesDir());
      if (_disposed || _cancelRequested) {
        _resetAfterCancel();
        return;
      }

      final dir = Directory(updatesDir);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      final safeFileName = sanitizeFileName(update.asset.name);
      destPath = '${dir.path}${Platform.pathSeparator}$safeFileName';

      actualFilePath = await (_fileDownloader != null
          ? _fileDownloader(
              update.asset,
              destPath,
              _handleProgress,
              () => _cancelRequested || _disposed,
            )
          : _defaultFileDownloader(
              update.asset,
              destPath,
              _handleProgress,
              () => _cancelRequested || _disposed,
            ));

      if (_disposed || _cancelRequested) {
        _deleteFileQuietly(actualFilePath);
        _deleteFileQuietly(destPath);
        _resetAfterCancel();
        return;
      }

      final downloadedFile = File(actualFilePath);
      if (!downloadedFile.existsSync()) {
        throw const _UpdateException('Downloaded update file is missing.');
      }

      _status = UpdateStatus.verifying;
      _downloadProgress = 1.0;
      _notify();

      final checksumRaw = await (_checksumFetcher != null
          ? _checksumFetcher(checksumAsset)
          : _defaultChecksumFetcher(checksumAsset));

      if (_disposed || _cancelRequested) {
        _deleteFileQuietly(actualFilePath);
        _resetAfterCancel();
        return;
      }

      final expectedHash = parseSha256FromText(checksumRaw);
      if (expectedHash == null) {
        _failVerificationOrDownload(
          actualFilePath,
          'Invalid or empty SHA-256 checksum file. Downloaded update deleted.',
        );
        return;
      }

      final actualHash = await computeFileSha256(downloadedFile);
      if (_disposed || _cancelRequested) {
        _deleteFileQuietly(actualFilePath);
        _resetAfterCancel();
        return;
      }

      if (actualHash.toLowerCase() != expectedHash.toLowerCase()) {
        _failVerificationOrDownload(
          actualFilePath,
          'SHA-256 verification failed. The downloaded file was deleted.',
        );
        return;
      }

      _downloadedFilePath = actualFilePath;
      _checksumVerified = true;
      _downloadProgress = 1.0;
      _errorMessage = null;
      _bannerDismissed = false;
      _status = UpdateStatus.readyToInstall;
      _notify();
    } catch (e) {
      _deleteFileQuietly(actualFilePath);
      if (destPath != null) {
        _deleteFileQuietly('$destPath.part');
        _deleteFileQuietly(destPath);
      }
      if (_disposed) return;
      if (_cancelRequested) {
        _resetAfterCancel();
        return;
      }
      _failVerificationOrDownload(null, _formatError(e));
    }
  }

  void cancelDownload() {
    if (_status != UpdateStatus.downloading &&
        _status != UpdateStatus.verifying) {
      return;
    }
    _cancelRequested = true;
    _activeHttpClient?.close(force: true);
    _activeHttpClient = null;
    _resetAfterCancel();
  }

  Future<bool> restartAndInstall() async {
    if (_disposed) return false;
    final filePath = _downloadedFilePath;
    if (filePath == null || !_checksumVerified) {
      _status = UpdateStatus.error;
      _errorMessage = 'Update has not passed SHA-256 verification.';
      _notify();
      return false;
    }

    final file = File(filePath);
    if (!file.existsSync()) {
      _checksumVerified = false;
      _downloadedFilePath = null;
      _status = UpdateStatus.error;
      _errorMessage = 'Verified update file is no longer available on disk.';
      _notify();
      return false;
    }

    _status = UpdateStatus.installing;
    _errorMessage = null;
    _notify();

    try {
      bool shouldExit = _platform != UpdatePlatform.android;
      bool launched;

      if (_installerLauncher != null) {
        launched = await _installerLauncher(filePath, _platform);
      } else {
        final result = await _defaultInstallerLauncher(filePath, _platform);
        launched = result.launched;
        shouldExit = result.shouldExit;
      }

      if (_disposed) return launched;

      if (!launched) {
        _status = UpdateStatus.readyToInstall;
        _notify();
        return false;
      }

      if (shouldExit) {
        final exitCallback = _exitAppCallback ?? _defaultExitApp;
        await exitCallback();
      } else {
        // Keep Android state ready in case the user cancels the system installer.
        _status = UpdateStatus.readyToInstall;
        _notify();
      }
      return true;
    } catch (e) {
      if (_disposed) return false;
      _status = UpdateStatus.error;
      _errorMessage = _formatError(e);
      _notify();
      return false;
    }
  }

  void dismissBanner() {
    if (_bannerDismissed) return;
    _bannerDismissed = true;
    _notify();
  }

  Future<void> skipAvailableVersion() async {
    final update = _availableUpdate;
    if (update == null) return;
    final normalized = normalizeVersionName(update.version);
    _skippedVersion = normalized;
    _bannerDismissed = true;
    _notify();
    await _persistSkippedVersion(normalized);
  }

  Future<void> setAutoCheckEnabled(bool value) async {
    if (_autoCheckEnabled == value) return;
    _autoCheckEnabled = value;
    _configurePeriodicTimer();
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPrefAutoCheck, value);
    } catch (_) {
      // Ignore persistence errors.
    }
  }

  Future<void> setAutoDownloadEnabled(bool value) async {
    if (_autoDownloadEnabled == value) return;
    _autoDownloadEnabled = value;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPrefAutoDownload, value);
    } catch (_) {
      // Ignore persistence errors.
    }
  }

  @visibleForTesting
  void setTestState({
    UpdateStatus? status,
    AppUpdateInfo? availableUpdate,
    double? downloadProgress,
    int? receivedBytes,
    int? totalBytes,
    String? errorMessage,
    String? downloadedFilePath,
    bool? checksumVerified,
    bool? bannerDismissed,
    DateTime? lastCheckedAt,
    bool? autoCheckEnabled,
    bool? autoDownloadEnabled,
  }) {
    if (status != null) _status = status;
    if (availableUpdate != null) _availableUpdate = availableUpdate;
    if (downloadProgress != null) _downloadProgress = downloadProgress;
    if (receivedBytes != null) _receivedBytes = receivedBytes;
    if (totalBytes != null) _totalBytes = totalBytes;
    if (errorMessage != null) _errorMessage = errorMessage;
    if (downloadedFilePath != null) _downloadedFilePath = downloadedFilePath;
    if (checksumVerified != null) _checksumVerified = checksumVerified;
    if (bannerDismissed != null) _bannerDismissed = bannerDismissed;
    if (lastCheckedAt != null) _lastCheckedAt = lastCheckedAt;
    if (autoCheckEnabled != null) _autoCheckEnabled = autoCheckEnabled;
    if (autoDownloadEnabled != null) _autoDownloadEnabled = autoDownloadEnabled;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRequested = true;
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _activeHttpClient?.close(force: true);
    _activeHttpClient = null;
    super.dispose();
  }

  // region Static helpers

  static UpdatePlatform _detectPlatform() {
    if (kIsWeb) return UpdatePlatform.unsupported;
    if (Platform.isMacOS) return UpdatePlatform.macos;
    if (Platform.isWindows) return UpdatePlatform.windows;
    if (Platform.isAndroid) return UpdatePlatform.android;
    return UpdatePlatform.unsupported;
  }

  static String normalizeVersionName(String raw) {
    final trimmed = raw.trim();
    final noPrefix =
        (trimmed.startsWith('v') || trimmed.startsWith('V'))
            ? trimmed.substring(1)
            : trimmed;
    final plusIndex = noPrefix.indexOf('+');
    return plusIndex >= 0 ? noPrefix.substring(0, plusIndex) : noPrefix;
  }

  static _ParsedSemver? _parseSemver(String raw) {
    final match = _semverPattern.firstMatch(raw.trim());
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = match.group(3) == null ? 0 : int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;
    final prereleaseRaw = match.group(4);
    final prerelease =
        prereleaseRaw == null ? const <String>[] : prereleaseRaw.split('.');
    return _ParsedSemver(
      major: major,
      minor: minor,
      patch: patch,
      prerelease: prerelease,
    );
  }

  /// Returns negative if [a] < [b], 0 if equal, positive if [a] > [b].
  /// Returns `null` if either string cannot be parsed as semver.
  static int? compareVersions(String a, String b) {
    final parsedA = _parseSemver(a);
    final parsedB = _parseSemver(b);
    if (parsedA == null || parsedB == null) return null;
    return parsedA.compareTo(parsedB);
  }

  static bool isNewerVersion(String candidate, String current) {
    final parsedCandidate = _parseSemver(candidate);
    final parsedCurrent = _parseSemver(current);
    if (parsedCandidate == null || parsedCurrent == null) return false;
    return parsedCandidate.compareTo(parsedCurrent) > 0;
  }

  static bool isSecureHttpsUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  static String sanitizeFileName(String rawName) {
    final base = rawName.split('/').last.split('\\').last.trim();
    if (base.isEmpty || base == '.' || base == '..' || base.contains('..')) {
      throw _UpdateException('Invalid update asset file name: $rawName');
    }
    return base;
  }

  /// Extracts the first 64-character SHA-256 hex token from a `.sha256` file.
  static String? parseSha256FromText(String? text) {
    if (text == null) return null;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final firstToken = trimmed.split(RegExp(r'\s+')).first;
    if (!_sha256HexPattern.hasMatch(firstToken)) return null;
    return firstToken.toLowerCase();
  }

  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// Selects the matching platform installer asset and its `.sha256` companion.
  static ({UpdateAsset asset, UpdateAsset? checksumAsset})?
      selectAssetsForPlatform(
    List<UpdateAsset> assets,
    UpdatePlatform platform,
  ) {
    if (platform == UpdatePlatform.unsupported) return null;

    UpdateAsset? match;
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      final matchesPlatform = switch (platform) {
        UpdatePlatform.macos =>
          lower.startsWith('brisk-macos-arm64-v') && lower.endsWith('.dmg'),
        UpdatePlatform.windows =>
          lower.startsWith('brisk-windows-x64-setup-v') &&
              lower.endsWith('.exe'),
        UpdatePlatform.android =>
          lower.startsWith('brisk-android-arm64-v') && lower.endsWith('.apk'),
        UpdatePlatform.unsupported => false,
      };
      if (matchesPlatform) {
        match = asset;
        break;
      }
    }

    if (match == null) return null;

    final expectedChecksumName = '${match.name}.sha256'.toLowerCase();
    UpdateAsset? checksum;
    for (final asset in assets) {
      if (asset.name.toLowerCase() == expectedChecksumName) {
        checksum = asset;
        break;
      }
    }

    return (asset: match, checksumAsset: checksum);
  }

  static AppUpdateInfo? parseReleaseJson(
    Map<String, dynamic> json,
    UpdatePlatform platform,
  ) {
    if (json['draft'] == true || json['prerelease'] == true) {
      return null;
    }

    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    final parsed = _parseSemver(tagName);
    if (parsed == null) {
      return null;
    }

    final rawAssets = json['assets'];
    if (rawAssets is! List) return null;

    final assets = <UpdateAsset>[];
    for (final entry in rawAssets) {
      if (entry is! Map) continue;
      final name = (entry['name'] as String?)?.trim() ?? '';
      final url = (entry['browser_download_url'] as String?)?.trim() ?? '';
      final size = (entry['size'] is num) ? (entry['size'] as num).toInt() : 0;
      if (name.isEmpty || !isSecureHttpsUrl(url)) continue;
      assets.add(UpdateAsset(name: name, downloadUrl: url, sizeBytes: size));
    }

    final selected = selectAssetsForPlatform(assets, platform);
    if (selected == null) return null;

    final rawHtmlUrl = (json['html_url'] as String?)?.trim() ?? '';
    final safeHtmlUrl = isSecureHttpsUrl(rawHtmlUrl) ? rawHtmlUrl : '';
    final publishedRaw = json['published_at'] as String?;

    return AppUpdateInfo(
      version: normalizeVersionName(tagName),
      tagName: tagName,
      releaseNotes: (json['body'] as String?)?.trim() ?? '',
      htmlUrl: safeHtmlUrl,
      publishedAt:
          publishedRaw == null ? null : DateTime.tryParse(publishedRaw),
      asset: selected.asset,
      checksumAsset: selected.checksumAsset,
    );
  }

  static String _shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  // endregion

  // region Internal defaults

  void _configurePeriodicTimer() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    if (_disposed || !_autoCheckEnabled || _platform == UpdatePlatform.unsupported) {
      return;
    }
    _periodicTimer = Timer.periodic(_checkInterval, (_) {
      unawaited(checkForUpdates(manual: false));
    });
  }

  void _handleProgress(int received, int total) {
    if (_disposed || _cancelRequested) return;
    _receivedBytes = received;
    if (total > 0) {
      _totalBytes = total;
      _downloadProgress = (received / total).clamp(0.0, 1.0);
    } else if (_totalBytes > 0) {
      _downloadProgress = (received / _totalBytes).clamp(0.0, 1.0);
    }
    _notify();
  }

  void _resetAfterCancel() {
    _downloadProgress = 0.0;
    _receivedBytes = 0;
    _totalBytes = _availableUpdate?.asset.sizeBytes ?? 0;
    _checksumVerified = false;
    _downloadedFilePath = null;
    _errorMessage = null;
    _status =
        _availableUpdate != null ? UpdateStatus.available : UpdateStatus.idle;
    _notify();
  }

  void _failVerificationOrDownload(String? filePathToDelete, String message) {
    _deleteFileQuietly(filePathToDelete);
    _downloadedFilePath = null;
    _checksumVerified = false;
    _downloadProgress = 0.0;
    _receivedBytes = 0;
    _errorMessage = message;
    _status = UpdateStatus.error;
    _notify();
  }

  void _deleteFileQuietly(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _persistSkippedVersion(String? value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null) {
        await prefs.remove(_kPrefSkippedVersion);
      } else {
        await prefs.setString(_kPrefSkippedVersion, value);
      }
    } catch (_) {
      // Ignore persistence errors.
    }
  }

  Future<void> _persistLastCheckedAt(DateTime timestamp) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kPrefLastCheckedAt, timestamp.millisecondsSinceEpoch);
    } catch (_) {
      // Ignore persistence errors.
    }
  }

  String _formatError(Object error) {
    if (error is _UpdateException) return error.message;
    if (error is SocketException) {
      return 'Unable to reach GitHub. Check your internet connection.';
    }
    if (error is TimeoutException) {
      return 'Update request timed out. Please try again.';
    }
    if (error is HttpException) {
      return error.message;
    }
    if (error is PlatformException) {
      return error.message ?? 'Platform error while installing update.';
    }
    return error.toString();
  }

  Future<HttpClientResponse> _getHttpsWithRedirects(
    HttpClient client,
    String initialUrl, {
    Map<String, String> headers = const {},
  }) async {
    var currentUri = Uri.parse(initialUrl);
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (currentUri.scheme != 'https' || currentUri.host.isEmpty) {
        throw const _UpdateException('Refusing non-HTTPS URL during update.');
      }

      final request = await client.getUrl(currentUri).timeout(_requestTimeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);

      final response = await request.close().timeout(_requestTimeout);
      final statusCode = response.statusCode;
      if (statusCode == HttpStatus.movedPermanently ||
          statusCode == HttpStatus.found ||
          statusCode == HttpStatus.seeOther ||
          statusCode == HttpStatus.temporaryRedirect ||
          statusCode == HttpStatus.permanentRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || location.isEmpty) {
          throw const _UpdateException('Redirect response missing Location header.');
        }
        currentUri = currentUri.resolve(location);
        continue;
      }
      return response;
    }
    throw const _UpdateException('Too many redirects while fetching update.');
  }

  Future<AppUpdateInfo?> _defaultReleaseFetcher() async {
    final uri = Uri.parse('https://api.github.com/repos/$_githubRepo/releases/latest');
    if (uri.scheme != 'https' || uri.host != 'api.github.com') {
      throw const _UpdateException('Invalid update repository configuration.');
    }

    final client = HttpClient()..connectionTimeout = _requestTimeout;
    _activeHttpClient = client;
    try {
      final response = await _getHttpsWithRedirects(
        client,
        uri.toString(),
        headers: {
          HttpHeaders.acceptHeader: 'application/vnd.github+json',
          HttpHeaders.userAgentHeader: 'Brisk/$currentVersionName',
        },
      );

      if (response.statusCode == HttpStatus.notFound) {
        await response.drain<void>();
        return null;
      }
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw _UpdateException(
          'GitHub returned HTTP ${response.statusCode} while checking for updates.',
        );
      }

      final body = await utf8.decodeStream(response).timeout(_requestTimeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const _UpdateException('Unexpected response from GitHub releases API.');
      }
      return parseReleaseJson(decoded, _platform);
    } finally {
      if (identical(_activeHttpClient, client)) {
        _activeHttpClient = null;
      }
      client.close(force: true);
    }
  }

  Future<String> _defaultUpdatesDir() async {
    if (_platform == UpdatePlatform.android) {
      final cacheDir = await getTemporaryDirectory();
      return '${cacheDir.path}${Platform.pathSeparator}brisk_updates';
    }
    final supportDir = await getApplicationSupportDirectory();
    return '${supportDir.path}${Platform.pathSeparator}updates';
  }

  Future<String> _defaultFileDownloader(
    UpdateAsset asset,
    String destPath,
    void Function(int received, int total) onProgress,
    bool Function() isCancelled,
  ) async {
    if (!isSecureHttpsUrl(asset.downloadUrl)) {
      throw const _UpdateException('Update download URL must use HTTPS.');
    }

    final partPath = '$destPath.part';
    final partFile = File(partPath);
    final client = HttpClient()..connectionTimeout = _requestTimeout;
    _activeHttpClient = client;
    IOSink? sink;

    try {
      final response = await _getHttpsWithRedirects(
        client,
        asset.downloadUrl,
        headers: {
          HttpHeaders.userAgentHeader: 'Brisk/$currentVersionName',
        },
      );

      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw _UpdateException(
          'Download failed with HTTP ${response.statusCode}.',
        );
      }

      final total = response.contentLength > 0
          ? response.contentLength
          : asset.sizeBytes;
      var received = 0;

      sink = partFile.openWrite();
      await for (final chunk in response) {
        if (isCancelled()) {
          throw const _UpdateException('Download cancelled.');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (isCancelled()) {
        throw const _UpdateException('Download cancelled.');
      }

      final destFile = File(destPath);
      if (destFile.existsSync()) {
        destFile.deleteSync();
      }
      await partFile.rename(destPath);
      return destPath;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      _deleteFileQuietly(partPath);
      rethrow;
    } finally {
      if (identical(_activeHttpClient, client)) {
        _activeHttpClient = null;
      }
      client.close(force: true);
    }
  }

  Future<String?> _defaultChecksumFetcher(UpdateAsset asset) async {
    if (!isSecureHttpsUrl(asset.downloadUrl)) {
      throw const _UpdateException('Checksum URL must use HTTPS.');
    }

    final client = HttpClient()..connectionTimeout = _requestTimeout;
    _activeHttpClient = client;
    try {
      final response = await _getHttpsWithRedirects(
        client,
        asset.downloadUrl,
        headers: {
          HttpHeaders.userAgentHeader: 'Brisk/$currentVersionName',
        },
      );

      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw _UpdateException(
          'Failed to download SHA-256 checksum (HTTP ${response.statusCode}).',
        );
      }

      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > _maxChecksumBytes) {
          throw const _UpdateException('SHA-256 checksum file is unexpectedly large.');
        }
      }
      return utf8.decode(bytes, allowMalformed: false);
    } finally {
      if (identical(_activeHttpClient, client)) {
        _activeHttpClient = null;
      }
      client.close(force: true);
    }
  }

  Future<({bool launched, bool shouldExit})> _defaultInstallerLauncher(
    String filePath,
    UpdatePlatform platform,
  ) async {
    switch (platform) {
      case UpdatePlatform.macos:
        return _launchMacOsInstaller(filePath);
      case UpdatePlatform.windows:
        await Process.start(
          filePath,
          const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
          mode: ProcessStartMode.detached,
        );
        return (launched: true, shouldExit: true);
      case UpdatePlatform.android:
        final ok = await _nativeChannel.invokeMethod<bool>(
          'installUpdateApk',
          {'path': filePath},
        );
        return (launched: ok ?? false, shouldExit: false);
      case UpdatePlatform.unsupported:
        throw const _UpdateException(
          'Installing updates is not supported on this platform.',
        );
    }
  }

  Future<({bool launched, bool shouldExit})> _launchMacOsInstaller(
    String dmgPath,
  ) async {
    final mountDir =
        await Directory.systemTemp.createTemp('brisk_update_mount_');
    final attachResult = await Process.run(
      'hdiutil',
      ['attach', '-nobrowse', '-readonly', '-mountpoint', mountDir.path, dmgPath],
    );
    if (attachResult.exitCode != 0) {
      try {
        mountDir.deleteSync(recursive: true);
      } catch (_) {}
      throw _UpdateException(
        'Failed to mount update DMG: ${attachResult.stderr}',
      );
    }

    final appSrc = _findAppBundleInMount(mountDir);
    if (appSrc == null) {
      await _detachDmgQuietly(mountDir.path);
      throw const _UpdateException('Brisk.app was not found inside the DMG.');
    }

    final appDest = _resolveWritableMacOsDestination();
    if (appDest == null) {
      // Destination is not writable; open the DMG so the user can drag & replace.
      await _detachDmgQuietly(mountDir.path);
      await Process.start('open', [dmgPath], mode: ProcessStartMode.detached);
      return (launched: false, shouldExit: false);
    }

    final scriptDir =
        await Directory.systemTemp.createTemp('brisk_update_script_');
    final scriptPath = '${scriptDir.path}/install_update.sh';
    final scriptFile = File(scriptPath);

    final script = '''
#!/bin/sh
set -eu
OLD_PID=$pid
MOUNT_DIR=${_shellQuote(mountDir.path)}
APP_SRC=${_shellQuote(appSrc)}
APP_DEST=${_shellQuote(appDest)}
SCRIPT_DIR=${_shellQuote(scriptDir.path)}

i=0
while kill -0 "\$OLD_PID" 2>/dev/null && [ "\$i" -lt 60 ]; do
  sleep 0.25
  i=\$((i + 1))
done

STAGING="\${APP_DEST}.new.\$\$"
BACKUP="\${APP_DEST}.bak.\$\$"
rm -rf "\$STAGING" "\$BACKUP"
ditto "\$APP_SRC" "\$STAGING"
if [ -d "\$APP_DEST" ]; then
  mv "\$APP_DEST" "\$BACKUP"
fi
if mv "\$STAGING" "\$APP_DEST"; then
  rm -rf "\$BACKUP"
else
  if [ -d "\$BACKUP" ]; then
    mv "\$BACKUP" "\$APP_DEST"
  fi
  rm -rf "\$STAGING"
  hdiutil detach "\$MOUNT_DIR" -force >/dev/null 2>&1 || true
  rmdir "\$MOUNT_DIR" >/dev/null 2>&1 || true
  rm -rf "\$SCRIPT_DIR" >/dev/null 2>&1 || true
  exit 1
fi

hdiutil detach "\$MOUNT_DIR" -force >/dev/null 2>&1 || true
rmdir "\$MOUNT_DIR" >/dev/null 2>&1 || true
open -n "\$APP_DEST"
rm -rf "\$SCRIPT_DIR" >/dev/null 2>&1 || true
''';

    await scriptFile.writeAsString(script, flush: true);
    await Process.run('chmod', ['700', scriptPath]);
    await Process.start(
      '/bin/sh',
      [scriptPath],
      mode: ProcessStartMode.detached,
    );
    return (launched: true, shouldExit: true);
  }

  String? _findAppBundleInMount(Directory mountDir) {
    final direct = Directory('${mountDir.path}/Brisk.app');
    if (direct.existsSync()) return direct.path;
    try {
      for (final entity in mountDir.listSync(followLinks: false)) {
        if (entity is Directory && entity.path.endsWith('.app')) {
          return entity.path;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  String? _resolveWritableMacOsDestination() {
    final exe = Platform.resolvedExecutable;
    final marker = '.app/Contents/MacOS/';
    final idx = exe.indexOf(marker);
    if (idx > 0) {
      final currentBundle = exe.substring(0, idx + 4);
      final parent = Directory(currentBundle).parent;
      if (_isDirectoryWritable(parent)) {
        return currentBundle;
      }
    }
    final applications = Directory('/Applications');
    if (_isDirectoryWritable(applications)) {
      return '/Applications/Brisk.app';
    }
    return null;
  }

  bool _isDirectoryWritable(Directory dir) {
    if (!dir.existsSync()) return false;
    final probe = File(
      '${dir.path}/.brisk_update_probe_${DateTime.now().microsecondsSinceEpoch}_$pid',
    );
    try {
      probe.writeAsStringSync('ok', flush: true);
      probe.deleteSync();
      return true;
    } catch (_) {
      try {
        if (probe.existsSync()) probe.deleteSync();
      } catch (_) {}
      return false;
    }
  }

  Future<void> _detachDmgQuietly(String mountPath) async {
    try {
      await Process.run('hdiutil', ['detach', mountPath, '-force']);
    } catch (_) {}
    try {
      final dir = Directory(mountPath);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  Future<void> _defaultExitApp() async {
    exit(0);
  }

  // endregion
}
