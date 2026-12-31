import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/wallpapers.dart';
import '../ui/design/design_system.dart';

/// Per-account `(accountUserId, roomId) -> wallpaperId` preference store.
///
/// Reuses canonical [ChatWallpaper] enum names (`solid`, `aurora`, `dusk`,
/// `forest`, `minimalDots`) from `app/lib/core/wallpapers.dart` and isolates
/// overrides strictly per Matrix account.
class PerChatWallpaperStore extends ChangeNotifier {
  PerChatWallpaperStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static String _encodedAccount(String accountUserId) =>
      Uri.encodeComponent(accountUserId.trim());

  static String storageKeyFor(String accountUserId) =>
      'brisk.acct_prefs.v1.${_encodedAccount(accountUserId)}.room_wallpapers';

  /// Parses a persisted wallpaper ID (`ChatWallpaper.name`) safely.
  static ChatWallpaper? parseWallpaperId(String? wallpaperId) {
    final normalized = (wallpaperId ?? '').trim();
    if (normalized.isEmpty) return null;
    for (final value in ChatWallpaper.values) {
      if (value.name == normalized) return value;
    }
    return null;
  }

  /// Localized EN/FA label for a [ChatWallpaper] option.
  static String localizedLabel(
    ChatWallpaper wallpaper, {
    required bool isPersian,
  }) {
    if (!isPersian) return wallpaper.label;
    return switch (wallpaper) {
      ChatWallpaper.solid => 'ساده',
      ChatWallpaper.aurora => 'مه کبالتی',
      ChatWallpaper.dusk => 'سنگ کربنی',
      ChatWallpaper.forest => 'کاج آرام',
      ChatWallpaper.minimalDots => 'نقطه‌های ظریف',
    };
  }

  final Future<SharedPreferences> Function() _prefsProvider;
  final Map<String, String> _overrides = <String, String>{};
  String _activeAccountId = '';

  String get activeAccountId => _activeAccountId;

  /// Read-only view of all `(roomId -> wallpaperId)` overrides for the active account.
  Map<String, String> get overrides => Map<String, String>.unmodifiable(_overrides);

  /// Returns the raw overridden `wallpaperId` for [roomId], or `null` if none.
  String? wallpaperIdForRoom(String roomId) => _overrides[roomId.trim()];

  /// Returns the overridden [ChatWallpaper] for [roomId], or `null` if using
  /// the global default wallpaper.
  ChatWallpaper? wallpaperForRoom(String roomId) =>
      parseWallpaperId(wallpaperIdForRoom(roomId));

  /// Resolves the effective [ChatWallpaper] for [roomId], falling back to
  /// [fallback] when no per-chat override is stored.
  ChatWallpaper resolveForRoom(
    String roomId, {
    required ChatWallpaper fallback,
  }) =>
      wallpaperForRoom(roomId) ?? fallback;

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  /// Loads per-chat wallpaper overrides for [accountUserId].
  Future<Map<String, String>> loadForAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    _activeAccountId = trimmed;
    _overrides.clear();

    if (trimmed.isEmpty) {
      notifyListeners();
      return overrides;
    }

    final prefs = await _getPrefs();
    if (prefs == null) {
      notifyListeners();
      return overrides;
    }

