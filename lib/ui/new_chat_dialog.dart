import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/text_direction.dart';
import '../services/models.dart';
import '../state/app_controller.dart';
import 'design/design_system.dart';

enum _NewChatTab { dm, group, join }

Future<void> showNewChatDialog(BuildContext context, AppController controller) {
  return showDialog<void>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _NewChatDialog(controller: controller),
  );
}

class _NewChatDialog extends StatefulWidget {
  const _NewChatDialog({required this.controller});

  final AppController controller;

  @override
  State<_NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends State<_NewChatDialog> {
  _NewChatTab _tab = _NewChatTab.dm;
  final _dmCtrl = TextEditingController();
  final _groupNameCtrl = TextEditingController();
  final _groupTopicCtrl = TextEditingController();
  final _inviteCtrl = TextEditingController();
  final _joinCtrl = TextEditingController();
  final List<UserDirectoryEntry> _selectedMembers = [];
  Timer? _memberSearchDebounce;
  bool _encrypted = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _memberSearchDebounce?.cancel();
    _dmCtrl.dispose();
    _groupNameCtrl.dispose();
    _groupTopicCtrl.dispose();
    _inviteCtrl.dispose();
    _joinCtrl.dispose();
    super.dispose();
  }

  void _onMemberQueryChanged(String value) {
    _memberSearchDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      unawaited(widget.controller.searchUsersDirectory(''));
      setState(() {});
      return;
    }
    setState(() {});
    _memberSearchDebounce = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      unawaited(widget.controller.searchUsersDirectory(trimmed));
    });
  }

  void _addSelectedMember(UserDirectoryEntry entry) {
    final normalizedId = entry.userId.trim();
    if (normalizedId.isEmpty) return;
    final already = _selectedMembers.any(
      (m) => m.userId.toLowerCase() == normalizedId.toLowerCase(),
    );
    if (!already) {
      _selectedMembers.add(entry);
    }
    _inviteCtrl.clear();
    _memberSearchDebounce?.cancel();
    unawaited(widget.controller.searchUsersDirectory(''));
    setState(() {});
  }

  void _addManualMembersFromInput() {
    final raw = _inviteCtrl.text.trim();
    if (raw.isEmpty) return;
    final server = widget.controller.session?.serverName ?? '';
    final parts = raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    for (final part in parts) {
      final userId = (part.startsWith('@') && part.contains(':'))
          ? part
          : (server.isNotEmpty
              ? '@${part.replaceFirst(RegExp(r'^@+'), '')}:$server'
              : part);
      final already = _selectedMembers.any(
        (m) => m.userId.toLowerCase() == userId.toLowerCase(),
      );
      if (!already) {
        _selectedMembers.add(UserDirectoryEntry(userId: userId));
      }
    }
    _inviteCtrl.clear();
    _memberSearchDebounce?.cancel();
    unawaited(widget.controller.searchUsersDirectory(''));
    setState(() {});
  }

  void _removeSelectedMember(String userId) {
    setState(() {
      _selectedMembers.removeWhere(
        (m) => m.userId.toLowerCase() == userId.toLowerCase(),
      );
    });
  }

  void _selectTab(_NewChatTab next) {
    if (_tab == next || _busy) return;
    setState(() {
      _tab = next;
      _error = null;
    });
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (_tab) {
        case _NewChatTab.dm:
          await widget.controller.createDm(_dmCtrl.text.trim());
        case _NewChatTab.group:
          final seen = <String>{};
          final invites = <String>[];
          for (final member in _selectedMembers) {
            final uid = member.userId.trim();
            if (uid.isNotEmpty && seen.add(uid.toLowerCase())) {
              invites.add(uid);
            }
          }
          for (final raw in _inviteCtrl.text
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)) {
            if (seen.add(raw.toLowerCase())) {
              invites.add(raw);
            }
          }
          await widget.controller.createGroup(
            name: _groupNameCtrl.text.trim(),
            topic: _groupTopicCtrl.text.trim().isEmpty
                ? null
                : _groupTopicCtrl.text.trim(),
            encrypted: _encrypted,
            inviteUsers: invites,
          );
        case _NewChatTab.join:
          await widget.controller.joinRoom(_joinCtrl.text.trim());
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _busy = false;
        });
      }
    }
  }

  InputDecoration _fieldDecoration(
    BriskColors c, {
    required String label,
    String? hint,
    required IconData icon,
    required bool isRtl,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: c.surface2,
      labelStyle: BriskType.caption(isPersian: isRtl, color: c.textSecondary),
      hintStyle: BriskType.bodyCompact(isPersian: isRtl, color: c.textMuted),
      prefixIcon: Icon(icon, size: 17, color: c.textMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: c.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: c.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BriskRadius.md,
        borderSide: BorderSide(color: c.brandPrimary, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final s = ctrl.strings;
    final c = context.briskColors;
    final isRtl = s.isRtl;
    final server = ctrl.session?.serverName ?? 'example.org';
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final dialogWidth = math.min(432.0, math.max(260.0, viewportWidth - 32.0));
    final animDuration = ctrl.animationsEnabled
        ? const Duration(milliseconds: 160)
        : Duration.zero;

    return Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: c.elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BriskRadius.lg,
          side: BorderSide(color: c.borderSubtle),
        ),
        child: SizedBox(
          width: dialogWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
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
                        switch (_tab) {
                          _NewChatTab.dm => LucideIcons.messageSquarePlus,
                          _NewChatTab.group => LucideIcons.users,
                          _NewChatTab.join => LucideIcons.hash,
                        },
                        size: 17,
                        color: c.brandText,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.newChat.replaceAll(RegExp(r'\s*\([^)]*\)'), ''),
                        style: BriskType.sectionTitle(
                          isPersian: isRtl,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: s.close,
                      icon: Icon(LucideIcons.x, size: 17, color: c.textMuted),
                      onPressed:
                          _busy ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _NewChatSegmentedTabs(
                  activeTab: _tab,
                  dmLabel: s.tabDm,
                  groupLabel: s.tabGroup,
                  joinLabel: s.tabJoin,
                  isRtl: isRtl,
                  duration: animDuration,
                  enabled: !_busy,
                  onSelect: _selectTab,
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        switch (_tab) {
                          _NewChatTab.dm => TextField(
                              key: const ValueKey('tab-dm'),
                              controller: _dmCtrl,
                              enabled: !_busy,
                              autofocus: true,
                              style: BriskType.body(color: c.textPrimary),
                              onSubmitted: (_) => _submit(),
                              decoration: _fieldDecoration(
                                c,
                                label: s.recipientLabel,
                                hint: 'alice or @alice:$server',
                                icon: LucideIcons.user,
                                isRtl: isRtl,
                              ),
                            ),
                          _NewChatTab.group => Column(
                              key: const ValueKey('tab-group'),
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                  controller: _groupNameCtrl,
                                  enabled: !_busy,
                                  autofocus: true,
                                  style: BriskType.body(
                                    isPersian: isRtl,
                                    color: c.textPrimary,
                                  ),
                                  decoration: _fieldDecoration(
                                    c,
                                    label: s.groupNameLabel,
                                    icon: LucideIcons.users,
                                    isRtl: isRtl,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _groupTopicCtrl,
                                  enabled: !_busy,
                                  style: BriskType.body(
                                    isPersian: isRtl,
                                    color: c.textPrimary,
                                  ),
                                  decoration: _fieldDecoration(
                                    c,
                                    label: s.groupTopicLabel,
                                    icon: LucideIcons.text,
                                    isRtl: isRtl,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  key: const ValueKey<String>(
                                    'group-member-search-field',
                                  ),
                                  controller: _inviteCtrl,
                                  enabled: !_busy,
                                  onChanged: _onMemberQueryChanged,
                                  onSubmitted: (_) =>
                                      _addManualMembersFromInput(),
                                  style: BriskType.body(color: c.textPrimary),
                                  decoration: _fieldDecoration(
                                    c,
                                    label: isRtl
                                        ? 'جستجو و افزودن اعضا'
                                        : 'Search & add members',
                                    hint: '@alice:$server, bob',
                                    icon: LucideIcons.userPlus,
                                    isRtl: isRtl,
                                  ).copyWith(
                                    suffixIcon: _inviteCtrl.text.trim().isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: isRtl ? 'افزودن' : 'Add',
                                            icon: Icon(
                                              LucideIcons.plus,
                                              size: 16,
                                              color: c.brandText,
                                            ),
                                            onPressed: _busy
                                                ? null
                                                : _addManualMembersFromInput,
                                          ),
                                  ),
                                ),
                                if (_selectedMembers.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final member in _selectedMembers)
                                        Container(
                                          key: ValueKey<String>(
                                            'selected-member-${member.userId}',
                                          ),
                                          padding: const EdgeInsets.fromLTRB(
                                            6,
                                            4,
                                            4,
                                            4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.brandSubtle,
                                            borderRadius: BriskRadius.full,
                                            border: Border.all(
                                              color: c.borderSelected,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              BriskAvatar(
                                                initials: BriskAvatarHelper
                                                    .initialsFor(
                                                  member.bestName,
                                                ),
                                                color:
                                                    BriskAvatarHelper.toneFor(
                                                  member.userId,
                                                  c,
                                                ),
                                                size: 18,
                                                fontSize: 9,
                                              ),
                                              const SizedBox(width: 6),
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                  maxWidth: 150,
                                                ),
                                                child: Text(
                                                  member.bestName,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: BriskType.micro(
                                                    isPersian:
                                                        BidiDetector.containsRtl(
                                                      member.bestName,
                                                    ),
                                                    color: c.brandText,
                                                    weight: FontWeight.w600,
                                                    tabular: false,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              InkWell(
                                                key: ValueKey<String>(
                                                  'remove-member-${member.userId}',
                                                ),
                                                borderRadius: BriskRadius.full,
                                                onTap: _busy
                                                    ? null
                                                    : () =>
                                                        _removeSelectedMember(
                                                          member.userId,
                                                        ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.all(2),
                                                  child: Icon(
                                                    LucideIcons.x,
                                                    size: 12,
                                                    color: c.brandText,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                                ListenableBuilder(
                                  listenable: ctrl,
                                  builder: (context, _) {
                                    final query = _inviteCtrl.text.trim();
                                    if (query.length < 2) {
                                      return const SizedBox.shrink();
                                    }
                                    final selectedIds = {
                                      for (final m in _selectedMembers)
                                        m.userId.toLowerCase(),
                                    };
                                    final matches = ctrl.userSearchResults
                                        .where(
                                          (u) => !selectedIds.contains(
                                            u.userId.toLowerCase(),
                                          ),
                                        )
                                        .toList(growable: false);
                                    if (!ctrl.isSearchingUsers &&
                                        matches.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          if (ctrl.isSearchingUsers)
                                            LinearProgressIndicator(
                                              minHeight: 2,
                                              color: c.brandPrimary,
                                              backgroundColor: c.surface2,
                                            ),
                                          if (matches.isNotEmpty)
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxHeight: 168,
                                              ),
                                              child: Material(
                                                color: c.surface2,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius: BriskRadius.md,
                                                  side: BorderSide(
                                                    color: c.borderSubtle,
                                                  ),
                                                ),
                                                clipBehavior: Clip.antiAlias,
                                                child: ListView.separated(
                                                  shrinkWrap: true,
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 4),
                                                  itemCount: matches.length,
                                                  separatorBuilder: (_, _) =>
                                                      Divider(
                                                    height: 1,
                                                    color: c.borderSubtle,
                                                  ),
                                                  itemBuilder: (_, i) {
                                                    final u = matches[i];
                                                    return ListTile(
                                                      key: ValueKey<String>(
                                                        'group-picker-user-${u.userId}',
                                                      ),
                                                      dense: true,
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      leading: BriskAvatar(
                                                        initials:
                                                            BriskAvatarHelper
                                                                .initialsFor(
                                                          u.bestName,
                                                        ),
                                                        color: BriskAvatarHelper
                                                            .toneFor(
                                                          u.userId,
                                                          c,
                                                        ),
                                                        size: 28,
                                                        fontSize: 10,
                                                      ),
                                                      title: Text(
                                                        u.bestName,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: BriskType.caption(
                                                          isPersian:
                                                              BidiDetector
                                                                  .containsRtl(
                                                            u.bestName,
                                                          ),
                                                          color: c.textPrimary,
                                                          weight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                      subtitle: Text(
                                                        u.userId,
                                                        textDirection:
                                                            TextDirection.ltr,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: BriskType.micro(
                                                          color: c.textMuted,
                                                          tabular: false,
                                                        ),
                                                      ),
                                                      trailing: Icon(
                                                        LucideIcons.plus,
                                                        size: 15,
                                                        color: c.brandText,
                                                      ),
                                                      onTap: _busy
                                                          ? null
                                                          : () =>
                                                              _addSelectedMember(
                                                                u,
                                                              ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(height: 10),
                                Material(
                                  color: c.surface2,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BriskRadius.md,
                                    side: BorderSide(
                                      color: _encrypted
                                          ? c.borderSubtle
                                          : c.statusWarningBorder,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: SwitchListTile(
                                    dense: true,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BriskRadius.md,
                                    ),
                                    contentPadding:
                                        const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 2,
                                    ),
                                    secondary: Icon(
                                      _encrypted
                                          ? LucideIcons.shieldCheck
                                          : LucideIcons.shieldOff,
                                      size: 18,
                                      color: _encrypted
                                          ? c.glacierAccent
                                          : c.statusWarning,
                                    ),
                                    value: _encrypted,
                                    onChanged: _busy
                                        ? null
                                        : (v) =>
                                            setState(() => _encrypted = v),
                                    title: Text(
                                      s.enableEncryption,
                                      style: BriskType.labelStrong(
                                        isPersian: isRtl,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                                if (!_encrypted) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.statusWarningSubtle,
                                      borderRadius: BriskRadius.sm,
                                      border: Border.all(
                                        color: c.statusWarningBorder,
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 1),
                                          child: Icon(
                                            LucideIcons.triangleAlert,
                                            size: 14,
                                            color: c.statusWarning,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            isRtl
                                                ? 'این گروه رمزگذاری سرتاسری نخواهد داشت و بعداً نمی‌توان آن را فعال کرد.'
                                                : 'This group will not be end-to-end encrypted. Encryption cannot be turned on later.',
                                            style: BriskType.caption(
                                              isPersian: isRtl,
                                              color: c.statusWarning,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          _NewChatTab.join => TextField(
                              key: const ValueKey('tab-join'),
                              controller: _joinCtrl,
                              enabled: !_busy,
                              autofocus: true,
                              style: BriskType.body(color: c.textPrimary),
                              onSubmitted: (_) => _submit(),
                              decoration: _fieldDecoration(
                                c,
                                label: s.roomAliasLabel,
                                hint: '#general:$server or !id:$server',
                                icon: LucideIcons.hash,
                                isRtl: isRtl,
                              ),
                            ),
                        },
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: c.statusDangerSubtle,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(color: c.statusDangerBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    LucideIcons.circleAlert,
                                    size: 15,
                                    color: c.statusDangerText,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: BriskType.caption(
                                      isPersian: isRtl,
                                      color: c.statusDangerText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    BriskButton(
                      label: s.cancel,
                      variant: BriskButtonVariant.secondary,
                      compact: true,
                      isPersian: isRtl,
                      onPressed:
                          _busy ? null : () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    BriskButton(
                      label: _tab == _NewChatTab.join ? s.join : s.create,
                      variant: BriskButtonVariant.primary,
                      compact: true,
                      isPersian: isRtl,
                      onPressed: _busy ? null : _submit,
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

class _NewChatSegmentedTabs extends StatelessWidget {
  const _NewChatSegmentedTabs({
    required this.activeTab,
    required this.dmLabel,
    required this.groupLabel,
    required this.joinLabel,
    required this.isRtl,
    required this.duration,
    required this.enabled,
    required this.onSelect,
  });

  final _NewChatTab activeTab;
  final String dmLabel;
  final String groupLabel;
  final String joinLabel;
  final bool isRtl;
  final Duration duration;
  final bool enabled;
  final ValueChanged<_NewChatTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final alignment = switch (activeTab) {
      _NewChatTab.dm => AlignmentDirectional.centerStart,
      _NewChatTab.group => AlignmentDirectional.center,
      _NewChatTab.join => AlignmentDirectional.centerEnd,
    };

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BriskRadius.md,
        border: Border.all(color: c.borderSubtle),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: alignment,
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface1,
                  borderRadius: BriskRadius.sm,
                  border: Border.all(color: c.borderStrong),
                ),
              ),
            ),
          ),
          Row(
            children: [
              _SegmentTab(
                label: dmLabel,
                active: activeTab == _NewChatTab.dm,
                isRtl: isRtl,
                onTap: enabled ? () => onSelect(_NewChatTab.dm) : null,
              ),
              _SegmentTab(
                label: groupLabel,
                active: activeTab == _NewChatTab.group,
                isRtl: isRtl,
                onTap: enabled ? () => onSelect(_NewChatTab.group) : null,
              ),
              _SegmentTab(
                label: joinLabel,
                active: activeTab == _NewChatTab.join,
                isRtl: isRtl,
                onTap: enabled ? () => onSelect(_NewChatTab.join) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.label,
    required this.active,
    required this.isRtl,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool isRtl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BriskType.caption(
              isPersian: isRtl,
              color: active ? c.textPrimary : c.textSecondary,
              weight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
