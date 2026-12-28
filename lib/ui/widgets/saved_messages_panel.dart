import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/emoji/brisk_emoji.dart';
import '../../core/localization.dart';
import '../../core/text_direction.dart';
import '../../platform/media_save_service.dart';
import '../../services/models.dart';
import '../../services/saved_messages_helpers.dart';
import '../design/design_system.dart';
import 'media_lightbox.dart';

enum SavedMessagesTab { media, files, links, tags, pinned }

/// Dedicated 5-tab right/detail panel for the cloud E2EE Saved Messages room.
///
/// Intentionally has **no** voice/video call controls, **no** members or member
/// count, and **no** invite, leave, block, or mute actions.
class SavedMessagesPanel extends StatefulWidget {
  const SavedMessagesPanel({
    super.key,
    required this.room,
    required this.messages,
    required this.tagOverrides,
    required this.activeTagFilter,
    required this.strings,
    required this.onBack,
    required this.onJumpToEvent,
    required this.onFilterByTag,
    required this.onClearTagFilter,
    required this.onUnpinMessage,
    this.onEditTags,
    this.onSearchTap,
    this.mediaLoader,
    this.initialTab = SavedMessagesTab.media,
  });

  final RoomSummary room;
  final List<ChatMessage> messages;
  final Map<String, List<String>> tagOverrides;
  final String? activeTagFilter;
  final AppStrings strings;
  final VoidCallback onBack;
  final ValueChanged<String> onJumpToEvent;
  final ValueChanged<String> onFilterByTag;
  final VoidCallback onClearTagFilter;
  final ValueChanged<ChatMessage> onUnpinMessage;
  final ValueChanged<ChatMessage>? onEditTags;
  final VoidCallback? onSearchTap;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final SavedMessagesTab initialTab;

  @override
  State<SavedMessagesPanel> createState() => _SavedMessagesPanelState();
}

