import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/text_direction.dart';
import '../../../services/models.dart';
import '../../../state/app_controller.dart';
import '../../design/design_system.dart';
import '../settings_primitives.dart';

/// Data & Storage section (Phase 2C design language, zero blur/glow).
///
/// Displays per-account disk cache usage by type and by chat, configurable
/// size/expiry retention limits, and safe clear actions that never delete
/// encryption keys, drafts, or unsent queued messages.
class StorageSettingsSection extends StatefulWidget {
  const StorageSettingsSection({
    super.key,
    required this.controller,
    required this.onShowToast,
  });

  final AppController controller;
  final void Function(String message, {bool isError}) onShowToast;

  @override
  State<StorageSettingsSection> createState() => _StorageSettingsSectionState();
}

class _StorageSettingsSectionState extends State<StorageSettingsSection> {
  static const List<int> _kSizeLimitOptionsMb = [100, 250, 500, 1024, 2048, 0];
  static const List<int> _kExpiryOptionsDays = [7, 30, 90, 0];

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.controller.refreshCacheUsage());
      }
    });
  }

  String _keyStorageLabel() {
    if (!kIsWeb && Platform.isAndroid) return 'Android Keystore';
    if (!kIsWeb && Platform.isIOS) return 'iOS Keychain';
    if (!kIsWeb && Platform.isWindows) return 'Windows Credential Manager';
    if (!kIsWeb && Platform.isLinux) return 'Secret Service Keyring';
    return 'macOS Keychain';
  }

  String _formatBytes(int bytes, {required bool isPersian}) {
    final safe = bytes < 0 ? 0 : bytes;
    final String raw;
    if (safe < 1024) {
      raw = '$safe B';
    } else if (safe < 1024 * 1024) {
      raw = '${(safe / 1024).toStringAsFixed(1)} KB';
    } else if (safe < 1024 * 1024 * 1024) {
      raw = '${(safe / (1024 * 1024)).toStringAsFixed(1)} MB';
    } else {
      raw = '${(safe / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return BriskDigits.localize(raw, isPersian: isPersian);
  }

  String _sizeOptionLabel(int mb, {required bool isPersian}) {
    if (mb == 0) return isPersian ? 'نامحدود' : 'Unlimited';
    if (mb >= 1024) {
      final gb = mb ~/ 1024;
      return isPersian
          ? '${BriskDigits.localize('$gb', isPersian: true)} گیگابایت'
          : '$gb GB';
    }
    return isPersian
        ? '${BriskDigits.localize('$mb', isPersian: true)} مگابایت'
        : '$mb MB';
  }

  String _expiryOptionLabel(int days, {required bool isPersian}) {
    if (days == 0) return isPersian ? 'هرگز' : 'Never';
    return isPersian
        ? '${BriskDigits.localize('$days', isPersian: true)} روز'
        : '$days days';
  }

  Future<void> _updatePolicy({
    required int maxCacheSizeMb,
    required int expiryDays,
  }) async {
    if (_busy) return;
    final s = widget.controller.strings;
    setState(() => _busy = true);
    try {
      await widget.controller.updateCachePolicy(
        maxCacheSizeMb: maxCacheSizeMb,
        expiryDays: expiryDays,
      );
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'محدودیت کش ذخیره شد' : 'Cache limit updated',
        );
      }
    } catch (e) {
      if (mounted) {
        widget.onShowToast(
          s.isRtl ? 'ذخیره محدودیت ناموفق بود' : 'Could not update cache limit',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmClear({
    required bool clearMedia,
    required bool clearMessages,
    String? roomId,
    String? roomName,
  }) async {
    if (_busy) return;
    final s = widget.controller.strings;
    final isRtl = s.isRtl;

    final String title;
    final String message;
    final String toast;
    if (roomId != null) {
      final label = roomName ?? roomId;
      title = isRtl ? 'پاک‌سازی کش «$label»؟' : 'Clear cache for "$label"?';
      message = isRtl
          ? 'فایل‌ها و پیام‌های کش‌شده این گفتگو پاک می‌شوند. کلیدهای رمزنگاری، پیش‌نویس‌ها و پیام‌های ارسال‌نشده دست‌نخورده باقی می‌مانند.'
          : 'Cached media and messages for this chat will be removed. Encryption keys, drafts, and unsent messages stay safe.';
      toast = isRtl ? 'کش گفتگو پاک شد' : 'Chat cache cleared';
    } else if (clearMessages) {
      title = isRtl ? 'پاک‌سازی تمام کش؟' : 'Clear all cache?';
      message = isRtl
          ? 'تمام رسانه‌ها و تاریخچه کش‌شده محلی پاک می‌شوند و در صورت نیاز دوباره از سرور دریافت خواهند شد. کلیدهای رمزنگاری، پیش‌نویس‌ها و پیام‌های ارسال‌نشده شما کاملاً ایمن می‌مانند.'
          : 'All locally cached media and message history will be cleared and re-fetched when needed. Your encryption keys, drafts, and unsent messages are never deleted.';
      toast = isRtl ? 'تمام کش پاک شد' : 'Cache cleared';
    } else {
      title = isRtl ? 'پاک‌سازی کش رسانه؟' : 'Clear media cache?';
      message = isRtl
          ? 'تصاویر، ویدیوها، فایل‌ها و آواتارهای کش‌شده پاک می‌شوند. کلیدهای رمزنگاری، پیش‌نویس‌ها و پیام‌های ارسال‌نشده شما دست‌نخورده می‌مانند.'
          : 'Cached images, videos, files, and avatars will be removed. Encryption keys, drafts, and unsent messages stay safe.';
      toast = isRtl ? 'کش رسانه پاک شد' : 'Media cache cleared';
    }

    final confirmed = await showSettingsConfirmDialog(
      context,
      title: title,
      message: message,
      confirmLabel: isRtl ? 'پاک‌سازی' : 'Clear',
      cancelLabel: s.cancel,
      isPersian: isRtl,
      destructive: false,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.controller.clearDiskCache(
        clearMedia: clearMedia,
        clearMessages: clearMessages,
        roomId: roomId,
      );
      if (mounted) widget.onShowToast(toast);
    } catch (_) {
      if (mounted) {
        widget.onShowToast(
          isRtl ? 'پاک‌سازی کش ناموفق بود' : 'Failed to clear cache',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final colors = context.briskColors;
    final s = c.strings;
    final isRtl = s.isRtl;
    final usage = c.cacheUsage;

    final typeRows = <({IconData icon, String label, int bytes})>[
      (
        icon: LucideIcons.messageSquare,
        label: isRtl ? 'پیام‌ها' : 'Messages',
        bytes: usage.messagesBytes,
      ),
      (
        icon: LucideIcons.image,
        label: isRtl ? 'تصاویر' : 'Images',
        bytes: usage.imagesBytes,
      ),
      (
        icon: LucideIcons.video,
        label: isRtl ? 'ویدیوها' : 'Videos',
        bytes: usage.videosBytes,
      ),
      (
        icon: LucideIcons.mic,
        label: isRtl ? 'صدا' : 'Audio',
        bytes: usage.audioBytes,
      ),
      (
        icon: LucideIcons.file,
        label: isRtl ? 'فایل‌ها' : 'Files',
        bytes: usage.filesBytes,
      ),
      (
        icon: LucideIcons.circleUser,
        label: isRtl ? 'آواتارها' : 'Avatars',
        bytes: usage.avatarsBytes,
      ),
      if (usage.otherMediaBytes > 0)
        (
          icon: LucideIcons.hardDrive,
          label: isRtl ? 'سایر داده کش' : 'Other cached data',
          bytes: usage.otherMediaBytes,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Summary & breakdown by type
        SettingsGroupHeading(
          title: isRtl ? 'فضای کش‌شده' : 'Cache usage',
          isPersian: isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsActionRow(
              icon: LucideIcons.hardDrive,
              tone: SettingsIconTone.brand,
              title: _formatBytes(usage.totalBytes, isPersian: isRtl),
              subtitle: isRtl
                  ? 'حافظه رمزنگاری‌شده این حساب (جدا از کلیدها و پیش‌نویس‌ها)'
                  : 'Encrypted on-disk cache for this account (separate from keys & drafts).',
              isPersian: isRtl,
              trailing: BriskButton(
                label: isRtl ? 'بروزرسانی' : 'Refresh',
                variant: BriskButtonVariant.ghost,
                compact: true,
                isPersian: isRtl,
                onPressed: (c.isLoadingCacheUsage || _busy)
                    ? null
                    : () => unawaited(c.refreshCacheUsage()),
              ),
            ),
            for (final row in typeRows) ...[
              const SettingsDivider(indent: 54),
              SettingsKeyValueRow(
                icon: row.icon,
                label: row.label,
                value: _formatBytes(row.bytes, isPersian: isRtl),
                isPersian: isRtl,
              ),
            ],
            const SettingsDivider(indent: 54),
            SettingsActionRow(
              icon: LucideIcons.trash2,
              title: isRtl ? 'پاک‌سازی کش رسانه' : 'Clear media cache',
              subtitle: isRtl
                  ? 'حذف فایل‌های کش‌شده بدون دست‌زدن به کلیدها، پیش‌نویس‌ها و صف ارسال.'
                  : 'Remove cached media while keeping keys, drafts, and unsent messages.',
              isPersian: isRtl,
              trailing: BriskButton(
                label: isRtl ? 'پاک‌سازی رسانه' : 'Clear media',
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: isRtl,
                onPressed: (_busy || usage.mediaBytes == 0)
                    ? null
                    : () => _confirmClear(
                          clearMedia: true,
                          clearMessages: false,
                        ),
              ),
            ),
            const SettingsDivider(indent: 54),
            SettingsActionRow(
              icon: LucideIcons.rotateCcw,
              title: isRtl ? 'پاک‌سازی تمام کش' : 'Clear all cache',
              subtitle: isRtl
                  ? 'حذف پیام‌ها و رسانه‌های کش‌شده محلی (کلیدهای رمزنگاری، پیش‌نویس‌ها و صف ارسال حفظ می‌شوند).'
                  : 'Clear cached messages and media. Encryption keys, drafts, and queued sends stay safe.',
              isPersian: isRtl,
              trailing: BriskButton(
                label: isRtl ? 'پاک‌سازی همه' : 'Clear all',
                variant: BriskButtonVariant.secondary,
                compact: true,
                isPersian: isRtl,
                onPressed: (_busy || usage.totalBytes == 0)
                    ? null
                    : () => _confirmClear(
                          clearMedia: true,
                          clearMessages: true,
                        ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 22),

        // 2. Limits & automatic cleanup
        SettingsGroupHeading(
          title: isRtl ? 'محدودیت و پاک‌سازی خودکار' : 'Cache limits',
          isPersian: isRtl,
        ),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isRtl ? 'حداکثر حجم کش' : 'Maximum cache size',
                    style: BriskType.bodyCompact(
                      isPersian: isRtl,
                      color: colors.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mb in _kSizeLimitOptionsMb)
                        SettingsChoiceChip(
                          label: _sizeOptionLabel(mb, isPersian: isRtl),
                          selected: usage.maxCacheSizeMb == mb,
                          isPersian: isRtl,
                          onTap: () => _updatePolicy(
                            maxCacheSizeMb: mb,
                            expiryDays: usage.expiryDays,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SettingsDivider(indent: 14),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isRtl
                        ? 'حذف خودکار رسانه‌های استفاده‌نشده'
                        : 'Auto-clean unused media',
                    style: BriskType.bodyCompact(
                      isPersian: isRtl,
                      color: colors.textPrimary,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final days in _kExpiryOptionsDays)
                        SettingsChoiceChip(
                          label: _expiryOptionLabel(days, isPersian: isRtl),
                          selected: usage.expiryDays == days,
                          isPersian: isRtl,
                          onTap: () => _updatePolicy(
                            maxCacheSizeMb: usage.maxCacheSizeMb,
                            expiryDays: days,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 22),

        // 3. Usage by chat
        SettingsGroupHeading(
          title: isRtl ? 'مصرف به تفکیک گفتگو' : 'Usage by chat',
          isPersian: isRtl,
        ),
        SettingsGroupCard(
          children: usage.byRoom.isEmpty
              ? [
                  SettingsActionRow(
                    icon: LucideIcons.folderOpen,
                    title: isRtl
                        ? 'هنوز رسانه‌ای برای گفتگوها کش نشده است'
                        : 'No cached media recorded by chat yet',
                    subtitle: isRtl
                        ? 'با باز کردن تصاویر و فایل‌ها در گفتگوها، حجم هر گفتگو اینجا نمایش داده می‌شود.'
                        : 'Open media inside chats to see per-chat storage usage here.',
                    isPersian: isRtl,
                  ),
                ]
              : [
                  for (var i = 0; i < usage.byRoom.length; i++) ...[
                    if (i > 0) const SettingsDivider(indent: 58),
                    _buildRoomUsageRow(context, c, usage.byRoom[i], isRtl),
                  ],
                ],
        ),

        const SizedBox(height: 22),

        // 4. Local storage security
        SettingsGroupHeading(
          title: isRtl ? 'امنیت ذخیره‌سازی محلی' : 'Local storage security',
          isPersian: isRtl,
        ),
        SettingsGroupCard(
          children: [
            SettingsActionRow(
              icon: LucideIcons.keyRound,
              tone: SettingsIconTone.brand,
              title: _keyStorageLabel(),
              subtitle: isRtl
                  ? 'اعتبارنامه نشست و رمز پایگاه داده محلی در مخزن امن سیستم‌عامل نگهداری می‌شوند.'
                  : 'Session credentials and the local database key are protected by the OS secure store.',
              isPersian: isRtl,
            ),
            const SettingsDivider(indent: 58),
            SettingsActionRow(
              icon: LucideIcons.database,
              title: isRtl
                  ? 'پایگاه داده محلی رمزنگاری‌شده'
                  : 'Encrypted local database',
              subtitle: isRtl
                  ? 'رسانه‌ها، پیام‌های کش‌شده و کلیدها به‌صورت رمزنگاری‌شده و مجزا برای هر حساب ذخیره می‌شوند.'
                  : 'Cached media, messages, and cryptographic keys stay encrypted per account on disk.',
              isPersian: isRtl,
            ),
            const SettingsDivider(indent: 58),
            SettingsActionRow(
              icon: LucideIcons.eyeOff,
              title: isRtl
                  ? 'عدم واکشی خودکار پیش‌نمایش لینک'
                  : 'No automatic link previews',
              subtitle: isRtl
                  ? 'برای حفظ حریم خصوصی، سرور آدرس‌های ارسالی را خودکار بررسی نمی‌کند.'
                  : 'Brisk avoids automatic remote URL previews to prevent metadata leakage.',
              isPersian: isRtl,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRoomUsageRow(
    BuildContext context,
    AppController c,
    RoomCacheUsage entry,
    bool isRtl,
  ) {
    final colors = context.briskColors;
    final room = c.roomById(entry.roomId);
    final isSaved = c.isSavedMessagesRoom(entry.roomId);
    final name = isSaved
        ? (isRtl ? 'پیام‌های ذخیره‌شده' : 'Saved Messages')
        : (room?.displayName ?? entry.roomId);
    final countText = BriskDigits.localize('${entry.itemCount}', isPersian: isRtl);
    final subtitle = isRtl
        ? '${_formatBytes(entry.totalBytes, isPersian: true)} · $countText مورد'
        : '${_formatBytes(entry.totalBytes, isPersian: false)} · $countText item${entry.itemCount == 1 ? '' : 's'}';
    final seed = (room != null && room.isDirect
            ? c.directPeerUserId(room)
            : null) ??
        room?.avatarColorSeed ??
        entry.roomId;
    final avatarColor =
        isSaved ? colors.brandPrimary : BriskAvatarHelper.toneFor(seed, colors);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          BriskAvatar(
            size: 36,
            color: avatarColor,
            initials: BriskAvatarHelper.initialsFor(name),
            borderColor: Colors.transparent,
            imageBytes: isSaved ? null : c.cachedAvatarBytes(room?.avatarUrl),
            imageKey: isSaved ? null : room?.avatarUrl,
            imageLoader: !isSaved && room?.avatarUrl != null
                ? () => c.getAvatarBytes(room!.avatarUrl!, roomId: room.id)
                : null,
            child: isSaved
                ? Icon(
                    LucideIcons.bookmark,
                    color: colors.brandOnPrimary,
                    size: 16,
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.bodyCompact(
                    isPersian: BidiDetector.containsRtl(name),
                    color: colors.textPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.caption(
                    isPersian: isRtl,
                    color: colors.textMuted,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          BriskButton(
            label: isRtl ? 'پاک‌سازی' : 'Clear',
            variant: BriskButtonVariant.secondary,
            compact: true,
            isPersian: isRtl,
            onPressed: _busy
                ? null
                : () => _confirmClear(
                      clearMedia: true,
                      clearMessages: true,
                      roomId: entry.roomId,
                      roomName: name,
                    ),
          ),
        ],
      ),
    );
  }
}
