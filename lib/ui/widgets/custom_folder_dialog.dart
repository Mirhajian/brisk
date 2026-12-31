import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/custom_folders_store.dart';
import '../../services/models.dart';
import '../design/design_system.dart';

/// Resolves a [CustomChatFolder.iconKey] to its corresponding Lucide [IconData].
IconData customFolderIconForKey(String iconKey) {
  return switch (iconKey) {
    'work' => LucideIcons.briefcase,
    'star' => LucideIcons.star,
    'heart' => LucideIcons.heart,
    'users' => LucideIcons.users,
    'bookmark' => LucideIcons.bookmark,
    'sparkles' => LucideIcons.sparkles,
    'layers' => LucideIcons.layers,
    _ => LucideIcons.folder,
  };
}

/// Outcome returned by [showCustomFolderDialog].
@immutable
class CustomFolderDialogResult {
  const CustomFolderDialogResult.saved(this.folder) : deleted = false;
  const CustomFolderDialogResult.deleted(this.folder) : deleted = true;

  final CustomChatFolder folder;
  final bool deleted;
}

/// Shows a solid elevated dialog to create, edit, or delete a [CustomChatFolder]
/// and assign rooms via a searchable checklist.
///
/// Zero `BackdropFilter`, EN/FA + RTL aware.
Future<CustomFolderDialogResult?> showCustomFolderDialog(
  BuildContext context, {
  CustomChatFolder? existingFolder,
  required List<RoomSummary> availableRooms,
  bool isPersian = false,
}) {
  return showDialog<CustomFolderDialogResult>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => BriskCustomFolderDialog(
      existingFolder: existingFolder,
      availableRooms: availableRooms,
      isPersian: isPersian,
    ),
  );
}

/// Dialog for creating, editing, or deleting a [CustomChatFolder] and assigning
/// rooms to it.
class BriskCustomFolderDialog extends StatefulWidget {
  const BriskCustomFolderDialog({
    super.key,
    this.existingFolder,
    required this.availableRooms,
    this.isPersian = false,
  });

  final CustomChatFolder? existingFolder;
  final List<RoomSummary> availableRooms;
  final bool isPersian;

  @override
  State<BriskCustomFolderDialog> createState() =>
      _BriskCustomFolderDialogState();
}

class _BriskCustomFolderDialogState extends State<BriskCustomFolderDialog> {
  late final TextEditingController _nameController;
  final TextEditingController _filterController = TextEditingController();
  late String _iconKey;
  late Set<String> _selectedRoomIds;
  String? _validationError;

