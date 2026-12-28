import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Standard Unicode emoji categories mapped directly to `assets/emoji/manifest.json`.
enum BriskEmojiCategory {
  smileys('Smileys & Emotion', 'لبخند و احساسات', LucideIcons.smile),
  people('People & Body', 'افراد و بدن', LucideIcons.hand),
  nature('Animals & Nature', 'طبیعت و حیوانات', LucideIcons.leaf),
  food('Food & Drink', 'خوراک و نوشیدنی', LucideIcons.utensils),
  travel('Travel & Places', 'سفر و مکان‌ها', LucideIcons.plane),
  activities('Activities', 'فعالیت‌ها', LucideIcons.trophy),
  objects('Objects', 'اشیا', LucideIcons.lightbulb),
  symbols('Symbols', 'نمادها', LucideIcons.heart),
  flags('Flags', 'پرچم‌ها', LucideIcons.flag);

  const BriskEmojiCategory(this.labelEn, this.labelFa, this.icon);
  final String labelEn;
  final String labelFa;
  final IconData icon;

  String label(bool isRtl) => isRtl ? labelFa : labelEn;
}

/// One emoji entry from the bundled Microsoft Fluent Emoji catalog.
@immutable
class BriskEmojiEntry {
  const BriskEmojiEntry({
    required this.unicode,
    required this.key,
    required this.name,
    required this.keywords,
    required this.categoryIndex,
    this.skinToneUnicodes,
  });

  /// Standard Unicode representation sent over Matrix so every client matches.
  final String unicode;

  /// Canonical asset filename stem (`assets/emoji/<key>.webp`).
  final String key;

  /// English CLDR short name.
  final String name;

  /// Space-joined lowercase English + optional Persian search keywords.
  final String keywords;

  /// Index into [BriskEmojiCategory.values].
  final int categoryIndex;

  /// Optional 6-element list: `[default, light, mediumLight, medium, mediumDark, dark]`.
  final List<String>? skinToneUnicodes;

  bool get supportsSkinTone =>
      skinToneUnicodes != null && skinToneUnicodes!.length == 6;

  String forSkinTone(int toneIndex) {
    if (!supportsSkinTone) return unicode;
    final clamped = toneIndex.clamp(0, 5);
    return skinToneUnicodes![clamped];
  }
}

/// Skin-tone swatch descriptors (`0 = Default`, `1..5 = Fitzpatrick Light..Dark`).
@immutable
class BriskSkinTone {
  const BriskSkinTone(this.index, this.labelEn, this.labelFa, this.color);
  final int index;
  final String labelEn;
  final String labelFa;
  final Color color;

  String label(bool isRtl) => isRtl ? labelFa : labelEn;
}

const List<BriskSkinTone> kBriskSkinTones = [
  BriskSkinTone(0, 'Default', 'پیش‌فرض', Color(0xFFFFC83D)),
  BriskSkinTone(1, 'Light', 'روشن', Color(0xFFF7D7C4)),
  BriskSkinTone(2, 'Medium-Light', 'روشن متوسط', Color(0xFFD8B094)),
  BriskSkinTone(3, 'Medium', 'متوسط', Color(0xFFBA8D68)),
  BriskSkinTone(4, 'Medium-Dark', 'تیره متوسط', Color(0xFF916143)),
  BriskSkinTone(5, 'Dark', 'تیره', Color(0xFF594033)),
];

/// Converts a Unicode emoji sequence into its canonical Fluent asset key
/// (lowercase hex codepoints separated by `-`, variation selector `U+FE0F` removed).
String canonicalizeEmojiKey(String emoji) {
  final parts = <String>[];
  for (final rune in emoji.runes) {
    if (rune == 0xFE0F) continue;
    parts.add(rune.toRadixString(16));
  }
  return parts.join('-');
}

