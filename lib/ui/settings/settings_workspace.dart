import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/localization.dart';
import '../../core/theme.dart';
import '../../services/devices_service.dart';
import '../../state/app_controller.dart';
import '../design/design_system.dart';
import '../widgets/brisk_toast.dart';
import 'sections/about_section.dart';
import 'sections/account_section.dart';
import 'sections/appearance_section.dart';
import 'sections/chat_calls_section.dart';
import 'sections/notifications_section.dart';
import 'sections/security_section.dart';
import 'sections/storage_section.dart';
import 'settings_models.dart';
import 'settings_primitives.dart';
import 'settings_profile_header.dart';

/// Opens Settings as a modal dialog on desktop or full-screen route if called
/// outside the inline shell workspace.
Future<void> showSettingsDialog(
  BuildContext context, {
  required AppController controller,
  SettingsCategory initialCategory = SettingsCategory.account,
  VoidCallback? onOpenAdmin,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (dialogCtx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 740),
        child: ClipRRect(
          borderRadius: BriskRadius.lg,
          child: InlineSettingsWorkspace(
            controller: controller,
            initialCategory: initialCategory,
            inline: false,
            onOpenAdmin: onOpenAdmin,
            onClose: () => Navigator.of(dialogCtx).pop(),
          ),
        ),
      ),
    ),
  );
}

/// Complete redesigned Settings workspace with 3 dedicated responsive tiers:
/// - **Desktop (`>= 1024px`):** True two-pane (`312px` rail + centered `720px` detail).
/// - **Tablet (`600–1023px`):** Compact split (`256px` rail + `640px` detail).
/// - **Mobile (`< 600px`):** Dedicated master-detail stack with back handler.
///
/// Zero blur, zero glow, zero rainbow circles, full EN/FA RTL + Persian digits.
class InlineSettingsWorkspace extends StatefulWidget {
  const InlineSettingsWorkspace({
    super.key,
    required this.controller,
    this.initialCategory = SettingsCategory.appearance,
    this.inline = true,
    this.sidebarWidth,
    this.onClose,
    this.onOpenAdmin,
    this.onRegisterBackHandler,
    this.bottomOverlay,
    this.devicesService,
  });

  final AppController controller;
  final SettingsCategory initialCategory;
  final bool inline;
  final double? sidebarWidth;
  final VoidCallback? onClose;

  /// Invoked when an admin taps **Admin Console** (visible ONLY when
  /// `controller.hasAdminRoom` is true).
  final VoidCallback? onOpenAdmin;

  final ValueChanged<bool Function()?>? onRegisterBackHandler;
  final Widget? bottomOverlay;
  final DevicesService? devicesService;

  @override
  State<InlineSettingsWorkspace> createState() =>
      _InlineSettingsWorkspaceState();
}

class _InlineSettingsWorkspaceState extends State<InlineSettingsWorkspace> {
  final TextEditingController _searchCtrl = TextEditingController();
  late final DevicesService _devicesService;
  late SettingsCategory _category;
  bool _mobileShowDetail = false;
  List<MatrixDeviceSession>? _cachedDevices;
  String? _cachedDevicesKey;

  bool get _isMacOS => !kIsWeb && Platform.isMacOS;
  bool get _isDesktopOs =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  @override
  void initState() {
    super.initState();
    _devicesService = widget.devicesService ?? DevicesService();
    _category = widget.initialCategory.canonical;
    widget.onRegisterBackHandler?.call(_handleBack);
    widget.controller.onOpenEncryptionSettings ??= _openSecurityFromCallback;
    if (widget.controller.session != null &&
        !widget.controller.serverCapabilities.hasProbed) {
      widget.controller.refreshServerCapabilities();
    }
  }

