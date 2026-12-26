import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../state/app_controller.dart';

enum _NewChatTab { dm, group, join }

Future<void> showNewChatDialog(BuildContext context, AppController controller) {
  return showDialog<void>(
    context: context,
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
  bool _encrypted = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _dmCtrl.dispose();
    _groupNameCtrl.dispose();
    _groupTopicCtrl.dispose();
    _inviteCtrl.dispose();
    _joinCtrl.dispose();
    super.dispose();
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
          final invites = _inviteCtrl.text
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          await widget.controller.createGroup(
            name: _groupNameCtrl.text.trim(),
            topic: _groupTopicCtrl.text.trim().isEmpty ? null : _groupTopicCtrl.text.trim(),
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final server = c.session?.serverName ?? 'example.com';
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final dialogWidth = math.min(420.0, math.max(240.0, viewportWidth - 48.0));
    final animDuration = c.animationsEnabled ? const Duration(milliseconds: 200) : Duration.zero;
    final fastDuration = c.animationsEnabled ? const Duration(milliseconds: 160) : Duration.zero;

    return Directionality(
      textDirection: s.direction,
      child: Dialog(
        backgroundColor: p.sidebarBg,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.divider),
        ),
        child: SizedBox(
          width: dialogWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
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
                        color: p.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.accent.withValues(alpha: 0.25)),
                      ),
                      child: Icon(
                        switch (_tab) {
                          _NewChatTab.dm => Icons.chat_bubble_outline_rounded,
                          _NewChatTab.group => Icons.groups_outlined,
                          _NewChatTab.join => Icons.tag_rounded,
                        },
                        size: 18,
                        color: p.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.newChat,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: s.close,
                      icon: Icon(Icons.close_rounded, size: 18, color: p.mutedText),
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _NewChatSegmentedTabs(
                  activeTab: _tab,
                  dmLabel: s.tabDm,
                  groupLabel: s.tabGroup,
                  joinLabel: s.tabJoin,
                  duration: fastDuration,
                  enabled: !_busy,
                  onSelect: _selectTab,
                ),
                const SizedBox(height: 18),
                Flexible(
                  child: SingleChildScrollView(
                    child: AnimatedSize(
                      duration: animDuration,
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AnimatedSwitcher(
                            duration: fastDuration,
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: switch (_tab) {
                              _NewChatTab.dm => KeyedSubtree(
                                  key: const ValueKey('tab-dm'),
                                  child: TextField(
                                    controller: _dmCtrl,
                                    enabled: !_busy,
                                    autofocus: true,
                                    onSubmitted: (_) => _submit(),
                                    decoration: InputDecoration(
                                      labelText: s.recipientLabel,
                                      hintText: 'alice or @alice:$server',
                                      prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
                                    ),
                                  ),
                                ),
                              _NewChatTab.group => KeyedSubtree(
                                  key: const ValueKey('tab-group'),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      TextField(
                                        controller: _groupNameCtrl,
                                        enabled: !_busy,
                                        autofocus: true,
                                        decoration: InputDecoration(
                                          labelText: s.groupNameLabel,
                                          prefixIcon: const Icon(Icons.group_outlined, size: 18),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      TextField(
                                        controller: _groupTopicCtrl,
                                        enabled: !_busy,
                                        decoration: InputDecoration(
                                          labelText: s.groupTopicLabel,
                                          prefixIcon: const Icon(Icons.notes_rounded, size: 18),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      TextField(
                                        controller: _inviteCtrl,
                                        enabled: !_busy,
                                        decoration: InputDecoration(
                                          labelText: s.inviteUsersLabel,
                                          hintText: '@alice:$server, bob',
                                          prefixIcon: const Icon(Icons.person_add_outlined, size: 18),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Container(
                                        decoration: BoxDecoration(
                                          color: p.searchFill.withValues(alpha: isDark ? 0.55 : 0.75),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(color: p.divider),
                                        ),
                                        child: SwitchListTile(
                                          dense: true,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(14),
                                          ),
                                          contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 2,
                                          ),
                                          secondary: Icon(
                                            _encrypted
                                                ? Icons.lock_rounded
                                                : Icons.lock_open_rounded,
                                            size: 18,
                                            color: _encrypted ? p.accent : p.mutedText,
                                          ),
                                          value: _encrypted,
                                          onChanged: _busy
                                              ? null
                                              : (v) => setState(() => _encrypted = v),
                                          title: Text(
                                            s.enableEncryption,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              _NewChatTab.join => KeyedSubtree(
                                  key: const ValueKey('tab-join'),
                                  child: TextField(
                                    controller: _joinCtrl,
                                    enabled: !_busy,
                                    autofocus: true,
                                    onSubmitted: (_) => _submit(),
                                    decoration: InputDecoration(
                                      labelText: s.roomAliasLabel,
                                      hintText: '#general:$server or !id:$server',
                                      prefixIcon: const Icon(Icons.tag_rounded, size: 18),
                                    ),
                                  ),
                                ),
                            },
                          ),
                          AnimatedSize(
                            duration: fastDuration,
                            curve: Curves.easeOutCubic,
                            child: _error == null
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.redAccent.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.redAccent.withValues(alpha: 0.30),
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Padding(
                                            padding: EdgeInsets.only(top: 1),
                                            child: Icon(
                                              Icons.error_outline_rounded,
                                              size: 16,
                                              color: Colors.redAccent,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              _error!,
                                              style: const TextStyle(
                                                color: Colors.redAccent,
                                                fontSize: 12,
                                                height: 1.35,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      child: Text(s.cancel),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              _tab == _NewChatTab.join ? s.join : s.create,
                              style: const TextStyle(fontWeight: FontWeight.w600),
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

class _NewChatSegmentedTabs extends StatelessWidget {
  const _NewChatSegmentedTabs({
    required this.activeTab,
    required this.dmLabel,
    required this.groupLabel,
    required this.joinLabel,
    required this.duration,
    required this.enabled,
    required this.onSelect,
  });

  final _NewChatTab activeTab;
  final String dmLabel;
  final String groupLabel;
  final String joinLabel;
  final Duration duration;
  final bool enabled;
  final ValueChanged<_NewChatTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final alignment = switch (activeTab) {
      _NewChatTab.dm => AlignmentDirectional.centerStart,
      _NewChatTab.group => AlignmentDirectional.center,
      _NewChatTab.join => AlignmentDirectional.centerEnd,
    };

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider.withValues(alpha: 0.75)),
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
                  color: isDark ? p.surfaceElevated : Colors.white,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: p.accent.withValues(alpha: isDark ? 0.28 : 0.22),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              _SegmentTab(
                label: dmLabel,
                active: activeTab == _NewChatTab.dm,
                duration: duration,
                onTap: enabled ? () => onSelect(_NewChatTab.dm) : null,
              ),
              _SegmentTab(
                label: groupLabel,
                active: activeTab == _NewChatTab.group,
                duration: duration,
                onTap: enabled ? () => onSelect(_NewChatTab.group) : null,
              ),
              _SegmentTab(
                label: joinLabel,
                active: activeTab == _NewChatTab.join,
                duration: duration,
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
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: duration,
            curve: Curves.easeOutCubic,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? p.accent : p.mutedText,
              fontFamilyFallback: const ['Vazirmatn', '.AppleSystemUIFont', 'SF Pro Text'],
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}