class _SavedMessagesPanelState extends State<SavedMessagesPanel> {
  static const double _maxContentWidth = 720;
  late SavedMessagesTab _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
  }

  String _formatDate(int timestampMs, bool isRtl) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final raw = DateFormat('yyyy/MM/dd · HH:mm').format(dt);
    return BriskDigits.localize(raw, isPersian: isRtl);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final s = widget.strings;
    final isRtl = s.isRtl;
    final topPad = MediaQuery.paddingOf(context).top;

    final sortedMessages = [...widget.messages]
      ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));

    final mediaMessages =
        sortedMessages.where(isSavedMediaMessage).toList(growable: false);
    final fileMessages =
        sortedMessages.where(isSavedFileMessage).toList(growable: false);

    final linkEntries = <({ChatMessage msg, String url})>[];
    for (final msg in sortedMessages) {
      for (final url in extractSavedUrls(msg.body)) {
        linkEntries.add((msg: msg, url: url));
      }
    }

    final tagCounts =
        computeSavedTagCounts(sortedMessages, widget.tagOverrides);

    final pinnedSet = widget.room.pinnedEventIds.toSet();
    final pinnedMessages = sortedMessages
        .where((m) => pinnedSet.contains(m.id))
        .toList(growable: false);

    final itemCountDigits =
        BriskDigits.localize('${sortedMessages.length}', isPersian: isRtl);

    return Directionality(
      textDirection: s.direction,
      child: Material(
        color: c.canvas,
        child: Column(
          children: [
            // Solid tonal header (`surface1` + 1px bottom border)
            Container(
              padding: EdgeInsets.fromLTRB(
                BriskSpacing.sp12,
                topPad + BriskSpacing.sp8,
                BriskSpacing.sp12,
                BriskSpacing.sp8,
              ),
              decoration: BoxDecoration(
                color: c.surface1,
                border: Border(bottom: BorderSide(color: c.borderSubtle)),
              ),
              child: Row(
                children: [
                  BriskIconButton(
                    tooltip: s.back,
                    color: c.textPrimary,
                    icon: const Icon(LucideIcons.chevronLeftDir, size: 20),
                    onPressed: widget.onBack,
                  ),
                  const SizedBox(width: BriskSpacing.sp8),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.brandPrimary,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Icon(
                      LucideIcons.bookmark,
                      size: 18,
                      color: c.brandOnPrimary,
                    ),
                  ),
                  const SizedBox(width: 10.0),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.sectionTitle(
                            isPersian: isRtl,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          isRtl
                              ? 'فضای شخصی رمزنگاری‌شده · $itemCountDigits مورد'
                              : 'Encrypted personal space · $itemCountDigits items',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.textSecondary,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onSearchTap != null)
                    BriskIconButton(
                      tooltip: s.search,
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.search, size: 18),
                      onPressed: widget.onSearchTap,
                    ),
                ],
              ),
            ),

            // 5-tab bar: Media · Files · Links · Tags · Pinned
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: c.surface1,
                border: Border(bottom: BorderSide(color: c.borderSubtle)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _maxContentWidth),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp12,
                      vertical: BriskSpacing.sp8,
                    ),
                    child: Row(
                      children: [
                        _TabChip(
                          key: const ValueKey('saved-tab-media'),
                          label: isRtl ? 'رسانه' : 'Media',
                          count: mediaMessages.length,
                          icon: LucideIcons.image,
                          selected: _tab == SavedMessagesTab.media,
                          isRtl: isRtl,
                          onTap: () =>
                              setState(() => _tab = SavedMessagesTab.media),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        _TabChip(
                          key: const ValueKey('saved-tab-files'),
                          label: isRtl ? 'فایل‌ها' : 'Files',
                          count: fileMessages.length,
                          icon: LucideIcons.fileText,
                          selected: _tab == SavedMessagesTab.files,
                          isRtl: isRtl,
                          onTap: () =>
                              setState(() => _tab = SavedMessagesTab.files),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        _TabChip(
                          key: const ValueKey('saved-tab-links'),
                          label: isRtl ? 'لینک‌ها' : 'Links',
                          count: linkEntries.length,
                          icon: LucideIcons.link2,
                          selected: _tab == SavedMessagesTab.links,
                          isRtl: isRtl,
                          onTap: () =>
                              setState(() => _tab = SavedMessagesTab.links),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        _TabChip(
                          key: const ValueKey('saved-tab-tags'),
                          label: isRtl ? 'برچسب‌ها' : 'Tags',
                          count: tagCounts.length,
                          icon: LucideIcons.hash,
                          selected: _tab == SavedMessagesTab.tags,
                          isRtl: isRtl,
                          onTap: () =>
                              setState(() => _tab = SavedMessagesTab.tags),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        _TabChip(
                          key: const ValueKey('saved-tab-pinned'),
                          label: isRtl ? 'سنجاق‌شده' : 'Pinned',
                          count: pinnedMessages.length,
                          icon: LucideIcons.pin,
                          selected: _tab == SavedMessagesTab.pinned,
                          isRtl: isRtl,
                          onTap: () =>
                              setState(() => _tab = SavedMessagesTab.pinned),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Tab body
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _maxContentWidth),
                  child: switch (_tab) {
                    SavedMessagesTab.media =>
                      _buildMediaTab(context, mediaMessages, isRtl),
                    SavedMessagesTab.files =>
                      _buildFilesTab(context, fileMessages, isRtl),
                    SavedMessagesTab.links =>
                      _buildLinksTab(context, linkEntries, isRtl),
                    SavedMessagesTab.tags =>
                      _buildTagsTab(context, tagCounts, isRtl),
                    SavedMessagesTab.pinned =>
                      _buildPinnedTab(context, pinnedMessages, isRtl),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaTab(
    BuildContext context,
    List<ChatMessage> mediaMessages,
    bool isRtl,
  ) {
    if (mediaMessages.isEmpty) {
      return _EmptyState(
        icon: LucideIcons.image,
        title: isRtl ? 'هنوز رسانه‌ای ذخیره نشده' : 'No saved media yet',
        subtitle: isRtl
            ? 'عکس‌ها و ویدیوهایی که ذخیره کنید اینجا نمایش داده می‌شوند.'
            : 'Photos and videos you save appear here.',
        isRtl: isRtl,
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: BriskSpacing.sp8,
        crossAxisSpacing: BriskSpacing.sp8,
      ),
      itemCount: mediaMessages.length,
      itemBuilder: (ctx, i) {
        final msg = mediaMessages[i];
        return _SavedMediaTile(
          message: msg,
          mediaLoader: widget.mediaLoader,
          onTap: () {
            if (widget.mediaLoader == null &&
                !(msg.mediaSourceJson?.startsWith('file://') ?? false)) {
              widget.onJumpToEvent(msg.id);
              return;
            }
            showMediaGalleryLightbox(
              context: context,
              items: [
                for (final m in mediaMessages)
                  MediaLightboxItem(
                    loader: () async {
                      final src = m.mediaSourceJson;
                      if (src == null || src.isEmpty) return null;
                      if (src.startsWith('file://')) {
                        final f = File(Uri.parse(src).toFilePath());
                        return f.existsSync() ? f.readAsBytes() : null;
                      }
                      return widget.mediaLoader?.call(src);
                    },
                    title: m.mediaFilename ?? (m.body.isNotEmpty ? m.body : null),
                    caption: m.body.isNotEmpty ? m.body : null,
                    filename: m.mediaFilename,
                  ),
              ],
              initialIndex: i,
            );
          },
        );
      },
    );
  }

  Widget _buildFilesTab(
    BuildContext context,
    List<ChatMessage> fileMessages,
    bool isRtl,
  ) {
    final c = context.briskColors;
    if (fileMessages.isEmpty) {
      return _EmptyState(
        icon: LucideIcons.fileText,
        title: isRtl ? 'هنوز فایلی ذخیره نشده' : 'No saved files yet',
        subtitle: isRtl
            ? 'اسناد و فایل‌های صوتی ذخیره‌شده اینجا فهرست می‌شوند.'
            : 'Saved documents and audio files are listed here.',
        isRtl: isRtl,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      itemCount: fileMessages.length,
      separatorBuilder: (_, _) => const SizedBox(height: BriskSpacing.sp8),
      itemBuilder: (ctx, i) {
        final msg = fileMessages[i];
        final name = (msg.mediaFilename?.trim().isNotEmpty ?? false)
            ? msg.mediaFilename!.trim()
            : (msg.body.trim().isNotEmpty
                ? msg.body.trim()
                : (isRtl ? 'فایل' : 'File'));
        final isAudio = msg.mediaKind == 'audio';
        return Material(
          color: c.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BriskRadius.md,
            side: BorderSide(color: c.borderSubtle),
          ),
          child: InkWell(
            borderRadius: BriskRadius.md,
            onTap: () => widget.onJumpToEvent(msg.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
                vertical: 10.0,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Icon(
                      isAudio ? LucideIcons.music : LucideIcons.fileText,
                      size: 18,
                      color: c.brandPrimary,
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: BidiDetector.detect(
                            name,
                            fallback: widget.strings.direction,
                          ),
                          style: BriskType.bodyCompact(
                            isPersian: BidiDetector.containsRtl(name),
                            color: c.textPrimary,
                            weight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _formatDate(msg.timestampMs, isRtl),
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (msg.mediaSourceJson != null &&
                      msg.mediaSourceJson!.isNotEmpty)
                    BriskIconButton(
                      tooltip: isRtl ? 'ذخیره فایل' : 'Save file',
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.download, size: 18),
                      onPressed: () async {
                        final src = msg.mediaSourceJson!;
                        Uint8List? bytes;
                        if (src.startsWith('file://')) {
                          final f = File(Uri.parse(src).toFilePath());
                          if (f.existsSync()) bytes = await f.readAsBytes();
                        } else {
                          bytes = await widget.mediaLoader?.call(src);
                        }
                        if (bytes == null || !context.mounted) return;
                        await MediaSaveService.saveToDownloads(
                          context,
                          bytes: bytes,
                          filename: name,
                          isRtl: isRtl,
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLinksTab(
    BuildContext context,
    List<({ChatMessage msg, String url})> entries,
    bool isRtl,
  ) {
    final c = context.briskColors;
    if (entries.isEmpty) {
      return _EmptyState(
        icon: LucideIcons.link2,
        title: isRtl ? 'هنوز لینکی ذخیره نشده' : 'No saved links yet',
        subtitle: isRtl
            ? 'پیام‌های دارای لینک به‌صورت خودکار اینجا جمع‌آوری می‌شوند.'
            : 'Messages containing links are collected here automatically.',
        isRtl: isRtl,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: BriskSpacing.sp8),
      itemBuilder: (ctx, i) {
        final entry = entries[i];
        final uri = Uri.tryParse(entry.url);
        final host = (uri?.host.isNotEmpty ?? false) ? uri!.host : entry.url;
        return Material(
          color: c.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BriskRadius.md,
            side: BorderSide(color: c.borderSubtle),
          ),
          child: InkWell(
            borderRadius: BriskRadius.md,
            onTap: () => widget.onJumpToEvent(entry.msg.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
                vertical: 10.0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Icon(
                      LucideIcons.globe,
                      size: 16,
                      color: c.brandPrimary,
                    ),
                  ),
                  const SizedBox(width: 10.0),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.bodyCompact(
                            color: c.textPrimary,
                            weight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.url,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: BriskType.caption(
                            color: c.glacierAccent,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _formatDate(entry.msg.timestampMs, isRtl),
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  BriskIconButton(
                    tooltip: widget.strings.copy,
                    color: c.textSecondary,
                    icon: const Icon(LucideIcons.copy, size: 16),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: entry.url));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(widget.strings.copied),
                          duration: const Duration(milliseconds: 1400),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTagsTab(
    BuildContext context,
    Map<String, int> tagCounts,
    bool isRtl,
  ) {
    final c = context.briskColors;
    final activeFilter = widget.activeTagFilter;

    return ListView(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: BriskSpacing.sp12,
            vertical: 10.0,
          ),
          decoration: BoxDecoration(
            color: c.surface1,
            borderRadius: BriskRadius.md,
            border: Border.all(color: c.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.shieldCheck, size: 16, color: c.brandPrimary),
              const SizedBox(width: BriskSpacing.sp8),
              Expanded(
                child: Text(
                  isRtl
                      ? 'برچسب‌ها با رمزنگاری سرتاسری بین دستگاه‌های شما همگام می‌شوند و سرور نام آن‌ها را نمی‌بیند.'
                      : 'Tags sync end-to-end encrypted across your devices. The server cannot read tag names.',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (activeFilter != null) ...[
          const SizedBox(height: 10.0),
          Row(
            children: [
              Expanded(
                child: Text(
                  isRtl
                      ? 'فیلتر فعال: #$activeFilter'
                      : 'Active filter: #$activeFilter',
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: c.brandPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: widget.onClearTagFilter,
                icon: const Icon(LucideIcons.x, size: 14),
                label: Text(isRtl ? 'حذف فیلتر' : 'Clear filter'),
              ),
            ],
          ),
        ],
        const SizedBox(height: BriskSpacing.sp12),
        if (tagCounts.isEmpty)
          _EmptyState(
            icon: LucideIcons.hash,
            title: isRtl ? 'هنوز برچسبی ندارید' : 'No tags yet',
            subtitle: isRtl
                ? 'روی یک پیام راست‌کلیک یا نگه‌دارید و «برچسب‌ها» را بزنید، یا از #هشتگ در متن استفاده کنید.'
                : 'Open a message menu and choose "Tags", or write a #hashtag inside a note.',
            isRtl: isRtl,
          )
        else
          Wrap(
            spacing: BriskSpacing.sp8,
            runSpacing: BriskSpacing.sp8,
            children: tagCounts.entries.map((entry) {
              final isSelected = activeFilter == entry.key;
              final countText =
                  BriskDigits.localize('${entry.value}', isPersian: isRtl);
              return Material(
                key: ValueKey('saved-tag-chip-${entry.key}'),
                color: isSelected ? c.brandSubtle : c.surface1,
                shape: RoundedRectangleBorder(
                  borderRadius: BriskRadius.full,
                  side: BorderSide(
                    color: isSelected ? c.borderSelected : c.borderSubtle,
                  ),
                ),
                child: InkWell(
                  borderRadius: BriskRadius.full,
                  onTap: () {
                    if (isSelected) {
                      widget.onClearTagFilter();
                    } else {
                      widget.onFilterByTag(entry.key);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        BriskEmojiText(
                          '#${entry.key}',
                          style: BriskType.bodyCompact(
                            isPersian: BidiDetector.containsRtl(entry.key),
                            color: isSelected ? c.brandPrimary : c.textPrimary,
                            weight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          countText,
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: isSelected ? c.brandPrimary : c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(growable: false),
          ),
      ],
    );
  }

  Widget _buildPinnedTab(
    BuildContext context,
    List<ChatMessage> pinnedMessages,
    bool isRtl,
  ) {
    final c = context.briskColors;
    if (pinnedMessages.isEmpty) {
      return _EmptyState(
        icon: LucideIcons.pin,
        title: isRtl ? 'پیام سنجاق‌شده‌ای نیست' : 'No pinned messages',
        subtitle: isRtl
            ? 'پیام‌های مهم را سنجاق کنید تا همیشه اینجا در دسترس باشند.'
            : 'Pin important notes so they stay easy to jump back to here.',
        isRtl: isRtl,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(BriskSpacing.sp12),
      itemCount: pinnedMessages.length,
      separatorBuilder: (_, _) => const SizedBox(height: BriskSpacing.sp8),
      itemBuilder: (ctx, i) {
        final msg = pinnedMessages[i];
        final preview = msg.body.trim().isNotEmpty
            ? msg.body.trim()
            : (msg.mediaFilename?.trim().isNotEmpty ?? false)
                ? msg.mediaFilename!.trim()
                : (isRtl ? 'رسانه' : 'Media');
        final tags = effectiveTagsForSavedMessage(msg, widget.tagOverrides);
        return Material(
          key: ValueKey('saved-pinned-item-${msg.id}'),
          color: c.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BriskRadius.md,
            side: BorderSide(color: c.borderSubtle),
          ),
          child: InkWell(
            borderRadius: BriskRadius.md,
            onTap: () => widget.onJumpToEvent(msg.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BriskSpacing.sp12,
                vertical: 10.0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c.surface2,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Icon(
                      LucideIcons.pin,
                      size: 16,
                      color: c.brandPrimary,
                    ),
                  ),
                  const SizedBox(width: 10.0),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BriskEmojiText(
                          preview,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textDirection: BidiDetector.detect(
                            preview,
                            fallback: widget.strings.direction,
                          ),
                          style: BriskType.bodyCompact(
                            isPersian: BidiDetector.containsRtl(preview),
                            color: c.textPrimary,
                          ),
                        ),
                        if (tags.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in tags.take(5))
                                Text(
                                  '#$tag',
                                  style: BriskType.caption(
                                    isPersian: BidiDetector.containsRtl(tag),
                                    color: c.glacierAccent,
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          _formatDate(msg.timestampMs, isRtl),
                          style: BriskType.caption(
                            isPersian: isRtl,
                            color: c.textMuted,
                            tabular: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onEditTags != null)
                    BriskIconButton(
                      tooltip: isRtl ? 'برچسب‌ها' : 'Tags',
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.hash, size: 16),
                      onPressed: () => widget.onEditTags!(msg),
                    ),
                  BriskIconButton(
                    tooltip: widget.strings.unpin,
                    color: c.textSecondary,
                    icon: const Icon(LucideIcons.pinOff, size: 16),
                    onPressed: () => widget.onUnpinMessage(msg),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    super.key,
    required this.label,
    required this.count,
    required this.icon,
    required this.selected,
    required this.isRtl,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final bool selected;
  final bool isRtl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fg = selected ? c.brandOnPrimary : c.textSecondary;
    final bg = selected ? c.brandPrimary : c.surface2;
    final countText =
        count > 0 ? ' ${BriskDigits.localize('$count', isPersian: isRtl)}' : '';

    return Material(
      color: bg,
      borderRadius: BriskRadius.full,
      child: InkWell(
        borderRadius: BriskRadius.full,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                '$label$countText',
                style: BriskType.caption(
                  isPersian: isRtl,
                  color: fg,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                  tabular: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isRtl,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isRtl;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(BriskSpacing.sp24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BriskRadius.md,
                ),
                child: Icon(icon, size: 22, color: c.textMuted),
              ),
              const SizedBox(height: BriskSpacing.sp12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: BriskType.sectionTitle(
                  isPersian: isRtl,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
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

class _SavedMediaTile extends StatefulWidget {
  const _SavedMediaTile({
    required this.message,
    required this.mediaLoader,
    required this.onTap,
  });

  final ChatMessage message;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final VoidCallback onTap;

  @override
  State<_SavedMediaTile> createState() => _SavedMediaTileState();
}

class _SavedMediaTileState extends State<_SavedMediaTile> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _SavedMediaTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.mediaSourceJson != widget.message.mediaSourceJson) {
      _load();
    }
  }

  void _load() {
    final src = widget.message.mediaSourceJson;
    if (src == null || src.isEmpty) {
      _future = null;
      return;
    }
    if (src.startsWith('file://')) {
      final f = File(Uri.parse(src).toFilePath());
      _future = f.existsSync() ? f.readAsBytes() : null;
      return;
    }
    _future = widget.mediaLoader?.call(src);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isVideo = widget.message.mediaKind == 'video';
    return Material(
      color: c.surface2,
      borderRadius: BriskRadius.sm,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_future != null)
              FutureBuilder<Uint8List?>(
                future: _future,
                builder: (ctx, snap) {
                  if (snap.hasData &&
                      snap.data != null &&
                      snap.data!.isNotEmpty) {
                    return Image.memory(
                      snap.data!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
                  }
                  return Center(
                    child: Icon(
                      isVideo ? LucideIcons.video : LucideIcons.image,
                      size: 20,
                      color: c.textMuted,
                    ),
                  );
                },
              )
            else
              Center(
                child: Icon(
                  isVideo ? LucideIcons.video : LucideIcons.image,
                  size: 20,
                  color: c.textMuted,
                ),
              ),
            if (isVideo)
              Positioned(
                bottom: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: c.scrim,
                    borderRadius: BriskRadius.full,
                  ),
                  child: const Icon(
                    LucideIcons.play,
                    size: 12,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Phase 2C solid elevated dialog for editing encrypted tags on a saved message.
///
/// Returns the updated normalized tag list (including `[]` when all tags were
/// removed so the backend stores an explicit removal tombstone), or `null` if
/// the user cancelled.
Future<List<String>?> showSavedTagsEditorDialog(
  BuildContext context, {
  required List<String> initialTags,
  required List<String> suggestions,
  required bool isRtl,
  String? previewText,
}) {
  return showDialog<List<String>>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (ctx) => _SavedTagsEditorDialog(
      initialTags: initialTags,
      suggestions: suggestions,
      isRtl: isRtl,
      previewText: previewText,
    ),
  );
}

class _SavedTagsEditorDialog extends StatefulWidget {
  const _SavedTagsEditorDialog({
    required this.initialTags,
    required this.suggestions,
    required this.isRtl,
    this.previewText,
  });

  final List<String> initialTags;
  final List<String> suggestions;
  final bool isRtl;
  final String? previewText;

  @override
  State<_SavedTagsEditorDialog> createState() => _SavedTagsEditorDialogState();
}

class _SavedTagsEditorDialogState extends State<_SavedTagsEditorDialog> {
  final TextEditingController _inputCtrl = TextEditingController();
  late List<String> _tags;

  @override
  void initState() {
    super.initState();
    _tags = normalizeSavedTags(widget.initialTags);
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  void _addTag(String raw) {
    final normalized = normalizeSavedTag(raw);
    if (normalized.isEmpty) return;
    if (_tags.contains(normalized) || _tags.length >= maxSavedTagsPerMessage) {
      _inputCtrl.clear();
      return;
    }
    setState(() {
      _tags.add(normalized);
      _inputCtrl.clear();
    });
  }

  void _removeTag(String tag) {
    setState(() => _tags.remove(tag));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final isRtl = widget.isRtl;
    final remainingSuggestions = widget.suggestions
        .where((s) => !_tags.contains(s))
        .take(12)
        .toList(growable: false);

    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(BriskSpacing.sp20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BriskRadius.lg,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: c.brandSubtle,
                            borderRadius: BriskRadius.sm,
                            border: Border.all(color: c.borderSelected),
                          ),
                          child: Icon(
                            LucideIcons.hash,
                            size: 16,
                            color: c.brandPrimary,
                          ),
                        ),
                        const SizedBox(width: 10.0),
                        Expanded(
                          child: Text(
                            isRtl ? 'برچسب‌های پیام' : 'Message tags',
                            style: BriskType.sectionTitle(
                              isPersian: isRtl,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.previewText != null &&
                        widget.previewText!.trim().isNotEmpty) ...[
                      const SizedBox(height: 10.0),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface2,
                          borderRadius: BriskRadius.sm,
                        ),
                        child: Text(
                          widget.previewText!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: BriskType.caption(
                            isPersian: BidiDetector.containsRtl(
                              widget.previewText!,
                            ),
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: BriskSpacing.sp12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('saved-tag-input'),
                            controller: _inputCtrl,
                            autofocus: true,
                            textInputAction: TextInputAction.done,
                            onSubmitted: _addTag,
                            style: BriskType.bodyCompact(
                              isPersian: isRtl,
                              color: c.textPrimary,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: c.surface2,
                              hintText: isRtl
                                  ? 'مثلاً: کار، طراحی، ایده'
                                  : 'Add tag (e.g. work, design)',
                              hintStyle: BriskType.caption(
                                isPersian: isRtl,
                                color: c.textMuted,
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
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        FilledButton(
                          key: const ValueKey('saved-tag-add-btn'),
                          onPressed: () => _addTag(_inputCtrl.text),
                          style: FilledButton.styleFrom(
                            backgroundColor: c.brandPrimary,
                            foregroundColor: c.brandOnPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BriskRadius.sm,
                            ),
                          ),
                          child: Text(isRtl ? 'افزودن' : 'Add'),
                        ),
                      ],
                    ),
                    const SizedBox(height: BriskSpacing.sp12),
                    if (_tags.isEmpty)
                      Text(
                        isRtl
                            ? 'برچسبی انتخاب نشده است.'
                            : 'No tags assigned.',
                        style: BriskType.caption(
                          isPersian: isRtl,
                          color: c.textMuted,
                        ),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _tags.map((tag) {
                          return InputChip(
                            key: ValueKey('saved-editor-chip-$tag'),
                            label: Text('#$tag'),
                            onDeleted: () => _removeTag(tag),
                            deleteIcon: const Icon(LucideIcons.x, size: 14),
                            backgroundColor: c.brandSubtle,
                            labelStyle: BriskType.caption(
                              isPersian: BidiDetector.containsRtl(tag),
                              color: c.brandPrimary,
                              weight: FontWeight.w500,
                            ),
                            side: BorderSide(color: c.borderSelected),
                          );
                        }).toList(growable: false),
                      ),
                    if (remainingSuggestions.isNotEmpty) ...[
                      const SizedBox(height: BriskSpacing.sp12),
                      Text(
                        isRtl ? 'برچسب‌های موجود' : 'Existing tags',
                        style: BriskType.caption(
                          isPersian: isRtl,
                          color: c.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: remainingSuggestions.map((tag) {
                          return ActionChip(
                            label: Text('#$tag'),
                            onPressed: () => _addTag(tag),
                            backgroundColor: c.surface2,
                            labelStyle: BriskType.caption(
                              isPersian: BidiDetector.containsRtl(tag),
                              color: c.textSecondary,
                            ),
                            side: BorderSide(color: c.borderSubtle),
                          );
                        }).toList(growable: false),
                      ),
                    ],
                    const SizedBox(height: BriskSpacing.sp12),
                    Row(
                      children: [
                        Icon(
                          LucideIcons.shieldCheck,
                          size: 13,
                          color: c.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            isRtl
                                ? 'رمزنگاری‌شده — سرور نام برچسب‌ها را نمی‌بیند'
                                : 'Encrypted — server cannot read tag names',
                            style: BriskType.caption(
                              isPersian: isRtl,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14.0),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(null),
                          child: Text(isRtl ? 'انصراف' : 'Cancel'),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        FilledButton(
                          key: const ValueKey('saved-tag-save-btn'),
                          onPressed: () {
                            if (_inputCtrl.text.trim().isNotEmpty) {
                              _addTag(_inputCtrl.text);
                            }
                            Navigator.of(context).pop(List<String>.from(_tags));
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: c.brandPrimary,
                            foregroundColor: c.brandOnPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BriskRadius.sm,
                            ),
                          ),
                          child: Text(isRtl ? 'ذخیره' : 'Save'),
                        ),
                      ],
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
