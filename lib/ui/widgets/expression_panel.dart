import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../../core/emoji/emoji_catalog.dart';
import '../design/design_system.dart';
import 'motion.dart';

/// Unified Emoji & Stickers picker panel for Brisk (desktop & mobile).
///
/// - Renders native system emoji on Apple devices and bundled Microsoft Fluent
///   Emoji 3D WebP assets on all other platforms.
/// - Always outputs **standard Unicode** via [onSelectEmoji] so every Matrix
///   client remains compatible.
/// - The **Stickers** tab is intentionally reserved with a calm empty state
///   (no placeholder packs, no emoji-as-stickers). Stickers received from
///   others continue to render inside chat timelines.
class ExpressionPanel extends StatefulWidget {
  const ExpressionPanel({
    super.key,
    required this.onSelectEmoji,
    this.onClose,
    this.animationsEnabled = true,
    this.reserveTrafficLightSpace = false,
    this.fullWidth = false,
    this.panelWidth = 348.0,
    this.showDragHandle = false,
    this.onDragVerticalUpdate,
    this.onDragVerticalEnd,
  });

  final ValueChanged<String> onSelectEmoji;
  final VoidCallback? onClose;
  final bool animationsEnabled;
  final bool reserveTrafficLightSpace;
  final bool fullWidth;
  final double panelWidth;
  final bool showDragHandle;
  final ValueChanged<double>? onDragVerticalUpdate;
  final ValueChanged<double>? onDragVerticalEnd;

  @override
  State<ExpressionPanel> createState() => _ExpressionPanelState();
}

enum _ExpressionTab { emoji, stickers }

class _ExpressionPanelState extends State<ExpressionPanel> {
  static const String _prefsRecentsKey = 'brisk_emoji_recents_v2';
  static const String _prefsSkinToneKey = 'brisk_emoji_skin_tone_v1';
  static const int _maxRecents = 36;

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _gridScrollController = ScrollController();

  _ExpressionTab _tab = _ExpressionTab.emoji;
  bool _showingRecents = false;
  BriskEmojiCategory _activeCategory = BriskEmojiCategory.smileys;
  String _searchQuery = '';
  int _skinTone = 0;
  bool _showSkinToneBar = false;
  List<String> _recentEmojis = const [];

  @override
  void initState() {
    super.initState();
    BriskEmojiCatalog.instance.addListener(_onCatalogUpdated);
    unawaited(BriskEmojiCatalog.instance.ensureLoaded());
    unawaited(_loadPrefs());
  }

  @override
  void dispose() {
    BriskEmojiCatalog.instance.removeListener(_onCatalogUpdated);
    _searchController.dispose();
    _gridScrollController.dispose();
    super.dispose();
  }