/// Curated Persian search keywords indexed by canonical English keyword / name fragments
/// so Persian-speaking users can search naturally in the in-app picker.
const Map<String, List<String>> _kPersianKeywordsByEnglish = {
  'smile': ['لبخند', 'خنده', 'شاد', 'خوشحال'],
  'grin': ['خنده', 'لبخند', 'نیش'],
  'laugh': ['خنده', 'قهقهه', 'شوخی'],
  'joy': ['خنده', 'اشک شوق', 'شاد'],
  'cry': ['گریه', 'اشک', 'غم'],
  'sad': ['ناراحت', 'غمگین', 'غم'],
  'angry': ['عصبانی', 'خشم', 'قهر'],
  'love': ['عشق', 'قلب', 'دوست'],
  'heart': ['قلب', 'عشق', 'دوست'],
  'kiss': ['بوس', 'بوسه', 'عشق'],
  'hug': ['بغل', 'آغوش'],
  'think': ['فکر', 'تفکر', 'تامل'],
  'wink': ['چشمک'],
  'cool': ['باحال', 'عینک', 'خفن'],
  'sleep': ['خواب', 'خسته'],
  'tired': ['خسته'],
  'sick': ['مریض', 'بیمار'],
  'party': ['جشن', 'مهمانی', 'تولد', 'تبریک'],
  'celebration': ['جشن', 'تبریک'],
  'birthday': ['تولد', 'کیک'],
  'thumbs up': ['لایک', 'آفرین', 'تایید', 'اوکی', 'خوب'],
  'thumbs down': ['دیسلایک', 'بد', 'رد'],
  'clap': ['دست', 'تشویق', 'آفرین'],
  'pray': ['دعا', 'ممنون', 'مرسی', 'خواهش'],
  'wave': ['سلام', 'خداحافظ', 'بای'],
  'hand': ['دست'],
  'ok': ['اوکی', 'تایید', 'خوب'],
  'fire': ['آتش', 'داغ', 'خفن', 'عالی'],
  'star': ['ستاره', 'عالی'],
  'sparkle': ['درخشش', 'اکلیل', 'زیبا'],
  'rocket': ['موشک', 'راکت', 'سریع', 'پرواز'],
  'check': ['تیک', 'تایید', 'درست'],
  'cross': ['ضربدر', 'غلط', 'خیر'],
  'warning': ['هشدار', 'خطر', 'اخطار'],
  'lock': ['قفل', 'امنیت', 'رمز'],
  'key': ['کلید', 'رمز'],
  'phone': ['تلفن', 'تماس', 'گوشی', 'موبایل'],
  'camera': ['دوربین', 'عکس'],
  'video': ['ویدیو', 'فیلم'],
  'music': ['موسیقی', 'آهنگ', 'موزیک'],
  'book': ['کتاب', 'مطالعه'],
  'laptop': ['لپتاپ', 'کامپیوتر', 'برنامه'],
  'computer': ['کامپیوتر', 'رایانه'],
  'coffee': ['قهوه', 'کافه'],
  'tea': ['چای'],
  'pizza': ['پیتزا', 'غذا'],
  'burger': ['برگر', 'همبرگر', 'غذا'],
  'cake': ['کیک', 'شیرینی', 'تولد'],
  'sun': ['خورشید', 'آفتاب', 'روز'],
  'moon': ['ماه', 'شب'],
  'rain': ['باران', 'ابر'],
  'snow': ['برف', 'سرد', 'زمستان'],
  'flower': ['گل', 'بهار'],
  'tree': ['درخت', 'طبیعت'],
  'cat': ['گربه', 'پیشی'],
  'dog': ['سگ'],
  'car': ['ماشین', 'خودرو'],
  'airplane': ['هواپیما', 'سفر', 'پرواز'],
  'home': ['خانه', 'خونه'],
  'money': ['پول', 'دلار', 'مالی'],
  'gift': ['هدیه', 'کادو'],
  'idea': ['ایده', 'لامپ'],
  'bulb': ['ایده', 'لامپ'],
  'clock': ['ساعت', 'زمان', 'وقت'],
  'calendar': ['تقویم', 'تاریخ'],
  'mail': ['ایمیل', 'نامه', 'پیام'],
  'eyes': ['چشم', 'نگاه'],
  'muscle': ['بازو', 'قوی', 'قدرت'],
  'crown': ['تاج', 'شاه'],
  'iran': ['ایران', 'پرچم'],
};

/// Singleton loader & fast lookup index for the bundled Microsoft Fluent Emoji catalog.
class BriskEmojiCatalog extends ChangeNotifier {
  BriskEmojiCatalog._();

  static final BriskEmojiCatalog instance = BriskEmojiCatalog._();

  bool _loaded = false;
  Future<void>? _loadingFuture;

  List<BriskEmojiEntry> _entries = const [];
  List<List<BriskEmojiEntry>> _byCategory = const [];
  final Map<String, String> _keyToAsset = {};
  final Set<String> _knownKeys = {};
  final Map<String, BriskEmojiEntry> _keyToEntry = {};
  int _maxRuneLength = 1;

  bool get isLoaded => _loaded;
  List<BriskEmojiEntry> get entries => _entries;
  Set<String> get knownKeys => _knownKeys;
  int get maxRuneLength => _maxRuneLength;

