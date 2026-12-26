import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../../services/sticker_store.dart';
import 'motion.dart';

/// Docked right-side Emoji & Stickers expression panel for Brisk.
class ExpressionPanel extends StatefulWidget {
  const ExpressionPanel({
    super.key,
    required this.onSelectEmoji,
    required this.onSelectSticker,
    this.onSendStickerFile,
    this.stickerStore,
    this.onClose,
    this.animationsEnabled = true,
    this.reserveTrafficLightSpace = false,
  });

  final ValueChanged<String> onSelectEmoji;
  final ValueChanged<String> onSelectSticker;
  final void Function(String filePath, String filename, String mimeType)? onSendStickerFile;
  final StickerPackStore? stickerStore;
  final VoidCallback? onClose;
  final bool animationsEnabled;
  final bool reserveTrafficLightSpace;

  @override
  State<ExpressionPanel> createState() => _ExpressionPanelState();
}

enum _ExpressionTab { emoji, stickers }

enum _EmojiCategory {
  recent('Recent', Icons.schedule_rounded),
  smileys('Emoji & People', Icons.sentiment_satisfied_alt_rounded),
  nature('Animals & Nature', Icons.eco_rounded),
  food('Food & Activity', Icons.lunch_dining_rounded),
  objects('Objects & Dev', Icons.lightbulb_outline_rounded),
  symbols('Symbols', Icons.bolt_rounded),
  gestures('Gestures', Icons.thumb_up_outlined),
  hearts('Hearts', Icons.favorite_border_rounded);