  @override
  void didUpdateWidget(covariant InlineSettingsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory) {
      _category = widget.initialCategory.canonical;
    }
    if (oldWidget.onRegisterBackHandler != widget.onRegisterBackHandler) {
      oldWidget.onRegisterBackHandler?.call(null);
      widget.onRegisterBackHandler?.call(_handleBack);
    }
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller.onOpenEncryptionSettings ==
          _openSecurityFromCallback) {
        oldWidget.controller.onOpenEncryptionSettings = null;
      }
      widget.controller.onOpenEncryptionSettings ??= _openSecurityFromCallback;
    }
  }

  @override
  void dispose() {
    if (widget.controller.onOpenEncryptionSettings ==
        _openSecurityFromCallback) {
      widget.controller.onOpenEncryptionSettings = null;
    }
    widget.onRegisterBackHandler?.call(null);
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _handleBack() {
    if (_mobileShowDetail) {
      setState(() => _mobileShowDetail = false);
      return true;
    }
    return false;
  }

  void _openSecurityFromCallback() {
    if (!mounted) return;
    setState(() {
      _category = SettingsCategory.privacy;
      _mobileShowDetail = true;
    });
  }

  void _selectCategory(SettingsCategory next, {bool openMobileDetail = false}) {
    setState(() {
      _category = next.canonical;
      if (openMobileDetail) _mobileShowDetail = true;
    });
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    BriskToast.show(
      context,
      message: message,
      kind: isError ? BriskToastKind.error : BriskToastKind.success,
    );
  }

  String _sessionKey(AppController c) {
    final s = c.session;
    if (s == null) return '';
    return '${s.homeserverUrl}|${s.userId}|${s.deviceId}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.strings;
        final theme = BriskTheme.build(
          c.themePreset.brightness,
          c.accent,
          preset: c.themePreset,
        );

        return Theme(
          data: theme,
          child: Directionality(
            textDirection: s.direction,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final isDesktop = width >= 1024;
                final isTablet = width >= 600 && width < 1024;
                final colors = context.briskColors;

                if (isDesktop || isTablet) {
                  final railWidth = isDesktop ? 312.0 : 284.0;
                  final maxDetailWidth = isDesktop ? 720.0 : 640.0;
                  return ColoredBox(
                    color: colors.canvas,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: railWidth,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surface1,
                              border: BorderDirectional(
                                end: BorderSide(
                                  color: colors.borderSubtle,
                                  width: 1.0,
                                ),
                              ),
                            ),
                            child: _buildNavPane(
                              c,
                              s,
                              isMobile: false,
                              showCloseButton: false,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _buildDetailPane(
                            c,
                            s,
                            maxWidth: maxDetailWidth,
                            isMobile: false,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                // Mobile dedicated master-detail stack
                return ColoredBox(
                  color: colors.canvas,
                  child: _mobileShowDetail
                      ? _buildDetailPane(
                          c,
                          s,
                          maxWidth: 640,
                          isMobile: true,
                        )
                      : _buildNavPane(
                          c,
                          s,
                          isMobile: true,
                          showCloseButton: false,
                        ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildNavPane(
    AppController c,
    AppStrings s, {
    required bool isMobile,
    required bool showCloseButton,
  }) {
    final colors = context.briskColors;
    final query = _searchCtrl.text.trim();
    final isSearching = query.isNotEmpty;
    final searchIndex = buildSettingsSearchIndex(
      isMacOS: _isMacOS,
      isDesktop: _isDesktopOs,
    );
    final matches = isSearching
        ? searchIndex
            .where(
              (entry) =>
                  entry.isVisible(c, c.serverCapabilities) &&
                  entry.matches(query),
            )
            .toList(growable: false)
        : const <SettingsSearchEntry>[];

    final bottomPad = isMobile ? MediaQuery.paddingOf(context).bottom + 20 : 20.0;
    final topSafe = isMobile ? MediaQuery.paddingOf(context).top : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top header (flush under ShellScreen's 36px macOS titlebar — NO duplicate inset!)
        Container(
          padding: EdgeInsets.fromLTRB(
            isMobile ? 16 : 18,
            topSafe + (isMobile ? 12 : 16),
            isMobile ? 12 : 14,
            10,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s.settings,
                  style: BriskType.pageTitle(
                    isPersian: s.isRtl,
                    color: colors.textPrimary,
                  ).copyWith(fontSize: isMobile ? 22 : 19),
                ),
              ),
              if (showCloseButton && widget.onClose != null)
                IconButton(
                  tooltip: s.close,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: Icon(
                    LucideIcons.x,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                  onPressed: widget.onClose,
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              isMobile ? 14 : 12,
              4,
              isMobile ? 14 : 12,
              bottomPad,
            ),
            children: [
              SettingsProfileHeader(
                controller: c,
                compact: isMobile,
                onOpenAccount: () => _selectCategory(
                  SettingsCategory.account,
                  openMobileDetail: isMobile,
                ),
                onShowToast: (msg) => _showToast(msg),
              ),
              const SizedBox(height: 12),
              BriskSearchField(
                controller: _searchCtrl,
                hintText: s.isRtl
                    ? 'جستجو در تنظیمات…'
                    : 'Search settings…',
                isPersian: s.isRtl,
                clearTooltip: s.isRtl ? 'پاک‌کردن' : 'Clear search',
                onChanged: (_) => setState(() {}),
                onCleared: () => setState(() {}),
              ),
              const SizedBox(height: 14),
              if (isSearching) ...[
                if (matches.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        Icon(
                          LucideIcons.searchX,
                          size: 28,
                          color: colors.textMuted,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          s.isRtl
                              ? 'موردی پیدا نشد'
                              : 'No matching settings',
                          style: BriskType.bodyCompact(
                            isPersian: s.isRtl,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SettingsGroupCard(
                    children: [
                      for (var i = 0; i < matches.length; i++) ...[
                        SettingsNavTile(
                          icon: matches[i].isAdminEntry
                              ? LucideIcons.shieldAlert
                              : matches[i].category.icon,
                          label: matches[i].title(s),
                          subtitle: matches[i].isAdminEntry
                              ? (s.isRtl ? 'مدیریت سرور' : 'Server administration')
                              : matches[i].category.label(s),
                          isPersian: s.isRtl,
                          showChevron: isMobile,
                          onTap: () {
                            final item = matches[i];
                            if (item.isAdminEntry) {
                              widget.onOpenAdmin?.call();
                              return;
                            }
                            _searchCtrl.clear();
                            _selectCategory(
                              item.category,
                              openMobileDetail: isMobile,
                            );
                          },
                        ),
                        if (i < matches.length - 1)
                          const SettingsDivider(indent: 52),
                      ],
                    ],
                  ),
              ] else ...[
                if (isMobile) ...[
                  _buildMobileGroupedNav(c, s),
                ] else ...[
                  for (final cat in kPrimarySettingsCategories) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: SettingsNavTile(
                        icon: cat.icon,
                        label: cat.label(s),
                        selected: _category == cat,
                        isPersian: s.isRtl,
                        trailingText: cat == SettingsCategory.appearance
                            ? (s.isRtl ? 'فارسی' : 'EN')
                            : null,
                        onTap: () => _selectCategory(cat),
                      ),
                    ),
                  ],
                  if (c.hasAdminRoom) ...[
                    const SizedBox(height: 10),
                    const SettingsDivider(indent: 6, endIndent: 6),
                    const SizedBox(height: 10),
                    SettingsNavTile(
                      icon: LucideIcons.shieldAlert,
                      tone: SettingsIconTone.warning,
                      label: s.isRtl ? 'کنسول مدیریت' : 'Admin Console',
                      isPersian: s.isRtl,
                      onTap: () => widget.onOpenAdmin?.call(),
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMobileGroupedNav(AppController c, AppStrings s) {
    Widget group(List<SettingsCategory> cats) {
      return SettingsGroupCard(
        children: [
          for (var i = 0; i < cats.length; i++) ...[
            SettingsNavTile(
              icon: cats[i].icon,
              label: cats[i].label(s),
              subtitle: cats[i].subtitle(s),
              trailingText: cats[i] == SettingsCategory.appearance
                  ? (s.isRtl ? 'فارسی' : 'EN')
                  : null,
              isPersian: s.isRtl,
              showChevron: true,
              onTap: () => _selectCategory(cats[i], openMobileDetail: true),
            ),
            if (i < cats.length - 1) const SettingsDivider(indent: 60),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        group(const [
          SettingsCategory.privacy,
          SettingsCategory.notifications,
        ]),
        const SizedBox(height: 14),
        group(const [
          SettingsCategory.appearance,
          SettingsCategory.chat,
          SettingsCategory.storage,
        ]),
        if (c.hasAdminRoom) ...[
          const SizedBox(height: 14),
          SettingsGroupCard(
            children: [
              SettingsNavTile(
                icon: LucideIcons.shieldAlert,
                tone: SettingsIconTone.warning,
                label: s.isRtl ? 'کنسول مدیریت' : 'Admin Console',
                subtitle: s.isRtl
                    ? 'مدیریت کاربران، اتاق‌ها و سرور'
                    : 'Manage users, rooms & server',
                isPersian: s.isRtl,
                showChevron: true,
                onTap: () => widget.onOpenAdmin?.call(),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        group(const [SettingsCategory.about]),
      ],
    );
  }

  Widget _buildDetailPane(
    AppController c,
    AppStrings s, {
    required double maxWidth,
    required bool isMobile,
  }) {
    final colors = context.briskColors;
    final topSafe = isMobile ? MediaQuery.paddingOf(context).top : 0.0;
    final bottomPad = isMobile ? MediaQuery.paddingOf(context).bottom + 24 : 36.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sticky solid header (zero blur, 1px bottom border)
        Container(
          constraints: BoxConstraints(minHeight: topSafe + 56),
          padding: EdgeInsets.fromLTRB(
            isMobile ? 8 : 28,
            topSafe + 8,
            isMobile ? 16 : 24,
            8,
          ),
          decoration: BoxDecoration(
            color: colors.surface1,
            border: Border(
              bottom: BorderSide(color: colors.borderSubtle, width: 1.0),
            ),
          ),
          child: Row(
            children: [
              if (isMobile) ...[
                IconButton(
                  tooltip: s.isRtl ? 'بازگشت' : 'Back',
                  icon: Icon(
                    s.isRtl
                        ? LucideIcons.chevronRight
                        : LucideIcons.chevronLeft,
                    size: 22,
                    color: colors.textPrimary,
                  ),
                  onPressed: () => setState(() => _mobileShowDetail = false),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  _category.label(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.pageTitle(
                    isPersian: s.isRtl,
                    color: colors.textPrimary,
                  ).copyWith(fontSize: isMobile ? 17 : 18),
                ),
              ),
              if (!isMobile && widget.onClose != null)
                IconButton(
                  tooltip: s.close,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: Icon(
                    LucideIcons.x,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                  onPressed: widget.onClose,
                ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              isMobile ? 16 : 28,
              22,
              isMobile ? 16 : 28,
              bottomPad,
            ),
            child: Align(
              alignment: AlignmentDirectional.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: _buildActiveSection(c),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActiveSection(AppController c) {
    final key = _sessionKey(c);
    final popParent = !widget.inline;
    return switch (_category.canonical) {
      SettingsCategory.account => AccountSettingsSection(
          controller: c,
          onShowToast: _showToast,
          onOpenKeyBackup: () => _selectCategory(SettingsCategory.privacy),
          popParentOnSignOut: popParent,
        ),
      SettingsCategory.privacy => SecuritySettingsSection(
          controller: c,
          devicesService: _devicesService,
          initialDevices: _cachedDevicesKey == key ? _cachedDevices : null,
          onDevicesUpdated: (session, list) {
            if (!mounted) return;
            _cachedDevicesKey =
                '${session.homeserverUrl}|${session.userId}|${session.deviceId}';
            _cachedDevices = list;
          },
          onShowToast: _showToast,
          popParentOnSignOut: popParent,
        ),
      SettingsCategory.appearance => AppearanceSettingsSection(
          controller: c,
          onShowToast: _showToast,
        ),
      SettingsCategory.notifications =>
        NotificationsSettingsSection(controller: c),
      SettingsCategory.chat => ChatCallsSettingsSection(controller: c),
      SettingsCategory.storage => StorageSettingsSection(
          controller: c,
          onShowToast: _showToast,
        ),
      SettingsCategory.about => AboutSettingsSection(
          controller: c,
          onShowToast: _showToast,
          updateService: c.updateService,
        ),
      _ => AccountSettingsSection(
          controller: c,
          onShowToast: _showToast,
          onOpenKeyBackup: () => _selectCategory(SettingsCategory.privacy),
          popParentOnSignOut: popParent,
        ),
    };
  }
}
