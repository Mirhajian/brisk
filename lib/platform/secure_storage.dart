import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../services/models.dart';

/// Platform-agnostic interface for storing multiple account sessions,
/// device IDs, and DB cipher keys.
/// Uses Keychain (macOS/iOS), Keystore (Android), and Credential Manager (Windows).
abstract class SecureStorage {
  Future<void> saveSession(SessionInfo session);
  Future<SessionInfo?> readSession();
  Future<void> clearSession();

  Future<List<SessionInfo>> readAccounts() async {
    final active = await readSession();
    return active != null ? [active] : const [];
  }

  Future<void> saveAccount(SessionInfo session) => saveSession(session);
  Future<void> removeAccount(String userId) async {
    final active = await readSession();
    if (active?.userId == userId) await clearSession();
  }

  Future<void> setActiveAccount(String userId) async {}

  Future<String> getOrCreateStorePassphrase(String Function() generator);

  /// Encrypted per-account drafts fallback (OS Keychain / Keystore / in-memory
  /// test store) used only when the active [MatrixService] does not implement
  /// encrypted SQLite draft persistence. Never uses plaintext SharedPreferences.
  Future<String?> readAccountDrafts(String userId) async => null;
  Future<void> writeAccountDrafts(String userId, String? draftsJson) async {}
}

class KeychainSecureStorage implements SecureStorage {
  KeychainSecureStorage({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              mOptions: MacOsOptions(
                accountName: 'io.github.mirhajian.brisk.keychain.v2',
                accessibility: KeychainAccessibility.first_unlock,
                usesDataProtectionKeychain: false,
              ),
              wOptions: WindowsOptions(),
            );

  final FlutterSecureStorage _storage;

  static const _kSessionKey = 'io.github.mirhajian.brisk.session.v1';
  static const _kAccountsKey = 'io.github.mirhajian.brisk.accounts.v1';
  static const _kActiveUserKey = 'io.github.mirhajian.brisk.active_user.v1';
  static const _kDbPassphraseKey = 'io.github.mirhajian.brisk.store_passphrase.v1';
  static const _kDraftsKeyPrefix = 'io.github.mirhajian.brisk.drafts.v1:';

  String _draftsKeyFor(String userId) => '$_kDraftsKeyPrefix$userId';

  @override
  Future<void> saveSession(SessionInfo session) async {
    await saveAccount(session);
  }

  @override
  Future<SessionInfo?> readSession() async {
    final accounts = await readAccounts();
    if (accounts.isEmpty) return null;
    final activeUserId = await _storage.read(key: _kActiveUserKey);
    if (activeUserId != null && activeUserId.isNotEmpty) {
      for (final acc in accounts) {
        if (acc.userId == activeUserId) return acc;
      }
    }
    return accounts.first;
  }

  @override
  Future<void> clearSession() async {
    final active = await readSession();
    if (active != null) {
      await removeAccount(active.userId);
    } else {
      await _storage.delete(key: _kSessionKey);
    }
  }

  @override
  Future<List<SessionInfo>> readAccounts() async {
    final rawList = await _storage.read(key: _kAccountsKey);
    if (rawList != null && rawList.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          final parsed = <SessionInfo>[];
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final s = SessionInfo.fromJsonMap(item);
              if (s != null) parsed.add(s);
            }
          }
          if (parsed.isNotEmpty) return parsed;
        }
      } catch (_) {}
    }

    // Seamless migration from single-session v1 key.
    final legacyRaw = await _storage.read(key: _kSessionKey);
    if (legacyRaw == null || legacyRaw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(legacyRaw) as Map<String, dynamic>;
      final legacy = SessionInfo.fromJsonMap(decoded);
      if (legacy != null) {
        await _persistAccounts([legacy], activeUserId: legacy.userId);
        return [legacy];
      }
    } catch (_) {}
    return const [];
  }

  @override
  Future<void> saveAccount(SessionInfo session) async {
    final existing = List<SessionInfo>.from(await readAccounts());
    final idx = existing.indexWhere((s) => s.userId == session.userId);
    if (idx != -1) {
      existing[idx] = session;
    } else {
      existing.add(session);
    }
    await _persistAccounts(existing, activeUserId: session.userId);
  }

  @override
  Future<void> removeAccount(String userId) async {
    final existing = List<SessionInfo>.from(await readAccounts());
    existing.removeWhere((s) => s.userId == userId);
    final nextActive = existing.isNotEmpty ? existing.first.userId : null;
    await _persistAccounts(existing, activeUserId: nextActive);
    await _storage.delete(key: _draftsKeyFor(userId));
  }

  @override
  Future<void> setActiveAccount(String userId) async {
    await _storage.write(key: _kActiveUserKey, value: userId);
    final accounts = await readAccounts();
    for (final a in accounts) {
      if (a.userId == userId) {
        await _storage.write(key: _kSessionKey, value: jsonEncode(a.toJsonMap()));
        break;
      }
    }
  }

  Future<void> _persistAccounts(
    List<SessionInfo> accounts, {
    String? activeUserId,
  }) async {
    await _storage.write(
      key: _kAccountsKey,
      value: jsonEncode(accounts.map((a) => a.toJsonMap()).toList()),
    );
    if (activeUserId != null && activeUserId.isNotEmpty) {
      await _storage.write(key: _kActiveUserKey, value: activeUserId);
      final active = accounts.firstWhere(
        (a) => a.userId == activeUserId,
        orElse: () => accounts.first,
      );
      await _storage.write(key: _kSessionKey, value: jsonEncode(active.toJsonMap()));
    } else {
      await _storage.delete(key: _kActiveUserKey);
      await _storage.delete(key: _kSessionKey);
    }
  }

  @override
  Future<String> getOrCreateStorePassphrase(String Function() generator) async {
    final existing = await _storage.read(key: _kDbPassphraseKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final generated = generator();
    await _storage.write(key: _kDbPassphraseKey, value: generated);
    return generated;
  }

  @override
  Future<String?> readAccountDrafts(String userId) =>
      _storage.read(key: _draftsKeyFor(userId));

  @override
  Future<void> writeAccountDrafts(String userId, String? draftsJson) async {
    final key = _draftsKeyFor(userId);
    if (draftsJson == null || draftsJson.trim().isEmpty || draftsJson.trim() == '{}') {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: draftsJson);
    }
  }
}