  /// Ensures `assets/emoji/manifest.json` is loaded once (non-blocking & idempotent).
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadingFuture ??= _loadFromBundle();
  }

  Future<void> _loadFromBundle() async {
    try {
      final raw = await rootBundle.loadString('assets/emoji/manifest.json');
      loadFromManifestJson(raw);
    } catch (e) {
      debugPrint('[BriskEmojiCatalog] failed to load manifest: $e');
    } finally {
      _loadingFuture = null;
    }
  }

  /// Parses the compact JSON manifest directly (also usable in unit tests).
  void loadFromManifestJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final rawEntries = (decoded['e'] as List<dynamic>? ?? const []);

    final parsed = <BriskEmojiEntry>[];
    final byCat = List.generate(
      BriskEmojiCategory.values.length,
      (_) => <BriskEmojiEntry>[],
    );
    _keyToAsset.clear();
    _knownKeys.clear();
    _keyToEntry.clear();
    var maxLen = 1;

    for (final row in rawEntries) {
      if (row is! List || row.length < 5) continue;
      final unicode = row[0] as String;
      final key = row[1] as String;
      final name = row[2] as String;
      final baseKw = (row[3] as String?) ?? '';
      final catIdx = (row[4] as int).clamp(0, BriskEmojiCategory.values.length - 1);
      final rawTones = row.length > 5 && row[5] is List
          ? (row[5] as List).cast<String>()
          : null;

      // Enrich keywords with Persian equivalents for fast bilingual search.
      final extraFa = <String>{};
      final lowerName = name.toLowerCase();
      final searchBlob = '$lowerName $baseKw';
      for (final pair in _kPersianKeywordsByEnglish.entries) {
        if (searchBlob.contains(pair.key)) {
          extraFa.addAll(pair.value);
        }
      }
      final keywords = extraFa.isEmpty
          ? baseKw
          : '$baseKw ${extraFa.join(' ')}'.trim();

      final entry = BriskEmojiEntry(
        unicode: unicode,
        key: key,
        name: name,
        keywords: keywords,
        categoryIndex: catIdx,
        skinToneUnicodes: rawTones,
      );
      parsed.add(entry);
      byCat[catIdx].add(entry);

      final assetPath = 'assets/emoji/$key.webp';
      _knownKeys.add(key);
      _keyToAsset[key] = assetPath;
      _keyToEntry[key] = entry;
      final runeCount = _keyCodepointCount(key);
      if (runeCount > maxLen) maxLen = runeCount;

      if (rawTones != null) {
        for (final toneGlyph in rawTones) {
          final toneKey = canonicalizeEmojiKey(toneGlyph);
          if (toneKey.isEmpty) continue;
          _knownKeys.add(toneKey);
          _keyToAsset[toneKey] = 'assets/emoji/$toneKey.webp';
          _keyToEntry.putIfAbsent(toneKey, () => entry);
          final tLen = _keyCodepointCount(toneKey);
          if (tLen > maxLen) maxLen = tLen;
        }
      }
    }

    _entries = List.unmodifiable(parsed);
    _byCategory = List.unmodifiable(byCat.map(List<BriskEmojiEntry>.unmodifiable));
    _maxRuneLength = maxLen;
    _loaded = true;
    notifyListeners();
  }

  static int _keyCodepointCount(String key) {
    var count = 1;
    for (var i = 0; i < key.length; i++) {
      if (key.codeUnitAt(i) == 0x2D) count++; // '-'
    }
    return count;
  }

  /// Returns all entries in [category].
  List<BriskEmojiEntry> entriesForCategory(BriskEmojiCategory category) {
    if (!_loaded || category.index >= _byCategory.length) return const [];
    return _byCategory[category.index];
  }

  /// Returns the bundled WebP asset path for [emoji] (or `null` if unmapped).
  String? assetPathForGlyph(String emoji) {
    if (!_loaded || emoji.isEmpty) return null;
    final key = canonicalizeEmojiKey(emoji);
    return _keyToAsset[key];
  }

  /// Returns the bundled WebP asset path for a pre-canonicalized [key].
  String? assetPathForKey(String key) => _keyToAsset[key];

  /// Returns catalog metadata for [emoji], matching base or any skin-tone variant.
  BriskEmojiEntry? entryForGlyph(String emoji) {
    if (!_loaded || emoji.isEmpty) return null;
    return _keyToEntry[canonicalizeEmojiKey(emoji)];
  }

  /// Searches the full catalog by English CLDR name, English keywords, or Persian keywords.
  List<BriskEmojiEntry> search(String query, {int limit = 120}) {
    final trimmed = query.trim().toLowerCase();
    if (!_loaded || trimmed.isEmpty) return const [];
    final tokens = trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return const [];

    final prefixMatches = <BriskEmojiEntry>[];
    final otherMatches = <BriskEmojiEntry>[];

    for (final entry in _entries) {
      final nameLower = entry.name.toLowerCase();
      var allHit = true;
      for (final tok in tokens) {
        if (!nameLower.contains(tok) && !entry.keywords.contains(tok)) {
          allHit = false;
          break;
        }
      }
      if (!allHit) continue;
      if (nameLower.startsWith(tokens.first)) {
        prefixMatches.add(entry);
      } else {
        otherMatches.add(entry);
      }
      if (prefixMatches.length >= limit) break;
    }

    if (prefixMatches.length >= limit) {
      return prefixMatches.take(limit).toList(growable: false);
    }
    return [
      ...prefixMatches,
      ...otherMatches.take(limit - prefixMatches.length),
    ];
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    _loadingFuture = null;
    _entries = const [];
    _byCategory = const [];
    _keyToAsset.clear();
    _knownKeys.clear();
    _keyToEntry.clear();
    _maxRuneLength = 1;
  }
}
