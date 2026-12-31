import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// MSC2545 user-level custom emote pack account-data event type.
const String kMsc2545UserEmotesType = 'im.ponies.user_emotes';

/// MSC2545 room-level custom emote pack state event type.
const String kMsc2545RoomEmotesType = 'im.ponies.room_emotes';

/// A single MSC2545-compatible custom emote with shortcode (`:name:`),
/// accessible label, Unicode fallback, and optional local asset or `mxc://` URL.
@immutable
class CustomEmote {
  const CustomEmote({
    required this.shortcode,
    required this.label,
    required this.unicodeFallback,
    this.assetPath,
    this.mxcUrl,
  });

  /// Canonical colon-wrapped shortcode (e.g. `:brisk_wave:`).
  final String shortcode;

  /// Human-readable label for search, tooltips, and screen readers.
  final String label;

  /// Plain-text Unicode fallback used when images are unavailable or exported.
  final String unicodeFallback;

  /// Optional bundled local CC0/MIT asset path.
  final String? assetPath;

  /// Optional Matrix content URI (`mxc://server/mediaId`).
  final String? mxcUrl;

  static final RegExp _bodyRegex = RegExp(r'^[a-z0-9][a-z0-9_+-]{0,39}$');

  /// Normalizes raw shortcode input (`ship_it` or `:ship_it:`) into canonical
  /// `:ship_it:` form, returning `null` if invalid.
  static String? normalizeShortcode(String raw) {
    var trimmed = raw.trim().toLowerCase();
    if (trimmed.startsWith(':')) trimmed = trimmed.substring(1);
    if (trimmed.endsWith(':')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!_bodyRegex.hasMatch(trimmed)) return null;
    return ':$trimmed:';
  }

  /// Bare shortcode name without surrounding colons (MSC2545 `images` map key).
  String get bareShortcode {
    if (shortcode.startsWith(':') &&
        shortcode.endsWith(':') &&
        shortcode.length > 2) {
      return shortcode.substring(1, shortcode.length - 1);
    }
    return shortcode;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'shortcode': shortcode,
        'label': label,
        'unicodeFallback': unicodeFallback,
        if (assetPath != null && assetPath!.isNotEmpty) 'assetPath': assetPath,
        if (mxcUrl != null && mxcUrl!.isNotEmpty) 'mxcUrl': mxcUrl,
      };

  /// Serializes into an MSC2545 `images[<key>]` entry.
  Map<String, dynamic> toMsc2545ImageEntry() => <String, dynamic>{
        'body': label,
        'usage': const <String>['emoticon'],
        if (mxcUrl != null && mxcUrl!.isNotEmpty) 'url': mxcUrl,
        'im.brisk.unicode_fallback': unicodeFallback,
      };

  static CustomEmote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawCode = raw['shortcode'];
    final rawLabel = raw['label'];
    final rawFallback = raw['unicodeFallback'];
    if (rawCode is! String || rawLabel is! String || rawFallback is! String) {
      return null;
    }
    final normalized = normalizeShortcode(rawCode);
    final label = rawLabel.trim();
    final fallback = rawFallback.trim();
    if (normalized == null || label.isEmpty || fallback.isEmpty) return null;

    final rawAsset = raw['assetPath'];
    final rawMxc = raw['mxcUrl'];
    final mxc = (rawMxc is String && rawMxc.trim().startsWith('mxc://'))
        ? rawMxc.trim()
        : null;

    return CustomEmote(
      shortcode: normalized,
      label: label,
      unicodeFallback: fallback,
      assetPath:
          rawAsset is String && rawAsset.trim().isNotEmpty ? rawAsset.trim() : null,
      mxcUrl: mxc,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CustomEmote &&
      other.shortcode == shortcode &&
      other.label == label &&
      other.unicodeFallback == unicodeFallback &&
      other.assetPath == assetPath &&
      other.mxcUrl == mxcUrl;

  @override
  int get hashCode =>
      Object.hash(shortcode, label, unicodeFallback, assetPath, mxcUrl);
}

/// Collection of [CustomEmote]s modeled on MSC2545 image packs.
@immutable
class CustomEmotePack {
  CustomEmotePack({
    required this.id,
    required this.name,
    required List<CustomEmote> emotes,
    this.isBuiltIn = false,
  }) : emotes = List<CustomEmote>.unmodifiable(emotes);

