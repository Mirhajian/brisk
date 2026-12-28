import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/localization.dart';
import '../core/text_direction.dart';
import '../services/models.dart';
import 'design/design_system.dart';
import 'widgets/media_lightbox.dart';

enum _InfoTab { members, media, files, links, security }

/// Compact trailing room/contact inspection drawer (`DESIGN.md` Phase 2C).
///
/// Flat tonal `surface1` chrome with `1px` `BorderDirectional.start`,
/// canonical `BriskAvatarHelper` colors/initials, honest `RoomEncryptionState`
/// warnings (zero lock noise on encrypted headers; clear amber warning on
/// unencrypted/unknown rooms), Lucide icons, and full RTL + Persian digits.
class InfoPanel extends StatefulWidget {
  const InfoPanel({
    super.key,
    required this.room,
    required this.members,
    required this.messages,
    required this.isMuted,
    required this.onToggleMute,
    this.onSearchTap,
    this.onVoiceCall,
    this.onVideoCall,
    this.mediaLoader,
    this.avatarLoader,
    this.encryptionStatus,
    required this.strings,
    required this.onClose,
  });

  final RoomSummary room;
  final List<RoomMember> members;
  final List<ChatMessage> messages;
  final bool isMuted;
  final VoidCallback onToggleMute;
  final VoidCallback? onSearchTap;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final Future<Uint8List?> Function(String mediaSourceJson)? mediaLoader;
  final Future<Uint8List?> Function(String mxcUrl)? avatarLoader;
  final EncryptionStatus? encryptionStatus;
  final AppStrings strings;
  final VoidCallback onClose;

  @override
  State<InfoPanel> createState() => _InfoPanelState();
}