  void _onCatalogUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedRecents = prefs.getStringList(_prefsRecentsKey);
      final savedTone = prefs.getInt(_prefsSkinToneKey);
      if (!mounted) return;
      setState(() {
        if (savedRecents != null) {
          _recentEmojis = savedRecents.take(_maxRecents).toList(growable: false);
        }
        if (savedTone != null) {
          _skinTone = savedTone.clamp(0, 5);
        }
      });
    } catch (_) {}
  }

  Future<void> _persistRecents(List<String> recents) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsRecentsKey, recents);
    } catch (_) {}
  }

  Future<void> _setSkinTone(int toneIndex) async {
    final clamped = toneIndex.clamp(0, 5);
    setState(() {
      _skinTone = clamped;
      _showSkinToneBar = false;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefsSkinToneKey, clamped);
    } catch (_) {}
  }

  void _handleEmojiPicked(String unicode) {
    widget.onSelectEmoji(unicode);
    final updated = <String>[
      unicode,
      ..._recentEmojis.where((e) => e != unicode),
    ];
    final capped = updated.take(_maxRecents).toList(growable: false);
    setState(() => _recentEmojis = capped);
    unawaited(_persistRecents(capped));
  }

  void _selectCategory(BriskEmojiCategory category) {
    setState(() {
      _tab = _ExpressionTab.emoji;
      _showingRecents = false;
      _activeCategory = category;
      if (_searchQuery.isNotEmpty) {
        _searchQuery = '';
        _searchController.clear();
      }
    });
    if (_gridScrollController.hasClients) {
      _gridScrollController.jumpTo(0);
    }
  }

  void _selectRecents() {
    setState(() {
      _tab = _ExpressionTab.emoji;
      _showingRecents = true;
      if (_searchQuery.isNotEmpty) {
        _searchQuery = '';
        _searchController.clear();
      }
    });
    if (_gridScrollController.hasClients) {
      _gridScrollController.jumpTo(0);
    }
  }

  Future<void> _showSkinTonePopover(
    BuildContext cellContext,
    BriskEmojiEntry entry,
  ) async {
    if (!entry.supportsSkinTone) return;
    final box = cellContext.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(cellContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final offset = box.localToGlobal(Offset.zero, ancestor: overlay);
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(offset.dx, offset.dy - 54, box.size.width, box.size.height),
      Offset.zero & overlay.size,
    );

    final c = context.briskColors;
    final picked = await showMenu<String>(
      context: cellContext,
      position: position,
      color: c.elevated,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BriskRadius.md,
        side: BorderSide(color: c.borderSubtle),
      ),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < entry.skinToneUnicodes!.length; i++)
                InkWell(
                  borderRadius: BriskRadius.sm,
                  onTap: () => Navigator.of(cellContext).pop(
                    entry.skinToneUnicodes![i],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: BriskEmojiGlyph(
                      emoji: entry.skinToneUnicodes![i],
                      size: 26,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (picked != null && mounted) {
      _handleEmojiPicked(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    return Material(
      color: c.surface1,
      child: Container(
        width: widget.fullWidth ? double.infinity : widget.panelWidth,
        decoration: BoxDecoration(
          border: widget.fullWidth
              ? Border(top: BorderSide(color: c.borderSubtle))
              : Border(
                  left: isRtl
                      ? BorderSide.none
                      : BorderSide(color: c.borderSubtle),
                  right: isRtl
                      ? BorderSide(color: c.borderSubtle)
                      : BorderSide.none,
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showDragHandle)
              GestureDetector(
                key: const ValueKey('expression_drag_handle'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) =>
                    widget.onDragVerticalUpdate?.call(d.delta.dy),
                onVerticalDragEnd: (d) =>
                    widget.onDragVerticalEnd?.call(d.primaryVelocity ?? 0),
                child: SizedBox(
                  height: 20,
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.borderStrong,
                        borderRadius: BriskRadius.full,
                      ),
                    ),
                  ),
                ),
              ),

            // Top segmented tabs (Emoji | Stickers) + optional Close button
            Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp8),
              decoration: BoxDecoration(
                color: c.surface1,
                border: Border(bottom: BorderSide(color: c.borderSubtle)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _SegmentTab(
                            key: const ValueKey('expression_tab_btn_emoji'),
                            icon: LucideIcons.smile,
                            label: isRtl ? 'ایموجی' : 'Emoji',
                            selected: _tab == _ExpressionTab.emoji,
                            isRtl: isRtl,
                            animationsEnabled: widget.animationsEnabled,
                            onTap: () =>
                                setState(() => _tab = _ExpressionTab.emoji),
                          ),
                          const SizedBox(width: BriskSpacing.sp4),
                          _SegmentTab(
                            key: const ValueKey('expression_tab_btn_stickers'),
                            icon: LucideIcons.sticker,
                            label: isRtl ? 'استیکر' : 'Stickers',
                            selected: _tab == _ExpressionTab.stickers,
                            isRtl: isRtl,
                            animationsEnabled: widget.animationsEnabled,
                            onTap: () =>
                                setState(() => _tab = _ExpressionTab.stickers),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_tab == _ExpressionTab.emoji)
                    BriskIconButton(
                      key: const ValueKey('emoji_skin_tone_toggle'),
                      tooltip: isRtl ? 'رنگ پوست' : 'Skin tone',
                      size: 32,
                      isActive: _showSkinToneBar,
                      icon: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: kBriskSkinTones[_skinTone].color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: c.borderStrong,
                            width: 1.0,
                          ),
                        ),
                      ),
                      onPressed: () =>
                          setState(() => _showSkinToneBar = !_showSkinToneBar),
                    ),
                  if (widget.onClose != null) ...[
                    const SizedBox(width: 2),
                    BriskIconButton(
                      tooltip: isRtl ? 'بستن' : 'Close',
                      size: 32,
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.x, size: 16),
                      onPressed: widget.onClose,
                    ),
                  ],
                ],
              ),
            ),

            // Body
            Expanded(
              child: _tab == _ExpressionTab.emoji
                  ? _buildEmojiBody(c, isRtl)
                  : _buildStickersEmptyState(c, isRtl),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmojiBody(BriskColors c, bool isRtl) {
    final catalog = BriskEmojiCatalog.instance;
    final trimmed = _searchQuery.trim();
    final isSearching = trimmed.isNotEmpty;

    final List<String> recents = _recentEmojis;
    final List<BriskEmojiEntry> entries = isSearching
        ? catalog.search(trimmed)
        : (_showingRecents
            ? const <BriskEmojiEntry>[]
            : catalog.entriesForCategory(_activeCategory));

    return Column(
      key: const ValueKey('expression_tab_emoji'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Skin-tone selector strip (collapsible)
        if (_showSkinToneBar)
          Container(
            key: const ValueKey('emoji_skin_tone_bar'),
            padding: const EdgeInsets.symmetric(
              horizontal: BriskSpacing.sp12,
              vertical: BriskSpacing.sp8,
            ),
            decoration: BoxDecoration(
              color: c.surface2,
              border: Border(bottom: BorderSide(color: c.borderSubtle)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isRtl ? 'رنگ پوست:' : 'Skin tone:',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: c.textSecondary,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final tone in kBriskSkinTones)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          key: ValueKey('skin-tone-${tone.index}'),
                          borderRadius: BriskRadius.full,
                          onTap: () => unawaited(_setSkinTone(tone.index)),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: tone.color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _skinTone == tone.index
                                    ? c.brandPrimary
                                    : c.borderSubtle,
                                width: _skinTone == tone.index ? 2.5 : 1.0,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

        // Search input
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BriskSpacing.sp8,
            BriskSpacing.sp8,
            BriskSpacing.sp8,
            BriskSpacing.sp4,
          ),
          child: SizedBox(
            height: 34,
            child: TextField(
              key: const ValueKey('emoji_search_input'),
              controller: _searchController,
              onChanged: (v) => setState(() => _searchQuery = v),
              style: BriskType.bodyCompact(
                isPersian: isRtl,
                color: c.textPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: c.surface2,
                hintText: isRtl
                    ? 'جستجوی ایموجی (مثلاً خنده، قلب)…'
                    : 'Search emoji…',
                hintStyle: BriskType.caption(
                  isPersian: isRtl,
                  color: c.textMuted,
                ),
                prefixIcon: Icon(
                  LucideIcons.search,
                  size: 15,
                  color: c.textMuted,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                suffixIcon: isSearching
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        icon: Icon(
                          LucideIcons.x,
                          size: 14,
                          color: c.textMuted,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: BriskSpacing.sp8,
                  vertical: 7,
                ),
                border: OutlineInputBorder(
                  borderRadius: BriskRadius.sm,
                  borderSide: BorderSide(color: c.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BriskRadius.sm,
                  borderSide: BorderSide(color: c.borderSubtle),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BriskRadius.sm,
                  borderSide: BorderSide(color: c.brandPrimary),
                ),
              ),
            ),
          ),
        ),

        // Category icon strip
        SizedBox(
          height: 36,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: BriskSpacing.sp8),
            child: Row(
              children: [
                _CategoryIconBtn(
                  key: const ValueKey('emoji_cat_recent'),
                  icon: LucideIcons.clock,
                  tooltip: isRtl ? 'اخیر' : 'Recent',
                  active: !isSearching && _showingRecents,
                  animationsEnabled: widget.animationsEnabled,
                  onTap: _selectRecents,
                ),
                for (final cat in BriskEmojiCategory.values)
                  _CategoryIconBtn(
                    key: ValueKey('emoji_cat_${cat.name}'),
                    icon: cat.icon,
                    tooltip: cat.label(isRtl),
                    active: !isSearching &&
                        !_showingRecents &&
                        _activeCategory == cat,
                    animationsEnabled: widget.animationsEnabled,
                    onTap: () => _selectCategory(cat),
                  ),
              ],
            ),
          ),
        ),
        Divider(height: 1, thickness: 1, color: c.borderSubtle),

        // Scrollable emoji grid
        Expanded(
          child: !catalog.isLoaded
              ? Center(
                  child: Text(
                    isRtl ? 'در حال بارگذاری ایموجی‌ها…' : 'Loading emoji…',
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: c.textMuted,
                    ),
                  ),
                )
              : (!isSearching && _showingRecents)
                  ? _buildRecentsGrid(c, isRtl, recents)
                  : entries.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(BriskSpacing.sp16),
                            child: Text(
                              isRtl
                                  ? 'ایموجی مطابق جستجو پیدا نشد.'
                                  : 'No matching emoji found.',
                              style: BriskType.caption(
                                isPersian: isRtl,
                                color: c.textMuted,
                              ),
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (ctx, box) {
                            final cols = (box.maxWidth / 44).floor().clamp(5, 10);
                            return GridView.builder(
                              controller: _gridScrollController,
                              padding: const EdgeInsets.all(BriskSpacing.sp8),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                mainAxisSpacing: 2,
                                crossAxisSpacing: 2,
                              ),
                              itemCount: entries.length,
                              itemBuilder: (cellCtx, idx) {
                                final entry = entries[idx];
                                final glyph = entry.forSkinTone(_skinTone);
                                return InkWell(
                                  borderRadius: BriskRadius.sm,
                                  onTap: () => _handleEmojiPicked(glyph),
                                  onLongPress: entry.supportsSkinTone
                                      ? () => unawaited(
                                            _showSkinTonePopover(
                                              cellCtx,
                                              entry,
                                            ),
                                          )
                                      : null,
                                  child: Tooltip(
                                    message: entry.name,
                                    waitDuration:
                                        const Duration(milliseconds: 600),
                                    child: Center(
                                      child: BriskEmojiGlyph(
                                        emoji: glyph,
                                        size: 26,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
        ),
      ],
    );
  }

  Widget _buildRecentsGrid(
    BriskColors c,
    bool isRtl,
    List<String> recents,
  ) {
    if (recents.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(BriskSpacing.sp16),
          child: Text(
            isRtl
                ? 'هنوز ایموجی‌ای استفاده نشده است.'
                : 'Your recently used emoji appear here.',
            textAlign: TextAlign.center,
            style: BriskType.caption(isPersian: isRtl, color: c.textMuted),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (ctx, box) {
        final cols = (box.maxWidth / 44).floor().clamp(5, 10);
        return GridView.builder(
          controller: _gridScrollController,
          padding: const EdgeInsets.all(BriskSpacing.sp8),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 2,
            crossAxisSpacing: 2,
          ),
          itemCount: recents.length,
          itemBuilder: (_, idx) {
            final glyph = recents[idx];
            return InkWell(
              borderRadius: BriskRadius.sm,
              onTap: () => _handleEmojiPicked(glyph),
              child: Center(
                child: BriskEmojiGlyph(emoji: glyph, size: 26),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStickersEmptyState(BriskColors c, bool isRtl) {
    return Center(
      key: const ValueKey('expression_tab_stickers'),
      child: Padding(
        padding: const EdgeInsets.all(BriskSpacing.sp24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BriskRadius.md,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Icon(
                  LucideIcons.sticker,
                  size: 24,
                  color: c.textMuted,
                ),
              ),
              const SizedBox(height: BriskSpacing.sp12),
              Text(
                isRtl ? 'استیکرها به‌زودی' : 'Stickers coming later',
                textAlign: TextAlign.center,
                style: BriskType.sectionTitle(
                  isPersian: isRtl,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isRtl
                    ? 'بسته‌های استیکر در به‌روزرسانی‌های آینده اضافه می‌شوند. استیکرهای دریافتی از دیگران همچنان در گفتگوها نمایش داده می‌شوند.'
                    : 'Sticker packs are planned for a future update. Stickers sent by others still display in your chats.',
                textAlign: TextAlign.center,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isRtl,
    required this.onTap,
    this.animationsEnabled = true,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool isRtl;
  final VoidCallback onTap;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = selected ? c.brandPrimary : c.textSecondary;
    final duration = BriskMotion.isEnabled(
      context,
      settingEnabled: animationsEnabled,
    )
        ? BriskDurations.switchRoom
        : Duration.zero;
    return Material(
      color: Colors.transparent,
      borderRadius: BriskRadius.sm,
      child: InkWell(
        borderRadius: BriskRadius.sm,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: BriskCurves.easeOut,
          decoration: BoxDecoration(
            color: selected ? c.brandSubtle : Colors.transparent,
            borderRadius: BriskRadius.sm,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: fg,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryIconBtn extends StatelessWidget {
  const _CategoryIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
    this.animationsEnabled = true,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;
  final bool animationsEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final duration = BriskMotion.isEnabled(
      context,
      settingEnabled: animationsEnabled,
    )
        ? BriskDurations.switchRoom
        : Duration.zero;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BriskRadius.sm,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: BriskCurves.easeOut,
          width: 32,
          height: 30,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: active ? c.brandSubtle : Colors.transparent,
            borderRadius: BriskRadius.sm,
          ),
          child: Icon(
            icon,
            size: 16,
            color: active ? c.brandPrimary : c.textMuted,
          ),
        ),
      ),
    );
  }
}