  final String id;
  final String name;
  final List<CustomEmote> emotes;
  final bool isBuiltIn;

  CustomEmotePack copyWith({
    String? id,
    String? name,
    List<CustomEmote>? emotes,
    bool? isBuiltIn,
  }) =>
      CustomEmotePack(
        id: id ?? this.id,
        name: name ?? this.name,
        emotes: emotes ?? this.emotes,
        isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'emotes': emotes.map((e) => e.toJson()).toList(growable: false),
      };

  /// Exports this pack in MSC2545 JSON structure (`pack` + `images`).
  Map<String, dynamic> toMsc2545Content() => <String, dynamic>{
        'pack': <String, dynamic>{
          'display_name': name,
          'usage': const <String>['emoticon'],
        },
        'images': <String, dynamic>{
          for (final emote in emotes)
            emote.bareShortcode: emote.toMsc2545ImageEntry(),
        },
      };

  static CustomEmotePack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawId = raw['id'];
    final rawName = raw['name'];
    final rawEmotes = raw['emotes'];
    if (rawId is! String || rawName is! String || rawEmotes is! List) {
      return null;
    }
    final id = rawId.trim();
    final name = rawName.trim();
    if (id.isEmpty || name.isEmpty) return null;

    final parsed = <CustomEmote>[];
    final seenCodes = <String>{};
    for (final item in rawEmotes) {
      final emote = CustomEmote.fromJson(item);
      if (emote != null && seenCodes.add(emote.shortcode)) {
        parsed.add(emote);
      }
    }
    return CustomEmotePack(id: id, name: name, emotes: parsed);
  }

  @override
  bool operator ==(Object other) =>
      other is CustomEmotePack &&
      other.id == id &&
      other.name == name &&
      other.isBuiltIn == isBuiltIn &&
      listEquals(other.emotes, emotes);

  @override
  int get hashCode =>
      Object.hash(id, name, isBuiltIn, Object.hashAll(emotes));
}

/// Built-in CC0/MIT Unicode emote pack bundled offline with Brisk (zero
/// external network requests, zero GPL assets).
final CustomEmotePack kBriskBuiltInEmotePack = CustomEmotePack(
  id: 'brisk_builtin_v1',
  name: 'Brisk Essentials',
  isBuiltIn: true,
  emotes: const <CustomEmote>[
    CustomEmote(
      shortcode: ':brisk_wave:',
      label: 'Brisk Wave',
      unicodeFallback: '👋',
    ),
    CustomEmote(
      shortcode: ':ship_it:',
      label: 'Ship It',
      unicodeFallback: '🚀',
    ),
    CustomEmote(
      shortcode: ':lgtm:',
      label: 'Looks Good To Me',
      unicodeFallback: '✅',
    ),
    CustomEmote(
      shortcode: ':brisk_spark:',
      label: 'Brisk Spark',
      unicodeFallback: '⚡',
    ),
    CustomEmote(
      shortcode: ':shield_lock:',
      label: 'Encrypted Safe',
      unicodeFallback: '🛡️',
    ),
    CustomEmote(
      shortcode: ':coffee_break:',
      label: 'Coffee Break',
      unicodeFallback: '☕',
    ),
    CustomEmote(
      shortcode: ':bug_squashed:',
      label: 'Bug Squashed',
      unicodeFallback: '🐛',
    ),
    CustomEmote(
      shortcode: ':celebrate:',
      label: 'Celebrate',
      unicodeFallback: '🎉',
    ),
    CustomEmote(
      shortcode: ':mind_blown:',
      label: 'Mind Blown',
      unicodeFallback: '🤯',
    ),
    CustomEmote(
      shortcode: ':thumbs_up:',
      label: 'Thumbs Up',
      unicodeFallback: '👍',
    ),
    CustomEmote(
      shortcode: ':heart_blue:',
      label: 'Cobalt Heart',
      unicodeFallback: '💙',
    ),
    CustomEmote(
      shortcode: ':thinking_cap:',
      label: 'Deep Thought',
      unicodeFallback: '🤔',
    ),
  ],
);