    final raw = prefs.getString(storageKeyFor(trimmed));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (key is String && value is String) {
              final roomId = key.trim();
              final parsed = parseWallpaperId(value);
              if (roomId.isNotEmpty && parsed != null) {
                _overrides[roomId] = parsed.name;
              }
            }
          });
        }
      } catch (_) {
        // Ignore corrupted JSON safely.
      }
    }

    notifyListeners();
    return overrides;
  }

  /// Sets or clears (`wallpaper == null`) the per-chat wallpaper for [roomId].
  Future<void> setRoomWallpaper(
    String roomId,
    ChatWallpaper? wallpaper, {
    String? accountUserId,
  }) {
    return setRoomWallpaperId(
      roomId,
      wallpaper?.name,
      accountUserId: accountUserId,
    );
  }

  /// Sets or clears (`wallpaperId == null`) a wallpaper ID for [roomId].
  Future<void> setRoomWallpaperId(
    String roomId,
    String? wallpaperId, {
    String? accountUserId,
  }) async {
    final cleanRoomId = roomId.trim();
    if (cleanRoomId.isEmpty) return;

    final target = (accountUserId ?? _activeAccountId).trim();
    if (target.isNotEmpty && target != _activeAccountId) {
      await loadForAccount(target);
    }

    final parsed = parseWallpaperId(wallpaperId);
    if (parsed == null) {
      _overrides.remove(cleanRoomId);
    } else {
      _overrides[cleanRoomId] = parsed.name;
    }

    await _persistActive();
    notifyListeners();
  }

  /// Removes all per-chat wallpaper overrides for [accountUserId].
  Future<void> removeAccount(String accountUserId) async {
    final trimmed = accountUserId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs != null) {
      await prefs.remove(storageKeyFor(trimmed));
    }
    if (trimmed == _activeAccountId) {
      _overrides.clear();
      notifyListeners();
    }
  }

  Future<void> _persistActive() async {
    if (_activeAccountId.isEmpty) return;
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await prefs.setString(
      storageKeyFor(_activeAccountId),
      jsonEncode(_overrides),
    );
  }
}

/// Selection returned by [showPerChatWallpaperPicker].
///
/// Distinguishes cancellation (`null` dialog result) from selecting
/// "Use global default" (`useGlobalDefault: true`, `wallpaper: null`) or an
/// explicit [ChatWallpaper].
@immutable
class PerChatWallpaperSelection {
  const PerChatWallpaperSelection.useDefault()
      : useGlobalDefault = true,
        wallpaper = null;

  const PerChatWallpaperSelection.custom(ChatWallpaper this.wallpaper)
      : useGlobalDefault = false;

  final bool useGlobalDefault;
  final ChatWallpaper? wallpaper;

  @override
  bool operator ==(Object other) =>
      other is PerChatWallpaperSelection &&
      other.useGlobalDefault == useGlobalDefault &&
      other.wallpaper == wallpaper;

  @override
  int get hashCode => Object.hash(useGlobalDefault, wallpaper);
}

/// Shows a solid elevated per-chat wallpaper picker dialog (`DESIGN.md` compliant,
/// EN/FA + RTL, zero `BackdropFilter`).
Future<PerChatWallpaperSelection?> showPerChatWallpaperPicker(
  BuildContext context, {
  ChatWallpaper? currentOverride,
  ChatWallpaper globalDefault = ChatWallpaper.solid,
  String? roomName,
  bool isPersian = false,
}) {
  return showDialog<PerChatWallpaperSelection>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _PerChatWallpaperPickerDialog(
      currentOverride: currentOverride,
      globalDefault: globalDefault,
      roomName: roomName,
      isPersian: isPersian,
    ),
  );
}

class _PerChatWallpaperPickerDialog extends StatefulWidget {
  const _PerChatWallpaperPickerDialog({
    required this.currentOverride,
    required this.globalDefault,
    required this.roomName,
    required this.isPersian,
  });

  final ChatWallpaper? currentOverride;
  final ChatWallpaper globalDefault;
  final String? roomName;
  final bool isPersian;

  @override
  State<_PerChatWallpaperPickerDialog> createState() =>
      _PerChatWallpaperPickerDialogState();
}