  const _EmojiCategory(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _JumpButtonSpec {
  const _JumpButtonSpec({
    required this.id,
    required this.category,
    required this.icon,
    required this.activeIcon,
    required this.tooltip,
    this.targetEmoji,
  });

  final String id;
  final _EmojiCategory category;
  final IconData icon;
  final IconData activeIcon;
  final String tooltip;
  final String? targetEmoji;
}

/// Inline category jump icons positioned beneath the Search pill:
/// hearts, thumbs up, party, smile, burger, bulb, bolt.
const List<_JumpButtonSpec> _inlineJumpButtons = [
  _JumpButtonSpec(
    id: 'hearts',
    category: _EmojiCategory.hearts,
    icon: Icons.favorite_border_rounded,
    activeIcon: Icons.favorite_rounded,
    tooltip: 'Hearts',
  ),
  _JumpButtonSpec(
    id: 'gestures',
    category: _EmojiCategory.gestures,
    icon: Icons.thumb_up_outlined,
    activeIcon: Icons.thumb_up_rounded,
    tooltip: 'Gestures',
  ),
  _JumpButtonSpec(
    id: 'celebration',
    category: _EmojiCategory.symbols,
    icon: Icons.celebration_outlined,
    activeIcon: Icons.celebration_rounded,
    tooltip: 'Celebrations',
    targetEmoji: '🎉',
  ),
  _JumpButtonSpec(
    id: 'smileys',
    category: _EmojiCategory.smileys,
    icon: Icons.sentiment_satisfied_outlined,
    activeIcon: Icons.sentiment_satisfied_rounded,
    tooltip: 'Emoji & People',
  ),
  _JumpButtonSpec(
    id: 'food',
    category: _EmojiCategory.food,
    icon: Icons.lunch_dining_outlined,
    activeIcon: Icons.lunch_dining_rounded,
    tooltip: 'Food & Activity',
  ),
  _JumpButtonSpec(
    id: 'objects',
    category: _EmojiCategory.objects,
    icon: Icons.lightbulb_outline_rounded,
    activeIcon: Icons.lightbulb_rounded,
    tooltip: 'Objects & Dev',
  ),
  _JumpButtonSpec(
    id: 'symbols',
    category: _EmojiCategory.symbols,
    icon: Icons.bolt_rounded,
    activeIcon: Icons.bolt_rounded,
    tooltip: 'Symbols',
  ),
];

class _EmojiEntry {
  const _EmojiEntry(this.emoji, this.label, this.keywords);
  final String emoji;
  final String label;
  final String keywords;

  bool matches(String lowerQuery) =>
      emoji == lowerQuery ||
      label.toLowerCase().contains(lowerQuery) ||
      keywords.contains(lowerQuery);
}

const Map<_EmojiCategory, List<_EmojiEntry>> _emojiCatalog = {
  _EmojiCategory.smileys: [
    _EmojiEntry('😀', 'Grinning Face', 'smile happy grin joy cheerful'),
    _EmojiEntry('😃', 'Big Smile', 'happy smile excited open joy'),
    _EmojiEntry('😄', 'Smiling Eyes', 'happy laugh joy grin cheerful'),
    _EmojiEntry('😁', 'Beaming Face', 'grin teeth happy proud cheese'),
    _EmojiEntry('😅', 'Sweat Smile', 'phew relief awkward nervous oops'),
    _EmojiEntry('😂', 'Tears of Joy', 'laugh lol funny crying haha'),
    _EmojiEntry('🤣', 'ROFL', 'laugh rolling floor funny lmao'),
    _EmojiEntry('😊', 'Blushing Smile', 'warm happy cute shy pleased'),
    _EmojiEntry('😇', 'Halo Smile', 'angel innocent good blessed'),
    _EmojiEntry('🙂', 'Slight Smile', 'okay fine nice polite smile'),
    _EmojiEntry('😉', 'Wink', 'wink playful flirt hint'),
    _EmojiEntry('😌', 'Relieved', 'calm peaceful zen chill relaxed'),
    _EmojiEntry('😍', 'Heart Eyes', 'love adore crush amazed'),
    _EmojiEntry('🥰', 'Smiling Hearts', 'love warm adore sweet affectionate'),
    _EmojiEntry('😘', 'Blowing Kiss', 'kiss love thanks muah'),
    _EmojiEntry('😋', 'Yummy', 'tasty delicious food yum'),
    _EmojiEntry('😎', 'Sunglasses', 'cool nice shades chill awesome'),
    _EmojiEntry('🤓', 'Nerd Face', 'smart glasses geek coding dev'),
    _EmojiEntry('🤩', 'Star Struck', 'wow amazed hype excited star'),
    _EmojiEntry('🥳', 'Party Face', 'celebrate birthday congrats yay'),
    _EmojiEntry('😏', 'Smirk', 'sly clever confident smug'),
    _EmojiEntry('🤔', 'Thinking', 'hmm wonder curious think idea'),
    _EmojiEntry('🤨', 'Raised Eyebrow', 'skeptical doubt sus really'),
    _EmojiEntry('😐', 'Neutral Face', 'meh blank flat expressionless'),
    _EmojiEntry('😑', 'Deadpan', 'blank unimpressed silent'),
    _EmojiEntry('🙄', 'Eye Roll', 'annoyed whatever sigh'),
    _EmojiEntry('😴', 'Sleeping', 'sleepy tired zzz nap bed'),
    _EmojiEntry('🤤', 'Drooling', 'want hungry craving yum'),
    _EmojiEntry('😮', 'Surprised', 'oh wow shocked gasp'),
    _EmojiEntry('😲', 'Astonished', 'shocked amazed omg whoa'),
    _EmojiEntry('😳', 'Flushed', 'embarrassed shy awkward oops'),
    _EmojiEntry('🥺', 'Pleading', 'please cute puppy eyes soft'),
    _EmojiEntry('😢', 'Crying', 'sad tear upset hurt'),
    _EmojiEntry('😭', 'Loudly Crying', 'sob sad emotional drama'),
    _EmojiEntry('😤', 'Triumph', 'huff proud determined steam'),
    _EmojiEntry('🤯', 'Mind Blown', 'explode amazed insane genius'),
    _EmojiEntry('🫠', 'Melting Face', 'hot shy awkward overwhelmed'),
    _EmojiEntry('🫡', 'Saluting Face', 'respect yes sir ack copy'),
    _EmojiEntry('🤭', 'Hand Over Mouth', 'oops giggle secret shy'),
    _EmojiEntry('🤫', 'Shushing Face', 'quiet secret shh hush'),
  ],
  _EmojiCategory.nature: [
    _EmojiEntry('🐶', 'Dog Face', 'puppy pet dog cute animal'),
    _EmojiEntry('🐱', 'Cat Face', 'kitty pet cat meow animal'),
    _EmojiEntry('🦊', 'Fox', 'fox clever orange animal'),
    _EmojiEntry('🐻', 'Bear', 'bear cozy hug animal'),
    _EmojiEntry('🐼', 'Panda', 'panda cute bamboo animal'),
    _EmojiEntry('🐨', 'Koala', 'koala cute sleepy animal'),
    _EmojiEntry('🦁', 'Lion', 'lion king brave animal'),
    _EmojiEntry('🐯', 'Tiger', 'tiger fierce stripe animal'),
    _EmojiEntry('🐸', 'Frog', 'frog ribbit green animal'),
    _EmojiEntry('🐧', 'Penguin', 'penguin linux cold cute bird'),
    _EmojiEntry('🦉', 'Owl', 'owl night wise bird'),
    _EmojiEntry('🦋', 'Butterfly', 'butterfly pretty spring insect'),
    _EmojiEntry('🐝', 'Honeybee', 'bee buzz honey nature'),
    _EmojiEntry('🐙', 'Octopus', 'octopus ocean tentacles sea'),
    _EmojiEntry('🐬', 'Dolphin', 'dolphin ocean smart sea'),
    _EmojiEntry('🌸', 'Cherry Blossom', 'flower pink spring sakura'),
    _EmojiEntry('🌹', 'Rose', 'flower red romance love'),
    _EmojiEntry('🌻', 'Sunflower', 'flower yellow bright sun'),
    _EmojiEntry('🌿', 'Herb', 'plant leaf green fresh nature'),
    _EmojiEntry('🍀', 'Four Leaf Clover', 'luck green fortune nature'),
    _EmojiEntry('🌙', 'Crescent Moon', 'night sleep moon calm dark'),
    _EmojiEntry('☀️', 'Sun', 'sunny bright day morning warm'),
    _EmojiEntry('🌈', 'Rainbow', 'color sky hope bright'),
    _EmojiEntry('🌊', 'Wave', 'ocean sea water surf calm'),
  ],
  _EmojiCategory.food: [
    _EmojiEntry('☕', 'Coffee', 'coffee cafe espresso morning break'),
    _EmojiEntry('🍵', 'Tea', 'tea matcha green warm calm'),
    _EmojiEntry('🧋', 'Bubble Tea', 'boba tea sweet drink'),
    _EmojiEntry('🥂', 'Clinking Glasses', 'cheers toast celebrate drink'),
    _EmojiEntry('🍕', 'Pizza', 'pizza food slice dinner'),
    _EmojiEntry('🍔', 'Burger', 'burger food lunch fast'),
    _EmojiEntry('🍟', 'Fries', 'fries snack food potato'),
    _EmojiEntry('🌮', 'Taco', 'taco mexican food lunch'),
    _EmojiEntry('🍣', 'Sushi', 'sushi food rice fish'),
    _EmojiEntry('🍜', 'Ramen', 'noodles soup warm food'),
    _EmojiEntry('🥐', 'Croissant', 'bread bakery breakfast pastry'),
    _EmojiEntry('🍩', 'Donut', 'sweet snack dessert treat'),
    _EmojiEntry('🍰', 'Cake', 'birthday dessert party sweet'),
    _EmojiEntry('🍦', 'Ice Cream', 'sweet cold dessert cone'),
    _EmojiEntry('🍎', 'Red Apple', 'fruit fresh healthy apple'),
    _EmojiEntry('🍓', 'Strawberry', 'fruit berry sweet red'),
    _EmojiEntry('🥑', 'Avocado', 'fruit green healthy toast'),
    _EmojiEntry('⚽', 'Soccer Ball', 'sport football game play'),
    _EmojiEntry('🏀', 'Basketball', 'sport hoops game play'),
    _EmojiEntry('🎾', 'Tennis', 'sport ball racket play'),
    _EmojiEntry('🎮', 'Video Game', 'gaming controller play gg'),
    _EmojiEntry('🎧', 'Headphones', 'music audio listen focus'),
    _EmojiEntry('🎯', 'Bullseye', 'goal target focus exact hit'),
    _EmojiEntry('🏆', 'Trophy', 'win champion reward gg prize'),
  ],
  _EmojiCategory.objects: [
    _EmojiEntry('💻', 'Laptop', 'code dev computer work mac'),
    _EmojiEntry('⌨️', 'Keyboard', 'type code dev keys'),
    _EmojiEntry('🖥️', 'Desktop', 'monitor screen work mac'),
    _EmojiEntry('📱', 'Phone', 'mobile device call chat'),
    _EmojiEntry('🛠️', 'Tools', 'fix repair build dev wrench'),
    _EmojiEntry('🔧', 'Wrench', 'fix config tool adjust'),
    _EmojiEntry('⚙️', 'Gear', 'settings config system engine'),
    _EmojiEntry('🐛', 'Bug', 'bug error issue debug code'),
    _EmojiEntry('🔍', 'Magnifying Glass', 'search inspect find debug'),
    _EmojiEntry('🧪', 'Test Tube', 'test experiment qa lab'),
    _EmojiEntry('📦', 'Package', 'ship build release deploy box'),
    _EmojiEntry('🚀', 'Rocket', 'launch ship fast deploy go'),
    _EmojiEntry('🛫', 'Departure', 'deploy launch takeoff ship'),
    _EmojiEntry('📝', 'Memo', 'note write doc plan list'),
    _EmojiEntry('📌', 'Pushpin', 'pin save important mark'),
    _EmojiEntry('📎', 'Paperclip', 'attach file link doc'),
    _EmojiEntry('🔒', 'Locked', 'secure privacy e2ee lock safe'),
    _EmojiEntry('🔑', 'Key', 'auth password access token key'),
    _EmojiEntry('💡', 'Light Bulb', 'idea smart tip insight'),
    _EmojiEntry('⏱️', 'Stopwatch', 'time fast timer brisk speed'),
    _EmojiEntry('📅', 'Calendar', 'date schedule meeting plan'),
    _EmojiEntry('📊', 'Bar Chart', 'metrics stats analytics data'),
    _EmojiEntry('🔔', 'Bell', 'notify alert ping reminder'),
    _EmojiEntry('🎁', 'Gift', 'present reward surprise'),
  ],
  _EmojiCategory.symbols: [
    _EmojiEntry('✨', 'Sparkles', 'magic clean shiny new polish'),
    _EmojiEntry('🔥', 'Fire', 'hot lit awesome hype fast'),
    _EmojiEntry('⚡', 'Lightning', 'fast brisk energy bolt instant'),
    _EmojiEntry('💥', 'Collision', 'boom impact wow pop'),
    _EmojiEntry('🎉', 'Party Popper', 'celebrate congrats yay launch'),
    _EmojiEntry('🎊', 'Confetti', 'celebrate party win yay'),
    _EmojiEntry('🎈', 'Balloon', 'celebrate party birthday'),
    _EmojiEntry('💯', 'Hundred', 'perfect exact agreed 100'),
    _EmojiEntry('✅', 'Check Mark', 'done yes approved ok complete'),
    _EmojiEntry('☑️', 'Check Box', 'done task check yes'),
    _EmojiEntry('❌', 'Cross Mark', 'no wrong cancel error fail'),
    _EmojiEntry('⚠️', 'Warning', 'alert caution care notice'),
    _EmojiEntry('ℹ️', 'Info', 'information note detail help'),
    _EmojiEntry('❓', 'Question Mark', 'what ask help why'),
    _EmojiEntry('❗', 'Exclamation', 'important alert notice'),
    _EmojiEntry('💬', 'Speech Bubble', 'chat message talk reply'),
    _EmojiEntry('💭', 'Thought Bubble', 'think idea mind'),
    _EmojiEntry('👀', 'Eyes', 'look lgtm watch see review'),
    _EmojiEntry('⭐', 'Star', 'favorite best rating bookmark'),
    _EmojiEntry('🌟', 'Glowing Star', 'shine bright great awesome'),
    _EmojiEntry('♻️', 'Recycle', 'repeat refresh loop green'),
    _EmojiEntry('➕', 'Plus', 'add new more create'),
    _EmojiEntry('🔄', 'Refresh', 'sync reload retry update'),
    _EmojiEntry('🏁', 'Chequered Flag', 'finish done race end'),
  ],
  _EmojiCategory.gestures: [
    _EmojiEntry('👋', 'Waving Hand', 'hello hi bye wave greeting'),
    _EmojiEntry('🤚', 'Raised Back Hand', 'stop wait hold hand'),
    _EmojiEntry('✋', 'Raised Hand', 'highfive stop hey hand'),
    _EmojiEntry('👌', 'OK Hand', 'ok perfect nice fine good'),
    _EmojiEntry('🤌', 'Pinched Fingers', 'chef kiss exact italian'),
    _EmojiEntry('✌️', 'Victory', 'peace two win gg chill'),
    _EmojiEntry('🤞', 'Crossed Fingers', 'luck hope wish fingers'),
    _EmojiEntry('🤟', 'Love You', 'ily rock gesture love'),
    _EmojiEntry('🤘', 'Rock On', 'metal cool party rock'),
    _EmojiEntry('🤙', 'Call Me', 'shaka chill call relaxed'),
    _EmojiEntry('👍', 'Thumbs Up', 'like approve yes agree good ok'),
    _EmojiEntry('👎', 'Thumbs Down', 'dislike no bad disagree'),
    _EmojiEntry('👏', 'Clapping', 'applause bravo congrats clap'),
    _EmojiEntry('🙌', 'Raised Hands', 'yay praise hooray celebrate'),
    _EmojiEntry('👐', 'Open Hands', 'hug jazz open welcome'),
    _EmojiEntry('🤝', 'Handshake', 'deal agreed partner welcome'),
    _EmojiEntry('🙏', 'Folded Hands', 'thanks please appreciate pray'),
    _EmojiEntry('💪', 'Flexed Bicep', 'strong power gym push'),
    _EmojiEntry('🫶', 'Heart Hands', 'love thanks support care'),
    _EmojiEntry('👊', 'Fist Bump', 'bump respect bro deal'),
    _EmojiEntry('👈', 'Point Left', 'left back look'),
    _EmojiEntry('👉', 'Point Right', 'right next look'),
    _EmojiEntry('👆', 'Point Up', 'up above this'),
    _EmojiEntry('👇', 'Point Down', 'down below check'),
  ],
  _EmojiCategory.hearts: [
    _EmojiEntry('❤️', 'Red Heart', 'love heart like warm'),
    _EmojiEntry('🧡', 'Orange Heart', 'love orange warm friendly'),
    _EmojiEntry('💛', 'Yellow Heart', 'love yellow friendship happy'),
    _EmojiEntry('💚', 'Green Heart', 'love green nature emerald'),
    _EmojiEntry('💙', 'Blue Heart', 'love blue ocean trust'),
    _EmojiEntry('💜', 'Purple Heart', 'love purple violet sweet'),
    _EmojiEntry('🩷', 'Pink Heart', 'love pink soft cute'),
    _EmojiEntry('🤍', 'White Heart', 'love white pure minimal'),
    _EmojiEntry('🖤', 'Black Heart', 'love black dark mood'),
    _EmojiEntry('🤎', 'Brown Heart', 'love brown warm coffee'),
    _EmojiEntry('💔', 'Broken Heart', 'sad break hurt miss'),
    _EmojiEntry('❣️', 'Heart Exclamation', 'love emphatic yes'),
    _EmojiEntry('💕', 'Two Hearts', 'love cute pair affection'),
    _EmojiEntry('💞', 'Revolving Hearts', 'love care spinning sweet'),
    _EmojiEntry('💓', 'Beating Heart', 'love pulse excited'),
    _EmojiEntry('💗', 'Growing Heart', 'love happy growing'),
    _EmojiEntry('💖', 'Sparkling Heart', 'love sparkle bright'),
    _EmojiEntry('💘', 'Cupid Heart', 'love arrow crush'),
    _EmojiEntry('💝', 'Ribbon Heart', 'love gift sweet'),
    _EmojiEntry('❤️‍🔥', 'Heart on Fire', 'passion intense love'),
    _EmojiEntry('💟', 'Heart Decoration', 'love card symbol'),
    _EmojiEntry('♥️', 'Heart Suit', 'love card heart'),
    _EmojiEntry('🩵', 'Light Blue Heart', 'love sky calm soft'),
    _EmojiEntry('🩶', 'Grey Heart', 'love subtle neutral'),
  ],
};

final Map<String, String> _emojiLabels = {
  for (final entries in _emojiCatalog.values)
    for (final entry in entries) entry.emoji: entry.label,
};

class _ExpressionPanelState extends State<ExpressionPanel> {
  static const String _recentPrefsKey = 'recent_emojis';
  static const int _maxRecent = 16;
  static const int _emojiCrossAxisCount = 8;
  static const double _tileSize = 32;
  static const double _tileSpacing = 2;
  static const double _gridHorizontalPadding = 8;
  static const double _sectionHeaderHeight = 24;
  static const double _sectionBottomGap = 6;
  static const double _gridTopPadding = 4;
  static const double _floatingPillClearance = 56;

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _emojiScrollController = ScrollController();

  _ExpressionTab _tab = _ExpressionTab.emoji;
  _EmojiCategory _activeCategory = _EmojiCategory.smileys;
  String _activeJumpId = 'smileys';
  String _searchQuery = '';
  String _activePackFilter = 'all';
  List<String> _recentEmojis = [];
  bool _programmaticScroll = false;
  bool _importingStickers = false;

  StickerPackStore get _store => widget.stickerStore ?? StickerPackStore.instance;

  @override
  void initState() {
    super.initState();
    _emojiScrollController.addListener(_handleEmojiScroll);
    _loadRecentEmojis();
    unawaited(_store.load());
  }

  @override
  void didUpdateWidget(covariant ExpressionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stickerStore != widget.stickerStore) {
      unawaited(_store.load());
    }
  }

  @override
  void dispose() {
    _emojiScrollController.removeListener(_handleEmojiScroll);
    _emojiScrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRecentEmojis() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_recentPrefsKey);
      if (!mounted || stored == null || stored.isEmpty) return;
      setState(() {
        _recentEmojis = stored.take(_maxRecent).toList(growable: false);
        _activeCategory = _EmojiCategory.recent;
      });
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. widget tests).
    }
  }

  Future<void> _persistRecentEmojis(List<String> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentPrefsKey, items);
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable (e.g. widget tests).
    }
  }

  void _selectEmoji(String emoji) {
    widget.onSelectEmoji(emoji);
    final next = <String>[
      emoji,
      ..._recentEmojis.where((item) => item != emoji),
    ].take(_maxRecent).toList(growable: false);
    setState(() {
      _recentEmojis = next;
    });
    unawaited(_persistRecentEmojis(next));
  }

  List<_EmojiCategory> _visibleSections() {
    return [
      if (_recentEmojis.isNotEmpty) _EmojiCategory.recent,
      _EmojiCategory.smileys,
      _EmojiCategory.nature,
      _EmojiCategory.food,
      _EmojiCategory.objects,
      _EmojiCategory.symbols,
      _EmojiCategory.gestures,
      _EmojiCategory.hearts,
    ];
  }

  double _sectionHeight(int itemCount) {
    if (itemCount == 0) return 0;
    final rows = (itemCount / _emojiCrossAxisCount).ceil();
    final gridHeight = rows * _tileSize + (rows - 1) * _tileSpacing;
    return _sectionHeaderHeight + gridHeight + _sectionBottomGap;
  }

  Map<_EmojiCategory, double> _computeSectionOffsets() {
    final offsets = <_EmojiCategory, double>{};
    double cursor = _gridTopPadding;
    for (final cat in _visibleSections()) {
      offsets[cat] = cursor;
      final count = cat == _EmojiCategory.recent
          ? _recentEmojis.length
          : _emojiCatalog[cat]!.length;
      cursor += _sectionHeight(count);
    }
    return offsets;
  }

  double _offsetForJump(_JumpButtonSpec spec) {
    final offsets = _computeSectionOffsets();
    final base = offsets[spec.category] ?? 0;
    if (spec.targetEmoji == null) return base;
    final entries = _emojiCatalog[spec.category];
    if (entries == null) return base;
    final idx = entries.indexWhere((e) => e.emoji == spec.targetEmoji);
    if (idx < 0) return base;
    final row = idx ~/ _emojiCrossAxisCount;
    return base + _sectionHeaderHeight + row * (_tileSize + _tileSpacing);
  }

  String _jumpIdForCategory(_EmojiCategory category) {
    return switch (category) {
      _EmojiCategory.hearts => 'hearts',
      _EmojiCategory.gestures => 'gestures',
      _EmojiCategory.smileys => 'smileys',
      _EmojiCategory.nature => 'smileys',
      _EmojiCategory.food => 'food',
      _EmojiCategory.objects => 'objects',
      _EmojiCategory.symbols => 'symbols',
      _EmojiCategory.recent => 'smileys',
    };
  }

  void _handleEmojiScroll() {
    if (_programmaticScroll || _searchQuery.isNotEmpty || !_emojiScrollController.hasClients) {
      return;
    }
    final offset = _emojiScrollController.offset;
    final offsets = _computeSectionOffsets();
    _EmojiCategory current = _visibleSections().first;
    for (final entry in offsets.entries) {
      if (offset + 12 >= entry.value) {
        current = entry.key;
      }
    }
    final jumpId = _jumpIdForCategory(current);
    if ((current != _activeCategory || jumpId != _activeJumpId) && mounted) {
      setState(() {
        _activeCategory = current;
        _activeJumpId = jumpId;
      });
    }
  }

  void _jumpToCategory(_EmojiCategory category, {String? jumpId, String? targetEmoji}) {
    final targetCategory = category == _EmojiCategory.recent && _recentEmojis.isEmpty
        ? _EmojiCategory.smileys
        : category;
    final resolvedJumpId = jumpId ?? _jumpIdForCategory(targetCategory);

    final needsSwitchTab = _tab != _ExpressionTab.emoji;
    final needsClearSearch = _searchQuery.isNotEmpty;

    if (needsClearSearch) {
      _searchController.clear();
    }

    setState(() {
      _tab = _ExpressionTab.emoji;
      _searchQuery = '';
      _activeCategory = targetCategory;
      _activeJumpId = resolvedJumpId;
    });

    double targetOffsetCalc() {
      if (targetEmoji != null) {
        return _offsetForJump(
          _JumpButtonSpec(
            id: resolvedJumpId,
            category: targetCategory,
            icon: Icons.circle,
            activeIcon: Icons.circle,
            tooltip: '',
            targetEmoji: targetEmoji,
          ),
        );
      }
      final offsets = _computeSectionOffsets();
      return offsets[targetCategory] ?? 0;
    }

    if (needsSwitchTab || needsClearSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToOffset(targetOffsetCalc());
      });
      return;
    }

    _scrollToOffset(targetOffsetCalc());
  }

  void _scrollToOffset(double rawTarget) {
    if (!_emojiScrollController.hasClients) return;
    final maxExtent = _emojiScrollController.position.maxScrollExtent;
    final clamped = rawTarget.clamp(0.0, maxExtent);

    if (!widget.animationsEnabled) {
      _emojiScrollController.jumpTo(clamped);
      return;
    }

    _programmaticScroll = true;
    _emojiScrollController
        .animateTo(
          clamped,
          duration: BriskDurations.panel,
          curve: BriskCurves.easeOut,
        )
        .whenComplete(() {
          _programmaticScroll = false;
        });
  }

  void _openPackFromStrip(StickerPack pack) {
    setState(() {
      _tab = _ExpressionTab.stickers;
      _activePackFilter = 'imported:${pack.id}';
    });
  }

  List<_EmojiEntry> _searchResults(String query) {
    final lower = query.trim().toLowerCase();
    if (lower.isEmpty) return const [];
    final results = <_EmojiEntry>[];
    final seen = <String>{};
    for (final entries in _emojiCatalog.values) {
      for (final entry in entries) {
        if (entry.matches(lower) && seen.add(entry.emoji)) {
          results.add(entry);
        }
      }
    }
    return results;
  }

  Future<void> _importZipPack() async {
    if (_importingStickers) return;
    setState(() => _importingStickers = true);
    try {
      final pack = await _store.importZip();
      if (pack != null && mounted) {
        setState(() {
          _tab = _ExpressionTab.stickers;
          _activePackFilter = 'imported:${pack.id}';
        });
      }
    } finally {
      if (mounted) setState(() => _importingStickers = false);
    }
  }

  Future<void> _promptAndImportFiles() async {
    if (_importingStickers) return;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final packName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _ImportPackNameDialog(
        palette: p,
        isDark: isDark,
      ),
    );
    if (packName == null || !mounted) return;
    final resolvedName = packName.trim().isEmpty ? 'Custom Pack' : packName.trim();
    setState(() => _importingStickers = true);
    try {
      final pack = await _store.importFiles(packName: resolvedName);
      if (pack != null && mounted) {
        setState(() {
          _tab = _ExpressionTab.stickers;
          _activePackFilter = 'imported:${pack.id}';
        });
      }
    } finally {
      if (mounted) setState(() => _importingStickers = false);
    }
  }

  Future<void> _importStickerFolder() async {
    if (_importingStickers) return;
    setState(() => _importingStickers = true);
    try {
      final pack = await _store.importFolder();
      if (pack != null && mounted) {
        setState(() {
          _tab = _ExpressionTab.stickers;
          _activePackFilter = 'imported:${pack.id}';
        });
      }
    } finally {
      if (mounted) setState(() => _importingStickers = false);
    }
  }

  Future<void> _confirmDeletePack(StickerPack pack) async {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final primaryText = isDark ? const Color(0xFFF3F6FA) : const Color(0xFF161D24);
        return AlertDialog(
          backgroundColor: p.surfaceElevated,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.divider),
          ),
          title: Text(
            'Delete "${pack.name}"?',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: primaryText),
          ),
          content: Text(
            'Remove this sticker pack from Brisk? Your original image files will not be deleted.',
            style: TextStyle(fontSize: 12.8, height: 1.4, color: p.mutedText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Cancel', style: TextStyle(color: p.mutedText)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFE0626E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _store.deletePack(pack.id);
    if (mounted && _activePackFilter == 'imported:${pack.id}') {
      setState(() => _activePackFilter = 'all');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: p.infoBg,
      child: Container(
        width: 288,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: p.divider)),
        ),
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final importedPacks = _store.packs;
            final activeFilter = _activePackFilter.startsWith('imported:') &&
                    !importedPacks.any((pack) => 'imported:${pack.id}' == _activePackFilter)
                ? 'all'
                : _activePackFilter;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.reserveTrafficLightSpace)
                  const SizedBox(height: 28),
                _buildTopStrip(p, isDark, importedPacks, activeFilter),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: AnimatedSwitcher(
                          duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
                          switchInCurve: BriskCurves.easeOut,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) => FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                          child: _tab == _ExpressionTab.emoji
                              ? _buildEmojiTab(p, isDark)
                              : _buildStickersTab(p, isDark, importedPacks, activeFilter),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 10,
                        child: Center(
                          child: _FloatingExpressionPill(
                            selected: _tab,
                            palette: p,
                            isDark: isDark,
                            animationsEnabled: widget.animationsEnabled,
                            onChanged: (next) => setState(() => _tab = next),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopStrip(
    BriskPalette p,
    bool isDark,
    List<StickerPack> importedPacks,
    String activeFilter,
  ) {
    final isEmojiTab = _tab == _ExpressionTab.emoji;
    final recentActive = isEmojiTab &&
        _searchQuery.trim().isEmpty &&
        _activeCategory == _EmojiCategory.recent;
    final smileActive = isEmojiTab && !recentActive;

    return Container(
      height: 44,
      padding: EdgeInsets.fromLTRB(6, 0, widget.onClose != null ? 6 : 6, 0),
      decoration: BoxDecoration(
        color: p.headerBg,
        border: Border(bottom: BorderSide(color: p.divider)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _TopStripIconButton(
                    icon: Icons.schedule_rounded,
                    tooltip: 'Recent',
                    active: recentActive,
                    dimmed: _recentEmojis.isEmpty,
                    palette: p,
                    isDark: isDark,
                    animationsEnabled: widget.animationsEnabled,
                    onTap: () => _jumpToCategory(_EmojiCategory.recent),
                  ),
                  const SizedBox(width: 2),
                  _TopStripIconButton(
                    icon: Icons.sentiment_satisfied_alt_rounded,
                    tooltip: 'Emoji',
                    active: smileActive,
                    dimmed: false,
                    palette: p,
                    isDark: isDark,
                    animationsEnabled: widget.animationsEnabled,
                    onTap: () => _jumpToCategory(
                      _EmojiCategory.smileys,
                      jumpId: 'smileys',
                    ),
                  ),
                  if (importedPacks.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Container(
                        width: 1,
                        height: 18,
                        color: p.divider,
                      ),
                    ),
                    for (final pack in importedPacks) ...[
                      _TopStripPackThumb(
                        pack: pack,
                        active: _tab == _ExpressionTab.stickers &&
                            activeFilter == 'imported:${pack.id}',
                        palette: p,
                        isDark: isDark,
                        animationsEnabled: widget.animationsEnabled,
                        onTap: () => _openPackFromStrip(pack),
                      ),
                      const SizedBox(width: 3),
                    ],
                  ],
                ],
              ),
            ),
          ),
          if (widget.onClose != null) ...[
            const SizedBox(width: 4),
            _HeaderCloseButton(
              palette: p,
              animationsEnabled: widget.animationsEnabled,
              onTap: widget.onClose!,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmojiTab(BriskPalette p, bool isDark) {
    final trimmedQuery = _searchQuery.trim();
    final isSearching = trimmedQuery.isNotEmpty;
    final filtered = isSearching ? _searchResults(trimmedQuery) : const <_EmojiEntry>[];

    return Column(
      key: const ValueKey('expression_tab_emoji'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.divider)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 32,
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? const Color(0xFFF2F5F8) : const Color(0xFF1A222B),
                  ),
                  cursorColor: p.accent,
                  decoration: InputDecoration(
                    hintText: 'Search',
                    hintStyle: TextStyle(fontSize: 12.5, color: p.mutedText),
                    prefixIcon: Icon(Icons.search_rounded, size: 15.5, color: p.mutedText),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    suffixIcon: isSearching
                        ? IconButton(
                            tooltip: 'Clear',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            icon: Icon(Icons.close_rounded, size: 14, color: p.mutedText),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: p.searchFill,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: p.accent.withValues(alpha: 0.45), width: 1.0),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final spec in _inlineJumpButtons)
                    _CategoryJumpButton(
                      spec: spec,
                      active: !isSearching && _activeJumpId == spec.id,
                      palette: p,
                      isDark: isDark,
                      animationsEnabled: widget.animationsEnabled,
                      onTap: () => _jumpToCategory(
                        spec.category,
                        jumpId: spec.id,
                        targetEmoji: spec.targetEmoji,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: isSearching
              ? _buildEmojiSearchResults(filtered, p)
              : _buildEmojiSections(p),
        ),
      ],
    );
  }

  Widget _buildEmojiSearchResults(List<_EmojiEntry> results, BriskPalette p) {
    if (results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, _floatingPillClearance),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off_rounded, size: 28, color: p.mutedText.withValues(alpha: 0.7)),
              const SizedBox(height: 8),
              Text(
                'No matching emoji',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: p.mutedText),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(
        _gridHorizontalPadding,
        6,
        _gridHorizontalPadding,
        _floatingPillClearance,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _emojiCrossAxisCount,
        mainAxisExtent: _tileSize,
        mainAxisSpacing: _tileSpacing,
        crossAxisSpacing: _tileSpacing,
      ),
      itemCount: results.length,
      itemBuilder: (context, index) {
        final entry = results[index];
        return _EmojiTile(
          emoji: entry.emoji,
          tooltip: entry.label,
          palette: p,
          animationsEnabled: widget.animationsEnabled,
          onTap: () => _selectEmoji(entry.emoji),
        );
      },
    );
  }

  Widget _buildEmojiSections(BriskPalette p) {
    final sections = _visibleSections();
    return CustomScrollView(
      controller: _emojiScrollController,
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: _gridTopPadding)),
        for (final category in sections) ...[
          SliverToBoxAdapter(
            child: _SectionHeader(
              label: category.label,
              height: _sectionHeaderHeight,
              color: p.mutedText,
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: _gridHorizontalPadding),
            sliver: category == _EmojiCategory.recent
                ? SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _emojiCrossAxisCount,
                      mainAxisExtent: _tileSize,
                      mainAxisSpacing: _tileSpacing,
                      crossAxisSpacing: _tileSpacing,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final emoji = _recentEmojis[index];
                        return _EmojiTile(
                          emoji: emoji,
                          tooltip: _emojiLabels[emoji] ?? 'Recent',
                          palette: p,
                          animationsEnabled: widget.animationsEnabled,
                          onTap: () => _selectEmoji(emoji),
                        );
                      },
                      childCount: _recentEmojis.length,
                    ),
                  )
                : SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _emojiCrossAxisCount,
                      mainAxisExtent: _tileSize,
                      mainAxisSpacing: _tileSpacing,
                      crossAxisSpacing: _tileSpacing,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final entry = _emojiCatalog[category]![index];
                        return _EmojiTile(
                          emoji: entry.emoji,
                          tooltip: entry.label,
                          palette: p,
                          animationsEnabled: widget.animationsEnabled,
                          onTap: () => _selectEmoji(entry.emoji),
                        );
                      },
                      childCount: _emojiCatalog[category]!.length,
                    ),
                  ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: _sectionBottomGap)),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: _floatingPillClearance)),
      ],
    );
  }

  Widget _buildStickersTab(
    BriskPalette p,
    bool isDark,
    List<StickerPack> importedPacks,
    String activeFilter,
  ) {
    if (importedPacks.isEmpty) {
      return _EmptyStickersState(
        key: const ValueKey('expression_tab_stickers'),
        palette: p,
        isDark: isDark,
        importing: _importingStickers,
        animationsEnabled: widget.animationsEnabled,
        bottomClearance: _floatingPillClearance,
        onImportZip: _importZipPack,
        onImportFiles: _promptAndImportFiles,
        onImportFolder: _importStickerFolder,
      );
    }

    final visibleImported = activeFilter == 'all'
        ? importedPacks
        : importedPacks
            .where((pack) => 'imported:${pack.id}' == activeFilter)
            .toList(growable: false);

    return Column(
      key: const ValueKey('expression_tab_stickers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: _StickerImportButton(
                  icon: Icons.folder_zip_outlined,
                  label: 'Import .zip',
                  enabled: !_importingStickers,
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: widget.animationsEnabled,
                  onTap: _importZipPack,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _StickerImportButton(
                  icon: Icons.add_photo_alternate_outlined,
                  label: 'Import files',
                  enabled: !_importingStickers,
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: widget.animationsEnabled,
                  onTap: _promptAndImportFiles,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _StickerImportButton(
                  icon: Icons.create_new_folder_outlined,
                  label: 'Import folder',
                  enabled: !_importingStickers,
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: widget.animationsEnabled,
                  onTap: _importStickerFolder,
                ),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: Row(
            children: [
              _PackFilterChip(
                label: 'All',
                selected: activeFilter == 'all',
                palette: p,
                isDark: isDark,
                animationsEnabled: widget.animationsEnabled,
                onTap: () => setState(() => _activePackFilter = 'all'),
              ),
              const SizedBox(width: 6),
              for (final pack in importedPacks) ...[
                _PackFilterChip(
                  label: pack.name,
                  selected: activeFilter == 'imported:${pack.id}',
                  palette: p,
                  isDark: isDark,
                  animationsEnabled: widget.animationsEnabled,
                  onTap: () => setState(() => _activePackFilter = 'imported:${pack.id}'),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              for (final pack in visibleImported) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
                    child: Row(
                      children: [
                        Icon(Icons.collections_rounded, size: 13.5, color: p.accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            pack.name.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.6,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: p.searchFill,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${pack.items.length}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: p.mutedText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _PackDeleteButton(
                          palette: p,
                          animationsEnabled: widget.animationsEnabled,
                          onTap: () => _confirmDeletePack(pack),
                        ),
                      ],
                    ),
                  ),
                ),
                if (pack.items.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Text(
                        'No stickers in this pack.',
                        style: TextStyle(fontSize: 11.5, color: p.mutedText),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        childAspectRatio: 1.0,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final item = pack.items[index];
                          return _ImportedStickerCard(
                            item: item,
                            palette: p,
                            isDark: isDark,
                            animationsEnabled: widget.animationsEnabled,
                            onTap: () {
                              final ext = switch (item.mimeType) {
                                'image/webp' => '.webp',
                                'image/gif' => '.gif',
                                'image/png' => '.png',
                                _ => '',
                              };
                              final hasExt = RegExp(r'\.(webp|gif|png)$', caseSensitive: false)
                                  .hasMatch(item.name);
                              final sendName = hasExt ? item.name : '${item.name}$ext';
                              widget.onSendStickerFile?.call(
                                item.filePath,
                                sendName,
                                item.mimeType,
                              );
                            },
                          );
                        },
                        childCount: pack.items.length,
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: _floatingPillClearance)),
            ],
          ),
        ),
      ],
    );
  }
}