/// Per-account MSC2545 custom emote pack store backed by [SharedPreferences].
///
/// Always exposes [kBriskBuiltInEmotePack] offline alongside the active
/// account's custom emote packs. Custom packs are strictly isolated per
/// `accountUserId`.
class CustomEmotesStore extends ChangeNotifier {
  CustomEmotesStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String builtInPackId = 'brisk_builtin_v1';
  static const String defaultCustomPackId = 'user_custom_emotes';

  static String _encodedAccount(String accountUserId) =>
      Uri.encodeComponent(accountUserId.trim());

  static String storageKeyFor(String accountUserId) =>
      'brisk.acct_prefs.v1.${_encodedAccount(accountUserId)}.custom_emotes';

  static final RegExp _shortcodeTokenRegex = RegExp(r':[a-zA-Z0-9_+-]{1,40}:');

  final Future<SharedPreferences> Function() _prefsProvider;
  final List<CustomEmotePack> _customPacks = <CustomEmotePack>[];
  String _activeAccountId = '';
  int _packSequence = 0;

  String get activeAccountId => _activeAccountId;

  /// All available packs: built-in pack first, followed by user custom packs.
  List<CustomEmotePack> get packs => List<CustomEmotePack>.unmodifiable(
        <CustomEmotePack>[kBriskBuiltInEmotePack, ..._customPacks],
      );

  /// Only the active account's user-defined custom packs.
  List<CustomEmotePack> get customPacks =>
      List<CustomEmotePack>.unmodifiable(_customPacks);

  /// Flattened list of all emotes across built-in and custom packs.
  List<CustomEmote> get allEmotes => List<CustomEmote>.unmodifiable(<CustomEmote>[
        for (final pack in packs) ...pack.emotes,
      ]);

  /// Looks up an emote by shortcode (accepting `:brisk_wave:` or `brisk_wave`).
  /// User custom emotes take precedence over built-in ones on shortcode collision.
  CustomEmote? findByShortcode(String rawShortcode) {
    final normalized = CustomEmote.normalizeShortcode(rawShortcode);
    if (normalized == null) return null;

    for (final pack in _customPacks) {
      for (final emote in pack.emotes) {
        if (emote.shortcode == normalized) return emote;
      }
    }
    for (final emote in kBriskBuiltInEmotePack.emotes) {
      if (emote.shortcode == normalized) return emote;
    }
    return null;
  }

  /// Searches emotes by shortcode or label (case-insensitive).
  List<CustomEmote> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return allEmotes;
    return allEmotes.where((e) {
      return e.shortcode.contains(q) || e.label.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  /// Replaces known `:shortcode:` tokens in [text] with their Unicode fallback.
  String expandShortcodesToUnicode(String text) {
    if (!text.contains(':')) return text;
    return text.replaceAllMapped(_shortcodeTokenRegex, (match) {
      final token = match.group(0)!;
      final emote = findByShortcode(token);
      return emote?.unicodeFallback ?? token;
    });
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  /// Loads custom emote packs for [accountUserId].
  Future<List<CustomEmotePack>> loadForAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    _activeAccountId = trimmed;
    _customPacks.clear();

    if (trimmed.isEmpty) {
      notifyListeners();
      return packs;
    }

    final prefs = await _getPrefs();
    if (prefs == null) {
      notifyListeners();
      return packs;
    }

    final raw = prefs.getString(storageKeyFor(trimmed));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final seenIds = <String>{builtInPackId};
          for (final item in decoded) {
            final pack = CustomEmotePack.fromJson(item);
            if (pack != null && seenIds.add(pack.id)) {
              _customPacks.add(pack);
            }
          }
        }
      } catch (_) {
        // Ignore corrupted JSON safely.
      }
    }