class _PerChatWallpaperPickerDialogState
    extends State<_PerChatWallpaperPickerDialog> {
  late ChatWallpaper? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.currentOverride;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final title = (widget.roomName != null && widget.roomName!.trim().isNotEmpty)
        ? (fa
            ? 'پس‌زمینه «${widget.roomName!.trim()}»'
            : 'Wallpaper for ${widget.roomName!.trim()}')
        : (fa ? 'پس‌زمینه این گفتگو' : 'Chat wallpaper');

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
                constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BriskRadius.lg,
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                        const SizedBox(height: BriskSpacing.sp8),
                        _WallpaperDefaultRow(
                          selected: _selected == null,
                          globalDefaultLabel: PerChatWallpaperStore.localizedLabel(
                            widget.globalDefault,
                            isPersian: fa,
                          ),
                          isPersian: fa,
                          onTap: () => setState(() => _selected = null),
                        ),
                        const SizedBox(height: BriskSpacing.sp12),
                        Wrap(
                          spacing: BriskSpacing.sp8,
                          runSpacing: BriskSpacing.sp8,
                          children: [
                            for (final wp in ChatWallpaper.values)
                              _WallpaperSwatchTile(
                                wallpaper: wp,
                                label: PerChatWallpaperStore.localizedLabel(
                                  wp,
                                  isPersian: fa,
                                ),
                                selected: _selected == wp,
                                isPersian: fa,
                                onTap: () => setState(() => _selected = wp),
                              ),
                          ],
                        ),
                        const SizedBox(height: BriskSpacing.sp16),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: BriskSpacing.sp8,
                          runSpacing: BriskSpacing.sp8,
                          children: [
                            BriskButton(
                              label: fa ? 'انصراف' : 'Cancel',
                              variant: BriskButtonVariant.secondary,
                              compact: true,
                              isPersian: fa,
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            BriskButton(
                              label: fa ? 'اعمال' : 'Apply',
                              variant: BriskButtonVariant.primary,
                              compact: true,
                              isPersian: fa,
                              onPressed: () {
                                final selection = _selected == null
                                    ? const PerChatWallpaperSelection.useDefault()
                                    : PerChatWallpaperSelection.custom(
                                        _selected!,
                                      );
                                Navigator.of(context).pop(selection);
                              },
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
      ),
    );
  }
}

class _WallpaperDefaultRow extends StatelessWidget {
  const _WallpaperDefaultRow({
    required this.selected,
    required this.globalDefaultLabel,
    required this.isPersian,
    required this.onTap,
  });

  final bool selected;
  final String globalDefaultLabel;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BriskRadius.sm,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: BriskSpacing.sp12,
          vertical: BriskSpacing.sp12,
        ),
        decoration: BoxDecoration(
          color: selected ? c.surfaceSelected : c.surface2,
          borderRadius: BriskRadius.sm,
          border: Border.all(
            color: selected ? c.brandPrimary : c.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                isPersian
                    ? 'استفاده از پیش‌فرض سراسری ($globalDefaultLabel)'
                    : 'Use global default ($globalDefaultLabel)',
                style: BriskType.labelStrong(
                  isPersian: isPersian,
                  color: c.textPrimary,
                ),
              ),
            ),
            if (selected)
              Icon(
                LucideIcons.check,
                size: 16,
                color: c.brandText,
              ),
          ],
        ),
      ),
    );
  }
}

class _WallpaperSwatchTile extends StatelessWidget {
  const _WallpaperSwatchTile({
    required this.wallpaper,
    required this.label,
    required this.selected,
    required this.isPersian,
    required this.onTap,
  });

  final ChatWallpaper wallpaper;
  final String label;
  final bool selected;
  final bool isPersian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BriskRadius.md,
        child: Container(
          width: 120,
          decoration: BoxDecoration(
            borderRadius: BriskRadius.md,
            border: Border.all(
              color: selected ? c.brandPrimary : c.borderSubtle,
              width: selected ? 2.0 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 54,
                child: ChatWallpaperLayer(
                  wallpaper: wallpaper,
                  baseColor: c.canvas,
                  accent: c.brandPrimary,
                  child: Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: selected
                        ? Padding(
                            padding: const EdgeInsets.all(6),
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: c.brandPrimary,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                LucideIcons.check,
                                size: 12,
                                color: c.brandOnPrimary,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
              Container(
                color: c.surface1,
                padding: const EdgeInsets.symmetric(
                  horizontal: BriskSpacing.sp8,
                  vertical: BriskSpacing.sp4,
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: BriskType.caption(
                    isPersian: isPersian,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