  bool get _isEditing => widget.existingFolder != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingFolder;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _iconKey = existing?.iconKey ?? 'folder';
    _selectedRoomIds = Set<String>.of(existing?.roomIds ?? const <String>{});
  }

  @override
  void dispose() {
    _nameController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  List<RoomSummary> get _filteredRooms {
    final q = _filterController.text.trim().toLowerCase();
    if (q.isEmpty) return widget.availableRooms;
    return widget.availableRooms.where((room) {
      return room.displayName.toLowerCase().contains(q) ||
          room.id.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  void _save() {
    final fa = widget.isPersian;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _validationError = fa
            ? 'لطفاً نام پوشه را وارد کنید.'
            : 'Please enter a folder name.';
      });
      return;
    }

    final folder = CustomChatFolder(
      id: widget.existingFolder?.id ??
          'folder_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      iconKey: _iconKey,
      roomIds: _selectedRoomIds,
    );
    Navigator.of(context).pop(CustomFolderDialogResult.saved(folder));
  }

  void _delete() {
    final existing = widget.existingFolder;
    if (existing == null) return;
    Navigator.of(context).pop(CustomFolderDialogResult.deleted(existing));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final rooms = _filteredRooms;

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(BriskSpacing.sp16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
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
                              customFolderIconForKey(_iconKey),
                              size: 17,
                              color: c.brandText,
                            ),
                          ),
                          const SizedBox(width: BriskSpacing.sp12),
                          Expanded(
                            child: Text(
                              _isEditing
                                  ? (fa ? 'ویرایش پوشه گفتگو' : 'Edit chat folder')
                                  : (fa ? 'ساخت پوشه جدید' : 'New chat folder'),
                              style: BriskType.sectionTitle(
                                isPersian: fa,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: Icon(
                              LucideIcons.x,
                              size: 18,
                              color: c.textMuted,
                            ),
                            tooltip: fa ? 'بستن' : 'Close',
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Text(
                        fa ? 'نام پوشه' : 'Folder name',
                        style: BriskType.caption(
                          isPersian: fa,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      TextField(
                        controller: _nameController,
                        maxLength: CustomFoldersStore.maxFolderNameLength,
                        onChanged: (_) {
                          if (_validationError != null) {
                            setState(() => _validationError = null);
                          }
                        },
                        style: BriskType.bodyCompact(
                          isPersian: fa,
                          color: c.textPrimary,
                        ),
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: fa ? 'مثلاً کار یا خانواده' : 'e.g. Work or Team',
                          hintStyle: BriskType.bodyCompact(
                            isPersian: fa,
                            color: c.textMuted,
                          ),
                          filled: true,
                          fillColor: c.surface2,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp12,
                            vertical: BriskSpacing.sp8,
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
                            borderSide: BorderSide(
                              color: c.glacierAccent,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                      if (_validationError != null) ...[
                        const SizedBox(height: BriskSpacing.sp4),
                        Text(
                          _validationError!,
                          style: BriskType.caption(
                            isPersian: fa,
                            color: c.statusDangerText,
                          ),
                        ),
                      ],
                      const SizedBox(height: BriskSpacing.sp12),
                      Text(
                        fa ? 'آیکون پوشه' : 'Icon',
                        style: BriskType.caption(
                          isPersian: fa,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      Wrap(
                        spacing: BriskSpacing.sp8,
                        runSpacing: BriskSpacing.sp8,
                        children: [
                          for (final key in kCustomFolderIconKeys)
                            _IconChoiceChip(
                              icon: customFolderIconForKey(key),
                              selected: _iconKey == key,
                              tooltip: key,
                              onTap: () => setState(() => _iconKey = key),
                            ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              fa
                                  ? 'گفتگوهای این پوشه (${_selectedRoomIds.length})'
                                  : 'Included chats (${_selectedRoomIds.length})',
                              style: BriskType.caption(
                                isPersian: fa,
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: BriskSpacing.sp4),
                      if (widget.availableRooms.length > 5) ...[
                        TextField(
                          controller: _filterController,
                          onChanged: (_) => setState(() {}),
                          style: BriskType.bodyCompact(
                            isPersian: fa,
                            color: c.textPrimary,
                          ),
                          decoration: InputDecoration(
                            hintText: fa ? 'فیلتر گفتگوها…' : 'Filter chats…',
                            hintStyle: BriskType.bodyCompact(
                              isPersian: fa,
                              color: c.textMuted,
                            ),
                            prefixIcon: Icon(
                              LucideIcons.search,
                              size: 15,
                              color: c.textMuted,
                            ),
                            filled: true,
                            fillColor: c.surface2,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: c.borderSubtle),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BriskRadius.sm,
                              borderSide: BorderSide(color: c.borderSubtle),
                            ),
                          ),
                        ),
                        const SizedBox(height: BriskSpacing.sp8),
                      ],
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 210),
                          child: Material(
                            color: c.surface1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BriskRadius.sm,
                              side: BorderSide(color: c.borderSubtle),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: rooms.isEmpty
                                ? Padding(
                                    padding:
                                        const EdgeInsets.all(BriskSpacing.sp16),
                                    child: Text(
                                      fa
                                          ? 'گفتگویی برای افزودن وجود ندارد.'
                                          : 'No chats available.',
                                      textAlign: TextAlign.center,
                                      style: BriskType.caption(
                                        isPersian: fa,
                                        color: c.textMuted,
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    shrinkWrap: true,
                                    itemCount: rooms.length,
                                    separatorBuilder: (_, __) => Divider(
                                      height: 1,
                                      color: c.borderSubtle,
                                    ),
                                    itemBuilder: (_, index) {
                                      final room = rooms[index];
                                      final checked =
                                          _selectedRoomIds.contains(room.id);
                                      return CheckboxListTile(
                                        dense: true,
                                        value: checked,
                                        activeColor: c.brandPrimary,
                                        controlAffinity:
                                            ListTileControlAffinity.leading,
                                        title: Text(
                                          room.displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: BriskType.bodyCompact(
                                            isPersian: fa,
                                            color: c.textPrimary,
                                          ),
                                        ),
                                        onChanged: (value) {
                                          setState(() {
                                            if (value == true) {
                                              _selectedRoomIds.add(room.id);
                                            } else {
                                              _selectedRoomIds.remove(room.id);
                                            }
                                          });
                                        },
                                      );
                                    },
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp16),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: BriskSpacing.sp8,
                        runSpacing: BriskSpacing.sp8,
                        children: [
                          if (_isEditing)
                            BriskButton(
                              label: fa ? 'حذف پوشه' : 'Delete',
                              leadingIcon: LucideIcons.trash2,
                              variant: BriskButtonVariant.destructive,
                              compact: true,
                              isPersian: fa,
                              onPressed: _delete,
                            ),
                          BriskButton(
                            label: fa ? 'انصراف' : 'Cancel',
                            variant: BriskButtonVariant.secondary,
                            compact: true,
                            isPersian: fa,
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          BriskButton(
                            label: _isEditing
                                ? (fa ? 'ذخیره تغییرات' : 'Save')
                                : (fa ? 'ساخت پوشه' : 'Create'),
                            variant: BriskButtonVariant.primary,
                            compact: true,
                            isPersian: fa,
                            onPressed: _save,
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
      ),
    );
  }
}

class _IconChoiceChip extends StatelessWidget {
  const _IconChoiceChip({
    required this.icon,
    required this.selected,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Semantics(
      button: true,
      selected: selected,
      label: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BriskRadius.sm,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: selected ? c.brandSubtle : c.surface2,
            borderRadius: BriskRadius.sm,
            border: Border.all(
              color: selected ? c.brandPrimary : c.borderSubtle,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Icon(
            icon,
            size: 17,
            color: selected ? c.brandText : c.textSecondary,
          ),
        ),
      ),
    );
  }
}