    notifyListeners();
    return packs;
  }

  /// Creates a new custom emote pack for the active account.
  Future<CustomEmotePack> createCustomPack({
    required String name,
    List<CustomEmote> emotes = const <CustomEmote>[],
    String? accountUserId,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Pack name must not be empty.');
    }
    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    _packSequence++;
    final pack = CustomEmotePack(
      id: 'emote_pack_${DateTime.now().microsecondsSinceEpoch}_$_packSequence',
      name: cleanName,
      emotes: emotes,
    );
    _customPacks.add(pack);
    await _persistActive();
    notifyListeners();
    return pack;
  }

  /// Adds or replaces a custom emote in [packId] (creating the default custom
  /// pack if it does not exist yet).
  Future<CustomEmote> addCustomEmote({
    required String shortcode,
    required String label,
    required String unicodeFallback,
    String? assetPath,
    String? mxcUrl,
    String packId = defaultCustomPackId,
    String defaultPackName = 'My Emotes',
    String? accountUserId,
  }) async {
    final normalizedCode = CustomEmote.normalizeShortcode(shortcode);
    if (normalizedCode == null) {
      throw ArgumentError('Invalid shortcode: $shortcode');
    }
    final cleanLabel = label.trim();
    final cleanFallback = unicodeFallback.trim();
    if (cleanLabel.isEmpty || cleanFallback.isEmpty) {
      throw ArgumentError('Label and unicodeFallback must not be empty.');
    }
    if (packId == builtInPackId) {
      throw ArgumentError('Cannot mutate built-in emote pack.');
    }

    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    final emote = CustomEmote(
      shortcode: normalizedCode,
      label: cleanLabel,
      unicodeFallback: cleanFallback,
      assetPath:
          assetPath != null && assetPath.trim().isNotEmpty ? assetPath.trim() : null,
      mxcUrl: mxcUrl != null && mxcUrl.trim().startsWith('mxc://')
          ? mxcUrl.trim()
          : null,
    );

    final idx = _customPacks.indexWhere((p) => p.id == packId);
    if (idx < 0) {
      _customPacks.add(
        CustomEmotePack(
          id: packId,
          name: defaultPackName,
          emotes: <CustomEmote>[emote],
        ),
      );
    } else {
      final existing = _customPacks[idx];
      final updatedEmotes = existing.emotes
          .where((e) => e.shortcode != normalizedCode)
          .toList()
        ..add(emote);
      _customPacks[idx] = existing.copyWith(emotes: updatedEmotes);
    }

    await _persistActive();
    notifyListeners();
    return emote;
  }

  /// Removes a custom emote matching [shortcode] from [packId].
  Future<bool> removeCustomEmote(
    String shortcode, {
    String packId = defaultCustomPackId,
    String? accountUserId,
  }) async {
    final normalizedCode = CustomEmote.normalizeShortcode(shortcode);
    if (normalizedCode == null || packId == builtInPackId) return false;

    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    final idx = _customPacks.indexWhere((p) => p.id == packId);
    if (idx < 0) return false;

    final existing = _customPacks[idx];
    final next =
        existing.emotes.where((e) => e.shortcode != normalizedCode).toList();
    if (next.length == existing.emotes.length) return false;

    _customPacks[idx] = existing.copyWith(emotes: next);
    await _persistActive();
    notifyListeners();
    return true;
  }

  /// Deletes a user custom pack by [packId]. Built-in pack cannot be deleted.
  Future<bool> deleteCustomPack(
    String packId, {
    String? accountUserId,
  }) async {
    if (packId == builtInPackId) return false;
    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    final before = _customPacks.length;
    _customPacks.removeWhere((p) => p.id == packId);
    if (_customPacks.length == before) return false;
    await _persistActive();
    notifyListeners();
    return true;
  }

  /// Removes persisted custom emotes for [accountUserId] only.
  Future<void> removeAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.remove(storageKeyFor(trimmed));
    }
    if (trimmed == _activeAccountId) {
      _customPacks.clear();
      notifyListeners();
    }
  }

  Future<void> _persistActive() async {
    if (_activeAccountId.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    final encoded = jsonEncode(
      _customPacks.map((p) => p.toJson()).toList(growable: false),
    );
    await prefs.setString(storageKeyFor(_activeAccountId), encoded);
  }
}
