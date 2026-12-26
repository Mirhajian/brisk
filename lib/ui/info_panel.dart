import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/localization.dart';
import '../core/theme.dart';
import '../services/models.dart';
import 'widgets/brisk_icons.dart';
import 'widgets/media_lightbox.dart';

enum _InfoTab { members, media, files, links, security }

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
    if (oldWidget.room.id != widget.room.id && widget.room.isDirect && _tab == _InfoTab.members) {
      _tab = _InfoTab.media;
    }
  }

  Color _avatarBase(String id) {
    const palette = [
      Color(0xFF4F8FF7),
      Color(0xFF39A87B),
      Color(0xFFE08B3E),
      Color(0xFFD9647A),
      Color(0xFF816EE8),
      Color(0xFF3FA6B8),
      Color(0xFF2EA66B),
      Color(0xFFE06D53),
      Color(0xFF5B86E5),
      Color(0xFFC471ED),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, c) => (acc * 37 + c) & 0x7fffffff);
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.strings;
    final room = widget.room;
    final avatarColor = room.isAdminRoom ? const Color(0xFFE88D38) : _avatarBase(room.id);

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

    return Material(
      color: p.infoBg,
      child: Container(
        width: 288,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: p.divider)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 58,
              padding: const EdgeInsets.fromLTRB(14, 6, 10, 0),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.divider))),
              child: Row(
                children: [
                  Text(s.roomInfo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Column(
                children: [
                  BriskAvatar(
                    initials: room.initials,
                    color: avatarColor,
                    size: 66,
                    fontSize: 21,
                    imageLoader: room.avatarUrl != null && widget.avatarLoader != null
                        ? () => widget.avatarLoader!(room.avatarUrl!)
                        : null,
                    child: room.isAdminRoom
                        ? const Icon(Icons.terminal_rounded, color: Colors.white, size: 28)
                        : null,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    room.displayName,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    room.isDirect
                        ? (room.isEncrypted ? 'End-to-end encrypted' : 'Private chat')
                        : '${room.memberCount} ${s.members}',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: p.mutedText),
                  ),
                  if (room.topic != null && room.topic!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      room.topic!,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.mutedText),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (widget.onVoiceCall != null)
                        _QuickActionButton(
                          icon: Icons.call_outlined,
                          label: s.call,
                          onTap: widget.onVoiceCall!,
                        ),
                      if (widget.onVideoCall != null)
                        _QuickActionButton(
                          icon: Icons.videocam_outlined,
                          label: s.videoCall,
                          onTap: widget.onVideoCall!,
                        ),
                      _QuickActionButton(
                        icon: widget.isMuted
                            ? Icons.notifications_off_rounded
                            : Icons.notifications_active_outlined,
                        label: widget.isMuted ? s.unmute : s.mute,
                        active: widget.isMuted,
                        onTap: widget.onToggleMute,
                      ),
                      if (widget.onSearchTap != null)
                        _QuickActionButton(
                          icon: Icons.search_rounded,
                          label: s.search,
                          onTap: widget.onSearchTap!,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.divider),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  if (!room.isDirect)
                    Expanded(
                      child: _TabChip(
                        label: s.members,
                        active: _tab == _InfoTab.members,
                        onTap: () => setState(() => _tab = _InfoTab.members),
                      ),
                    ),
                  Expanded(
                    child: _TabChip(
                      label: s.mediaTab,
                      active: _tab == _InfoTab.media,
                      onTap: () => setState(() => _tab = _InfoTab.media),
                    ),
                  ),
                  Expanded(
                    child: _TabChip(
                      label: s.filesTab,
                      active: _tab == _InfoTab.files,
                      onTap: () => setState(() => _tab = _InfoTab.files),
                    ),
                  ),
                  Expanded(
                    child: _TabChip(
                      label: s.linksTab,
                      active: _tab == _InfoTab.links,
                      onTap: () => setState(() => _tab = _InfoTab.links),
                    ),
                  ),
                  Expanded(
                    child: _TabChip(
                      label: s.securityTab,
                      active: _tab == _InfoTab.security,
                      onTap: () => setState(() => _tab = _InfoTab.security),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.divider),
            Expanded(
              child: switch (_tab) {
                _InfoTab.members => _buildMembersList(p, s),
                _InfoTab.media => _buildMediaGrid(p, s, mediaMsgs),
                _InfoTab.files => _buildFilesList(p, s, fileMsgs),
                _InfoTab.links => _buildLinksList(p, s, linkItems),
                _InfoTab.security => _buildSecurityView(p, s, room),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMembersList(BriskPalette p, AppStrings s) {
    if (widget.members.isEmpty) {
      return Center(
        child: Text(s.members, style: TextStyle(fontSize: 12, color: p.mutedText)),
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
                  initials: m.displayName.isNotEmpty ? m.displayName[0].toUpperCase() : '?',
                  color: _avatarBase(m.userId),
                  size: 32,
                  fontSize: 12,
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
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                      ),
                      Text(
                        m.userId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: p.mutedText),
                      ),
                    ],
                  ),
                ),
                if (!widget.room.isDirect && m.role != 'Member')
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      m.role,
                      style: TextStyle(fontSize: 9.5, color: p.accent, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMediaGrid(BriskPalette p, AppStrings s, List<ChatMessage> mediaMsgs) {
    if (mediaMsgs.isEmpty || widget.mediaLoader == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(s.noSharedMedia, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: p.mutedText)),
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

  Widget _buildFilesList(BriskPalette p, AppStrings s, List<ChatMessage> fileMsgs) {
    if (fileMsgs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(s.noSharedFiles, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: p.mutedText)),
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
                  color: p.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  switch (m.mediaKind) {
                    'video' => Icons.videocam_rounded,
                    'audio' => Icons.mic_rounded,
                    _ => Icons.insert_drive_file_rounded,
                  },
                  size: 17,
                  color: p.accent,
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
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                    ),
                    Text(
                      m.senderName,
                      style: TextStyle(fontSize: 10.5, color: p.mutedText),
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

  Widget _buildLinksList(BriskPalette p, AppStrings s, List<String> links) {
    if (links.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(s.noSharedLinks, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: p.mutedText)),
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
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            Clipboard.setData(ClipboardData(text: url));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(s.linkCopied), duration: const Duration(milliseconds: 1200)),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 17, color: p.accent),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(host, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      Text(
                        url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: p.mutedText),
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

  Widget _buildSecurityView(BriskPalette p, AppStrings s, RoomSummary room) {
    final enc = widget.encryptionStatus;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _InfoRow(
          icon: room.isEncrypted ? Icons.lock_rounded : Icons.lock_open_rounded,
          label: room.isEncrypted ? s.encrypted : s.unencrypted,
          color: room.isEncrypted ? const Color(0xFF3CCB7F) : p.mutedText,
        ),
        const SizedBox(height: 10),
        _InfoRow(
          icon: Icons.tag_rounded,
          label: '${s.roomId}\n${room.id}',
          onTap: () => Clipboard.setData(ClipboardData(text: room.id)),
        ),
        if (room.canonicalAlias != null && room.canonicalAlias!.isNotEmpty) ...[
          const SizedBox(height: 10),
          _InfoRow(
            icon: Icons.alternate_email_rounded,
            label: room.canonicalAlias!,
            onTap: () => Clipboard.setData(ClipboardData(text: room.canonicalAlias!)),
          ),
        ],
        if (enc != null) ...[
          const Divider(height: 22),
          Text(s.security, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.codeBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.divider),
            ),
            child: Text(
              'Device: ${enc.deviceId}\n'
              'Recovery: ${enc.recoveryState}\n'
              'Backup: ${enc.backupState}\n'
              'Cross-signing: ${enc.isCrossSigningReady ? "Ready" : "Pending"}',
              style: TextStyle(fontSize: 11, color: p.mutedText, height: 1.5),
            ),
          ),
        ],
        if (room.isAdminRoom) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.orangeAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_rounded, size: 16, color: Colors.orangeAccent),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Conduit Admin Room. Destructive commands prompt for confirmation before sending.',
                    style: TextStyle(fontSize: 12),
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

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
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
                color: active ? p.accent.withValues(alpha: 0.22) : p.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: active ? p.accent : p.mutedText),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(fontSize: 10.5, color: active ? p.accent : p.mutedText),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: active ? p.accent : Colors.transparent, width: 2),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.8,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? p.accent : p.mutedText,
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
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (_, snap) {
        final bytes = snap.data;
        if (bytes == null) {
          return Container(color: context.palette.codeBg);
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
              borderRadius: BorderRadius.circular(5),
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
    this.color,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: color ?? p.mutedText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label, style: TextStyle(fontSize: 12, color: color)),
            ),
          ],
        ),
      ),
    );
  }
}