class _InfoPanelState extends State<InfoPanel> {
  late _InfoTab _tab;
  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>()]+');

  @override
  void initState() {
    super.initState();
    _tab = widget.room.isDirect ? _InfoTab.media : _InfoTab.members;
  }

  @override
  void didUpdateWidget(covariant InfoPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.id != widget.room.id &&
        widget.room.isDirect &&
        _tab == _InfoTab.members) {
      _tab = _InfoTab.media;
    }
  }

  String _localizeState(String raw, bool isRtl) {
    final normalized = raw.trim().toLowerCase();
    return switch (normalized) {
      'enabled' || 'active' => isRtl ? 'فعال' : 'Enabled',
      'disabled' || 'inactive' || 'none' => isRtl ? 'غیرفعال' : 'Disabled',
      'incomplete' => isRtl ? 'ناقص' : 'Incomplete',
      'enabling' => isRtl ? 'در حال فعال‌سازی' : 'Enabling',
      'disabling' => isRtl ? 'در حال غیرفعال‌سازی' : 'Disabling',
      'unknown' || '' => isRtl ? 'نامشخص' : 'Unknown',
      _ => raw,
    };
  }

  void _copy(String value, {String? feedback}) {
    Clipboard.setData(ClipboardData(text: value));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(feedback ?? widget.strings.copied),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final s = widget.strings;
    final isRtl = s.isRtl;
    final room = widget.room;
    final avatarColor = BriskAvatarHelper.toneFor(room.avatarColorSeed, c);
    final nameIsPersian = BidiDetector.containsRtl(room.displayName);

    final mediaMsgs = widget.messages
        .where((m) => m.mediaKind == 'image' && m.mediaSourceJson != null)
        .toList()
        .reversed
        .toList();
    final fileMsgs = widget.messages
        .where((m) => m.mediaKind != null && m.mediaKind != 'image')
        .toList()
        .reversed
        .toList();
    final linkItems = <String>[];
    for (final m in widget.messages.reversed) {
      for (final match in _urlRegex.allMatches(m.body)) {
        final u = match.group(0);
        if (u != null && !linkItems.contains(u)) linkItems.add(u);
      }
    }

    final memberCountLabel = BriskDigits.localize(
      '${room.memberCount}',
      isPersian: isRtl,
    );

    return Directionality(
      textDirection: s.direction,
      child: Material(
        color: c.surface1,
        child: Container(
          width: 288,
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: c.borderSubtle, width: 1.0),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 58,
                padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 8, 0),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: c.borderSubtle, width: 1.0),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.roomInfo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.labelStrong(
                          isPersian: isRtl,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    BriskIconButton(
                      tooltip: s.close,
                      size: 36,
                      iconSize: 18,
                      color: c.textSecondary,
                      icon: const Icon(LucideIcons.x),
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  children: [
                    BriskAvatar(
                      initials: BriskAvatarHelper.initialsFor(room.displayName),
                      color: avatarColor,
                      size: 64,
                      fontSize: 21,
                      imageKey: room.avatarUrl,
                      imageLoader:
                          room.avatarUrl != null && widget.avatarLoader != null
                              ? () => widget.avatarLoader!(room.avatarUrl!)
                              : null,
                      child: room.isAdminRoom
                          ? Icon(
                              LucideIcons.terminal,
                              color: BriskAvatarHelper.foregroundFor(
                                avatarColor,
                                c,
                              ),
                              size: 26,
                            )
                          : null,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      room.displayName,
                      textAlign: TextAlign.center,
                      textDirection: BidiDetector.detect(
                        room.displayName,
                        fallback: s.direction,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.sectionTitle(
                        isPersian: nameIsPersian,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      room.isDirect
                          ? (isRtl ? 'گفتگوی خصوصی' : 'Private chat')
                          : '$memberCountLabel ${s.members}',
                      textAlign: TextAlign.center,
                      style: BriskType.caption(
                        isPersian: isRtl,
                        color: c.textMuted,
                        tabular: true,
                      ),
                    ),
                    if (room.encryptionState != RoomEncryptionState.encrypted) ...[
                      const SizedBox(height: BriskSpacing.sp8),
                      BriskUnencryptedWarning(
                        state: room.encryptionState,
                        compact: false,
                        isPersian: isRtl,
                      ),
                    ],
                    if (room.topic != null && room.topic!.isNotEmpty) ...[
                      const SizedBox(height: BriskSpacing.sp8),
                      Text(
                        room.topic!,
                        textAlign: TextAlign.center,
                        textDirection: BidiDetector.detect(
                          room.topic!,
                          fallback: s.direction,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.caption(
                          isPersian: BidiDetector.containsRtl(room.topic!),
                          color: c.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: BriskSpacing.sp12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        if (widget.onVoiceCall != null)
                          _QuickActionButton(
                            icon: LucideIcons.phone,
                            label: s.call,
                            isPersian: isRtl,
                            onTap: widget.onVoiceCall!,
                          ),
                        if (widget.onVideoCall != null)
                          _QuickActionButton(
                            icon: LucideIcons.video,
                            label: s.videoCall,
                            isPersian: isRtl,
                            onTap: widget.onVideoCall!,
                          ),
                        _QuickActionButton(
                          icon: widget.isMuted
                              ? LucideIcons.bellOff
                              : LucideIcons.bell,
                          label: widget.isMuted ? s.unmute : s.mute,
                          isPersian: isRtl,
                          active: widget.isMuted,
                          onTap: widget.onToggleMute,
                        ),
                        if (widget.onSearchTap != null)
                          _QuickActionButton(
                            icon: LucideIcons.search,
                            label: s.search,
                            isPersian: isRtl,
                            onTap: widget.onSearchTap!,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: c.borderSubtle),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    if (!room.isDirect)
                      Expanded(
                        child: _TabChip(
                          label: s.members,
                          isPersian: isRtl,
                          active: _tab == _InfoTab.members,
                          onTap: () => setState(() => _tab = _InfoTab.members),
                        ),
                      ),
                    Expanded(
                      child: _TabChip(
                        label: s.mediaTab,
                        isPersian: isRtl,
                        active: _tab == _InfoTab.media,
                        onTap: () => setState(() => _tab = _InfoTab.media),
                      ),
                    ),
                    Expanded(
                      child: _TabChip(
                        label: s.filesTab,
                        isPersian: isRtl,
                        active: _tab == _InfoTab.files,
                        onTap: () => setState(() => _tab = _InfoTab.files),
                      ),
                    ),
                    Expanded(
                      child: _TabChip(
                        label: s.linksTab,
                        isPersian: isRtl,
                        active: _tab == _InfoTab.links,
                        onTap: () => setState(() => _tab = _InfoTab.links),
                      ),
                    ),
                    Expanded(
                      child: _TabChip(
                        label: s.securityTab,
                        isPersian: isRtl,
                        active: _tab == _InfoTab.security,
                        onTap: () => setState(() => _tab = _InfoTab.security),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: c.borderSubtle),
              Expanded(
                child: switch (_tab) {
                  _InfoTab.members => _buildMembersList(c, s),
                  _InfoTab.media => _buildMediaGrid(c, s, mediaMsgs),
                  _InfoTab.files => _buildFilesList(c, s, fileMsgs),
                  _InfoTab.links => _buildLinksList(c, s, linkItems),
                  _InfoTab.security => _buildSecurityView(c, s, room),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMembersList(BriskColors c, AppStrings s) {
    if (widget.members.isEmpty) {
      return Center(
        child: Text(
          s.members,
          style: BriskType.caption(isPersian: s.isRtl, color: c.textMuted),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: widget.members.length,
      itemBuilder: (_, i) {
        final m = widget.members[i];
        return Tooltip(
          message: m.userId,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                BriskAvatar(
                  initials: BriskAvatarHelper.initialsFor(m.displayName),
                  color: BriskAvatarHelper.toneFor(m.userId, c),
                  size: 32,
                  fontSize: 12,
                  imageKey: m.avatarUrl,
                  imageLoader: m.avatarUrl != null && widget.avatarLoader != null
                      ? () => widget.avatarLoader!(m.avatarUrl!)
                      : null,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.caption(
                          isPersian: BidiDetector.containsRtl(m.displayName),
                          color: c.textPrimary,
                          weight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        m.userId,
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.micro(
                          color: c.textMuted,
                          tabular: false,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!widget.room.isDirect && m.role != 'Member')
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.brandSubtle,
                      borderRadius: BriskRadius.sm,
                    ),
                    child: Text(
                      m.role,
                      style: BriskType.micro(
                        color: c.brandText,
                        weight: FontWeight.w600,
                        tabular: false,
                      ).copyWith(fontSize: 10),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMediaGrid(
    BriskColors c,
    AppStrings s,
    List<ChatMessage> mediaMsgs,
  ) {
    if (mediaMsgs.isEmpty || widget.mediaLoader == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            s.noSharedMedia,
            textAlign: TextAlign.center,
            style: BriskType.caption(isPersian: s.isRtl, color: c.textMuted),
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: mediaMsgs.length,
      itemBuilder: (_, i) => _MediaThumbTile(
        mediaSourceJson: mediaMsgs[i].mediaSourceJson!,
        mediaLoader: widget.mediaLoader!,
        title: mediaMsgs[i].senderName,
      ),
    );
  }

  Widget _buildFilesList(
    BriskColors c,
    AppStrings s,
    List<ChatMessage> fileMsgs,
  ) {
    if (fileMsgs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            s.noSharedFiles,
            textAlign: TextAlign.center,
            style: BriskType.caption(isPersian: s.isRtl, color: c.textMuted),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: fileMsgs.length,
      itemBuilder: (_, i) {
        final m = fileMsgs[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: c.brandSubtle,
                  borderRadius: BriskRadius.sm,
                ),
                alignment: Alignment.center,
                child: Icon(
                  switch (m.mediaKind) {
                    'video' => LucideIcons.video,
                    'audio' => LucideIcons.mic,
                    _ => LucideIcons.fileText,
                  },
                  size: 16,
                  color: c.brandText,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m.mediaFilename ?? m.body,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.caption(
                        isPersian:
                            BidiDetector.containsRtl(m.mediaFilename ?? m.body),
                        color: c.textPrimary,
                        weight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      m.senderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BriskType.micro(
                        isPersian: BidiDetector.containsRtl(m.senderName),
                        color: c.textMuted,
                        tabular: false,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLinksList(BriskColors c, AppStrings s, List<String> links) {
    if (links.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            s.noSharedLinks,
            textAlign: TextAlign.center,
            style: BriskType.caption(isPersian: s.isRtl, color: c.textMuted),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: links.length,
      itemBuilder: (_, i) {
        final url = links[i];
        final host = Uri.tryParse(url)?.host ?? url;
        return InkWell(
          borderRadius: BriskRadius.sm,
          onTap: () => _copy(url, feedback: s.linkCopied),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                Icon(LucideIcons.link2, size: 16, color: c.brandText),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        host,
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.caption(
                          color: c.textPrimary,
                          weight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        url,
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BriskType.micro(
                          color: c.textMuted,
                          tabular: false,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSecurityView(BriskColors c, AppStrings s, RoomSummary room) {
    final enc = widget.encryptionStatus;
    final isRtl = s.isRtl;
    final encState = room.encryptionState;
    final isEncrypted = encState == RoomEncryptionState.encrypted;
    final isNotEncrypted = encState == RoomEncryptionState.notEncrypted;

    final encTitle = isEncrypted
        ? s.encrypted
        : (isNotEncrypted
            ? (isRtl ? 'رمزنگاری نشده' : 'Not encrypted')
            : (isRtl ? 'وضعیت رمزنگاری نامشخص' : 'Encryption unverified'));

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (!isEncrypted)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.statusWarningSubtle,
              borderRadius: BriskRadius.md,
              border: Border.all(color: c.statusWarningBorder, width: 1.0),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isNotEncrypted
                      ? LucideIcons.shieldOff
                      : LucideIcons.shieldAlert,
                  size: 16,
                  color: c.statusWarning,
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Expanded(
                  child: Text(
                    encTitle,
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: c.statusWarning,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          _InfoRow(
            icon: LucideIcons.shieldCheck,
            label: encTitle,
            isPersian: isRtl,
            color: c.glacierAccent,
          ),
        const SizedBox(height: 10),
        _InfoRow(
          icon: LucideIcons.hash,
          label: '${s.roomId}\n${room.id}',
          isPersian: isRtl,
          onTap: () => _copy(room.id),
        ),
        if (room.canonicalAlias != null && room.canonicalAlias!.isNotEmpty) ...[
          const SizedBox(height: 10),
          _InfoRow(
            icon: LucideIcons.atSign,
            label: room.canonicalAlias!,
            isPersian: false,
            onTap: () => _copy(room.canonicalAlias!),
          ),
        ],
        if (enc != null) ...[
          Divider(height: 22, color: c.borderSubtle),
          Text(
            s.security,
            style: BriskType.caption(
              isPersian: isRtl,
              color: c.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BriskRadius.md,
              border: Border.all(color: c.borderSubtle, width: 1.0),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _KeyValLine(
                  label: isRtl ? 'شناسه دستگاه' : 'Device',
                  value: enc.deviceId,
                  monospace: true,
                  isPersian: isRtl,
                ),
                const SizedBox(height: 4),
                _KeyValLine(
                  label: isRtl ? 'بازیابی کلید' : 'Recovery',
                  value: _localizeState(enc.recoveryState, isRtl),
                  isPersian: isRtl,
                ),
                const SizedBox(height: 4),
                _KeyValLine(
                  label: isRtl ? 'پشتیبان کلید' : 'Backup',
                  value: _localizeState(enc.backupState, isRtl),
                  isPersian: isRtl,
                ),
                const SizedBox(height: 4),
                _KeyValLine(
                  label: isRtl ? 'امضای متقابل' : 'Cross-signing',
                  value: enc.isCrossSigningReady
                      ? (isRtl ? 'آماده' : 'Ready')
                      : (isRtl ? 'نیاز به تنظیم' : 'Needs setup'),
                  isPersian: isRtl,
                ),
              ],
            ),
          ),
        ],
        if (room.isAdminRoom) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.statusWarningSubtle,
              borderRadius: BriskRadius.md,
              border: Border.all(color: c.statusWarningBorder, width: 1.0),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(LucideIcons.shield, size: 16, color: c.statusWarning),
                const SizedBox(width: BriskSpacing.sp8),
                Expanded(
                  child: Text(
                    isRtl
                        ? 'اتاق مدیریت سرور. دستورات مخرب پیش از ارسال نیاز به تایید دارند.'
                        : 'Server Admin Room. Destructive commands prompt for confirmation before sending.',
                    style: BriskType.caption(
                      isPersian: isRtl,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _KeyValLine extends StatelessWidget {
  const _KeyValLine({
    required this.label,
    required this.value,
    required this.isPersian,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool isPersian;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label: ',
          style: BriskType.micro(
            isPersian: isPersian,
            color: c.textMuted,
            tabular: false,
          ),
        ),
        Expanded(
          child: Text(
            value,
            textDirection: monospace ? TextDirection.ltr : null,
            style: monospace
                ? BriskType.mono(fontSize: 11, color: c.textSecondary)
                : BriskType.micro(
                    isPersian: isPersian,
                    color: c.textSecondary,
                    tabular: false,
                  ),
          ),
        ),
      ],
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.isPersian,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final bool isPersian;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.md,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: active ? c.surfaceSelected : c.surface2,
                borderRadius: BriskRadius.md,
                border: Border.all(
                  color: active ? c.borderSelected : c.borderSubtle,
                  width: 1.0,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                icon,
                size: 17,
                color: active ? c.brandText : c.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: BriskType.micro(
                isPersian: isPersian,
                color: active ? c.brandText : c.textMuted,
                tabular: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.isPersian,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool isPersian;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? c.brandPrimary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: BriskType.micro(
            isPersian: isPersian,
            color: active ? c.brandText : c.textMuted,
            weight: active ? FontWeight.w600 : FontWeight.w500,
            tabular: false,
          ),
        ),
      ),
    );
  }
}

class _MediaThumbTile extends StatefulWidget {
  const _MediaThumbTile({
    required this.mediaSourceJson,
    required this.mediaLoader,
    this.title,
  });

  final String mediaSourceJson;
  final Future<Uint8List?> Function(String) mediaLoader;
  final String? title;

  @override
  State<_MediaThumbTile> createState() => _MediaThumbTileState();
}

class _MediaThumbTileState extends State<_MediaThumbTile> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.mediaLoader(widget.mediaSourceJson);
  }

  @override
  void didUpdateWidget(covariant _MediaThumbTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaSourceJson != widget.mediaSourceJson ||
        oldWidget.mediaLoader != widget.mediaLoader) {
      _future = widget.mediaLoader(widget.mediaSourceJson);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return Container(
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BriskRadius.sm,
            ),
            alignment: Alignment.center,
            child: snap.connectionState == ConnectionState.waiting
                ? const SizedBox.shrink()
                : Icon(LucideIcons.imageOff, size: 16, color: c.textMuted),
          );
        }
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => showMediaLightbox(
              context: context,
              bytes: bytes,
              title: widget.title,
            ),
            child: ClipRRect(
              borderRadius: BriskRadius.sm,
              child: Image.memory(bytes, fit: BoxFit.cover),
            ),
          ),
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.isPersian,
    this.color,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isPersian;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: color ?? c.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: BriskType.caption(
                  isPersian: isPersian,
                  color: color ?? c.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