class _TopStripIconButton extends StatefulWidget {
  const _TopStripIconButton({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.dimmed,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final bool dimmed;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_TopStripIconButton> createState() => _TopStripIconButtonState();
}

class _TopStripIconButtonState extends State<_TopStripIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final color = widget.active
        ? p.accent
        : widget.dimmed
            ? p.mutedText.withValues(alpha: 0.45)
            : _hovered
                ? (widget.isDark ? const Color(0xFFE6EEF6) : const Color(0xFF1F2A35))
                : p.mutedText;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          pressedScale: 0.9,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: widget.active
                  ? p.accent.withValues(alpha: widget.isDark ? 0.20 : 0.12)
                  : _hovered
                      ? p.hoverChat
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Icon(widget.icon, size: 18, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopStripPackThumb extends StatefulWidget {
  const _TopStripPackThumb({
    required this.pack,
    required this.active,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final StickerPack pack;
  final bool active;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_TopStripPackThumb> createState() => _TopStripPackThumbState();
}

class _TopStripPackThumbState extends State<_TopStripPackThumb> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final firstItem = widget.pack.items.isNotEmpty ? widget.pack.items.first : null;
    final isAnimated = firstItem != null &&
        (firstItem.mimeType == 'image/gif' || firstItem.mimeType == 'image/webp');

    return Tooltip(
      message: widget.pack.name,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          pressedScale: 0.9,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 30,
            height: 30,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: widget.active
                  ? p.accent.withValues(alpha: widget.isDark ? 0.22 : 0.14)
                  : _hovered
                      ? p.hoverChat
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: widget.active
                    ? p.accent.withValues(alpha: 0.55)
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: firstItem == null
                ? Icon(Icons.collections_rounded, size: 15, color: p.mutedText)
                : Image.file(
                    File(firstItem.filePath),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    cacheWidth: isAnimated ? null : 64,
                    errorBuilder: (context, error, stackTrace) => Icon(
                      Icons.collections_rounded,
                      size: 14,
                      color: p.mutedText.withValues(alpha: 0.7),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _CategoryJumpButton extends StatefulWidget {
  const _CategoryJumpButton({
    required this.spec,
    required this.active,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final _JumpButtonSpec spec;
  final bool active;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_CategoryJumpButton> createState() => _CategoryJumpButtonState();
}

class _CategoryJumpButtonState extends State<_CategoryJumpButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final color = widget.active
        ? p.accent
        : _hovered
            ? (widget.isDark ? const Color(0xFFE0E8F0) : const Color(0xFF28323C))
            : p.mutedText;

    return Tooltip(
      message: widget.spec.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          pressedScale: 0.88,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 32,
            height: 26,
            decoration: BoxDecoration(
              color: widget.active
                  ? p.accent.withValues(alpha: widget.isDark ? 0.18 : 0.12)
                  : _hovered
                      ? p.hoverChat
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Center(
              child: Icon(
                widget.active ? widget.spec.activeIcon : widget.spec.icon,
                size: 16,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingExpressionPill extends StatelessWidget {
  const _FloatingExpressionPill({
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onChanged,
  });

  final _ExpressionTab selected;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final ValueChanged<_ExpressionTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final activeTextColor = isDark ? const Color(0xFFF3F6FA) : const Color(0xFF161D24);
    final duration = animationsEnabled ? BriskDurations.normal : Duration.zero;
    const double pillHeight = 34;
    const double pillPadding = 3;
    const double segmentWidth = 76;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(pillHeight / 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(pillHeight / 2),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            width: segmentWidth * 2 + pillPadding * 2 + 2,
            height: pillHeight,
            padding: const EdgeInsets.all(pillPadding),
            decoration: BoxDecoration(
              color: isDark
                  ? palette.surfaceElevated.withValues(alpha: 0.78)
                  : Colors.white.withValues(alpha: 0.86),
              borderRadius: BorderRadius.circular(pillHeight / 2),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: duration,
                  curve: BriskCurves.snappy,
                  left: selected == _ExpressionTab.emoji ? 0 : segmentWidth,
                  top: 0,
                  bottom: 0,
                  width: segmentWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : palette.searchFill,
                      borderRadius: BorderRadius.circular((pillHeight - pillPadding * 2) / 2),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.black.withValues(alpha: 0.05),
                        width: 0.7,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    SizedBox(
                      width: segmentWidth,
                      child: _PillTabButton(
                        label: 'Emoji',
                        active: selected == _ExpressionTab.emoji,
                        activeColor: activeTextColor,
                        inactiveColor: palette.mutedText,
                        onTap: () => onChanged(_ExpressionTab.emoji),
                      ),
                    ),
                    SizedBox(
                      width: segmentWidth,
                      child: _PillTabButton(
                        label: 'Stickers',
                        active: selected == _ExpressionTab.stickers,
                        activeColor: activeTextColor,
                        inactiveColor: palette.mutedText,
                        onTap: () => onChanged(_ExpressionTab.stickers),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PillTabButton extends StatelessWidget {
  const _PillTabButton({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? activeColor : inactiveColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyStickersState extends StatelessWidget {
  const _EmptyStickersState({
    super.key,
    required this.palette,
    required this.isDark,
    required this.importing,
    required this.animationsEnabled,
    required this.bottomClearance,
    required this.onImportZip,
    required this.onImportFiles,
    required this.onImportFolder,
  });

  final BriskPalette palette;
  final bool isDark;
  final bool importing;
  final bool animationsEnabled;
  final double bottomClearance;
  final VoidCallback onImportZip;
  final VoidCallback onImportFiles;
  final VoidCallback onImportFolder;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final primaryText = isDark ? const Color(0xFFF2F5F8) : const Color(0xFF1A222B);

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, bottomClearance),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.accent.withValues(alpha: 0.24)),
              ),
              child: importing
                  ? Padding(
                      padding: const EdgeInsets.all(15),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      ),
                    )
                  : Icon(Icons.collections_outlined, size: 24, color: p.accent),
            ),
            const SizedBox(height: 14),
            Text(
              'No sticker packs yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: primaryText,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Import local .zip archives, PNG, WebP, or GIF stickers for offline use.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: p.mutedText,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: importing ? null : onImportZip,
                icon: const Icon(Icons.folder_zip_outlined, size: 15),
                label: const Text(
                  'Import .zip',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  minimumSize: const Size(0, 36),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _StickerImportButton(
                    icon: Icons.add_photo_alternate_outlined,
                    label: 'Import files',
                    enabled: !importing,
                    palette: p,
                    isDark: isDark,
                    animationsEnabled: animationsEnabled,
                    onTap: onImportFiles,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _StickerImportButton(
                    icon: Icons.create_new_folder_outlined,
                    label: 'Import folder',
                    enabled: !importing,
                    palette: p,
                    isDark: isDark,
                    animationsEnabled: animationsEnabled,
                    onTap: onImportFolder,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderCloseButton extends StatefulWidget {
  const _HeaderCloseButton({
    required this.palette,
    required this.animationsEnabled,
    required this.onTap,
  });

  final BriskPalette palette;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_HeaderCloseButton> createState() => _HeaderCloseButtonState();
}

class _HeaderCloseButtonState extends State<_HeaderCloseButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Close',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hovered ? widget.palette.hoverChat : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 16.5,
              color: widget.palette.mutedText,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.label,
    required this.height,
    required this.color,
  });

  final String label;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.65,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmojiTile extends StatefulWidget {
  const _EmojiTile({
    required this.emoji,
    required this.tooltip,
    required this.palette,
    required this.animationsEnabled,
    required this.onTap,
  });

  final String emoji;
  final String tooltip;
  final BriskPalette palette;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_EmojiTile> createState() => _EmojiTileState();
}

class _EmojiTileState extends State<_EmojiTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          pressedScale: 0.88,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _hovered ? widget.palette.hoverChat : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Center(
              child: AnimatedScale(
                scale: _hovered && widget.animationsEnabled ? 1.12 : 1.0,
                duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
                curve: BriskCurves.easeOut,
                child: Text(
                  widget.emoji,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 24.5, height: 1.0),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PackFilterChip extends StatefulWidget {
  const _PackFilterChip({
    required this.label,
    required this.selected,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_PackFilterChip> createState() => _PackFilterChipState();
}

class _PackFilterChipState extends State<_PackFilterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final bg = widget.selected
        ? p.accent.withValues(alpha: widget.isDark ? 0.22 : 0.14)
        : _hovered
            ? p.hoverChat
            : p.searchFill;
    final fg = widget.selected
        ? p.accent
        : (widget.isDark ? const Color(0xFFD5DEE8) : const Color(0xFF33404C));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PressScale(
        enabled: widget.animationsEnabled,
        pressedScale: 0.94,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.selected
                  ? p.accent.withValues(alpha: 0.45)
                  : p.divider,
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.2,
                fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StickerImportButton extends StatefulWidget {
  const _StickerImportButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_StickerImportButton> createState() => _StickerImportButtonState();
}

class _StickerImportButtonState extends State<_StickerImportButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final fg = widget.isDark ? const Color(0xFFE5EDF5) : const Color(0xFF1F2A35);
    final bg = _hovered && widget.enabled
        ? p.accent.withValues(alpha: widget.isDark ? 0.16 : 0.10)
        : p.searchFill;
    final border = _hovered && widget.enabled
        ? p.accent.withValues(alpha: 0.48)
        : p.divider;

    return MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PressScale(
        enabled: widget.animationsEnabled && widget.enabled,
        pressedScale: 0.96,
        onTap: widget.enabled ? widget.onTap : () {},
        child: AnimatedOpacity(
          duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
          opacity: widget.enabled ? 1.0 : 0.55,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: border),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.icon, size: 12.5, color: p.accent),
                    const SizedBox(width: 3),
                    Text(
                      widget.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10.6,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PackDeleteButton extends StatefulWidget {
  const _PackDeleteButton({
    required this.palette,
    required this.animationsEnabled,
    required this.onTap,
  });

  final BriskPalette palette;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_PackDeleteButton> createState() => _PackDeleteButtonState();
}

class _PackDeleteButtonState extends State<_PackDeleteButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const danger = Color(0xFFE0626E);
    return Tooltip(
      message: 'Delete pack',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: widget.animationsEnabled,
          pressedScale: 0.9,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: widget.animationsEnabled ? BriskDurations.fast : Duration.zero,
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: _hovered ? danger.withValues(alpha: 0.14) : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              Icons.delete_outline_rounded,
              size: 14.5,
              color: _hovered ? danger : widget.palette.mutedText.withValues(alpha: 0.8),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImportedStickerCard extends StatefulWidget {
  const _ImportedStickerCard({
    required this.item,
    required this.palette,
    required this.isDark,
    required this.animationsEnabled,
    required this.onTap,
  });

  final StickerPackItem item;
  final BriskPalette palette;
  final bool isDark;
  final bool animationsEnabled;
  final VoidCallback onTap;

  @override
  State<_ImportedStickerCard> createState() => _ImportedStickerCardState();
}

class _ImportedStickerCardState extends State<_ImportedStickerCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isDark = widget.isDark;
    final animate = widget.animationsEnabled;
    final duration = animate ? BriskDurations.fast : Duration.zero;
    final item = widget.item;
    final isAnimatedCandidate =
        item.mimeType == 'image/gif' || item.mimeType == 'image/webp';

    return Tooltip(
      message: item.name,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: animate,
          pressedScale: 0.93,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: duration,
            curve: BriskCurves.easeOut,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: _hovered
                  ? (isDark
                      ? p.surfaceElevated.withValues(alpha: 0.72)
                      : Color.alphaBlend(p.accent.withValues(alpha: 0.08), Colors.white))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _hovered
                    ? p.accent.withValues(alpha: isDark ? 0.36 : 0.30)
                    : Colors.transparent,
                width: 1.0,
              ),
            ),
            child: AnimatedScale(
              scale: _hovered && animate ? 1.08 : 1.0,
              duration: animate ? BriskDurations.normal : Duration.zero,
              curve: BriskCurves.spring,
              child: Image.file(
                File(item.filePath),
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                cacheWidth: isAnimatedCandidate ? null : 192,
                errorBuilder: (context, error, stackTrace) => Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: p.mutedText.withValues(alpha: 0.65),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImportPackNameDialog extends StatefulWidget {
  const _ImportPackNameDialog({
    required this.palette,
    required this.isDark,
  });

  final BriskPalette palette;
  final bool isDark;

  @override
  State<_ImportPackNameDialog> createState() => _ImportPackNameDialogState();
}

class _ImportPackNameDialogState extends State<_ImportPackNameDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isDark = widget.isDark;
    final primaryText = isDark ? const Color(0xFFF3F6FA) : const Color(0xFF161D24);

    return AlertDialog(
      backgroundColor: p.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.divider),
      ),
      title: Text(
        'Import sticker files',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: primaryText),
      ),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Give this pack a name, then choose PNG, WebP, or GIF images.',
              style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mutedText),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: TextStyle(fontSize: 13, color: primaryText),
              cursorColor: p.accent,
              decoration: InputDecoration(
                hintText: 'Pack name (default: Custom Pack)',
                hintStyle: TextStyle(fontSize: 12.5, color: p.mutedText),
                filled: true,
                fillColor: p.searchFill,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.divider),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.divider),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.accent.withValues(alpha: 0.65), width: 1.2),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: p.mutedText)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: _submit,
          child: const Text('Choose files'),
        ),
      ],
    );
  }
}