/// In-memory implementation for unit/widget tests.
class InMemorySecureStorage implements SecureStorage {
  final List<SessionInfo> _accounts = [];
  final Map<String, String> _draftsByUser = {};
  String? _activeUserId;
  String? _passphrase;

  @override
  Future<void> clearSession() async {
    if (_activeUserId != null) {
      await removeAccount(_activeUserId!);
    } else {
      _accounts.clear();
    }
  }

  @override
  Future<List<SessionInfo>> readAccounts() async => List.unmodifiable(_accounts);

  @override
  Future<void> saveAccount(SessionInfo session) async {
    _accounts.removeWhere((a) => a.userId == session.userId);
    _accounts.insert(0, session);
    _activeUserId = session.userId;
  }

  @override
  Future<void> removeAccount(String userId) async {
    _accounts.removeWhere((a) => a.userId == userId);
    _draftsByUser.remove(userId);
    if (_activeUserId == userId) {
      _activeUserId = _accounts.isNotEmpty ? _accounts.first.userId : null;
    }
  }

  @override
  Future<void> setActiveAccount(String userId) async {
    _activeUserId = userId;
  }

  @override
  Future<String> getOrCreateStorePassphrase(String Function() generator) async =>
      _passphrase ??= generator();

  @override
  Future<SessionInfo?> readSession() async {
    if (_accounts.isEmpty) return null;
    if (_activeUserId != null) {
      for (final a in _accounts) {
        if (a.userId == _activeUserId) return a;
      }
    }
    return _accounts.first;
  }

  @override
  Future<void> saveSession(SessionInfo session) => saveAccount(session);

  @override
  Future<String?> readAccountDrafts(String userId) async =>
      _draftsByUser[userId];

  @override
  Future<void> writeAccountDrafts(String userId, String? draftsJson) async {
    if (draftsJson == null || draftsJson.trim().isEmpty || draftsJson.trim() == '{}') {
      _draftsByUser.remove(userId);
    } else {
      _draftsByUser[userId] = draftsJson;
    }
  }
}
