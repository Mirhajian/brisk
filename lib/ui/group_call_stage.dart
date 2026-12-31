import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../services/call_diagnostics_service.dart';
import '../services/group_call_layout.dart';
import 'design/design_system.dart';

bool _looksLikeGroupMatrixId(String value) {
  final trimmed = value.trim();
  return trimmed.startsWith('@') && trimmed.contains(':');
}

/// Full interactive group-call stage supporting:
/// - Grid & Speaker layouts
/// - Multi-pin participants or screen shares
/// - Double-click to maximize / restore any tile
/// - Drag & drop to reorder tiles
/// - Resize slider (Grid) & draggable hero split (Speaker)
/// - Adaptive-stream quality tier indicators (`high` / `medium` / `low` / `off`)
class GroupCallStage extends StatefulWidget {
  const GroupCallStage({
    super.key,
    required this.roomName,
    required this.discovery,
    required this.layoutController,
    required this.onClose,
    this.isHost = true,
    this.diagnosticsRecorder,
  });

  final String roomName;
  final MatrixRtcDiscovery discovery;
  final GroupCallLayoutController layoutController;
  final VoidCallback onClose;
  final bool isHost;
  final CallDiagnosticsRecorder? diagnosticsRecorder;

  @override
  State<GroupCallStage> createState() => _GroupCallStageState();
}

class _GroupCallStageState extends State<GroupCallStage> {
  bool _adminDrawerOpen = false;
  bool _roomLocked = false;
  bool _allowUnmute = true;
  bool _allowCameras = true;
  bool _allowScreenShare = true;

  String _qualityLabel(StreamQualityTier q) => switch (q) {
        StreamQualityTier.high => 'HIGH',
        StreamQualityTier.medium => 'MED',
        StreamQualityTier.low => 'LOW',
        StreamQualityTier.off => 'OFF',
      };

  void _toggleParticipantMute(CallTile tile) {
    final ctrl = widget.layoutController;
    final next = ctrl.tiles.map((t) {
      if (t.id != tile.id) return t;
      return CallTile(
        id: t.id,
        participantId: t.participantId,
        displayName: t.displayName,
        kind: t.kind,
        isSpeaking: t.isMuted ? t.isSpeaking : false,
        isMuted: !t.isMuted,
        isCameraOn: t.isCameraOn,
        isLocal: t.isLocal,
      );
    }).toList();
    ctrl.setTiles(next);
  }

  void _muteAllParticipants() {
    final ctrl = widget.layoutController;
    final next = ctrl.tiles.map((t) {
      if (t.isScreenShare || t.isLocal) return t;
      return CallTile(
        id: t.id,
        participantId: t.participantId,
        displayName: t.displayName,
        kind: t.kind,
        isSpeaking: false,
        isMuted: true,
        isCameraOn: t.isCameraOn,
        isLocal: t.isLocal,
      );
    }).toList();
    ctrl.setTiles(next);
  }

  void _spotlightParticipant(CallTile tile) {
    final ctrl = widget.layoutController;
    if (!ctrl.isPinned(tile.id)) {
      ctrl.togglePin(tile.id);
    }
    ctrl.setLayoutMode(CallLayoutMode.speaker);
  }

  Future<void> _confirmRemoveParticipant(CallTile tile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text(
          'Remove participant?',
          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: Text(
          'Remove ${tile.displayName} from this group call? They will be disconnected from the session.',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ctrl = widget.layoutController;
    final next = ctrl.tiles.where((t) => t.id != tile.id).toList();
    ctrl.setTiles(next);
  }

  Future<void> _openDiagnosticsPopover(
    BuildContext context,
    GroupCallLayoutController ctrl,
  ) async {
    final locale = Localizations.maybeLocaleOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl ||
        locale?.languageCode == 'fa';
    final recorder = widget.diagnosticsRecorder ?? CallDiagnosticsRecorder.global;
    final participantsCount =
        ctrl.tiles.where((t) => !t.isScreenShare).length;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black26,
      builder: (dialogCtx) {
        final c = dialogCtx.briskColors;
        final brightness = Theme.of(dialogCtx).brightness;
        final media = MediaQuery.sizeOf(dialogCtx);
        final maxPanelW = math.min(340.0, math.max(240.0, media.width - 24.0));

        return Directionality(
          textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
          child: SafeArea(
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  top: 56,
                  end: 16,
                  start: 16,
                  bottom: 16,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: maxPanelW,
                    maxHeight: math.max(220.0, media.height - 96.0),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      key: const ValueKey('group_call_diagnostics_popover'),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BriskRadius.lg,
                        border: Border.all(color: c.borderSubtle),
                        boxShadow: BriskElevation.floating(brightness),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
                              child: Row(
                                children: [
                                  Icon(
                                    LucideIcons.activity,
                                    size: 16,
                                    color: widget.discovery.supported
                                        ? c.statusOnline
                                        : c.statusWarning,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isRtl
                                          ? 'وضعیت اتصال و عیب‌یابی'
                                          : 'Connection & diagnostics',
                                      style: BriskType.labelStrong(
                                        isPersian: isRtl,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: isRtl ? 'بستن' : 'Close',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      LucideIcons.x,
                                      size: 16,
                                      color: c.textSecondary,
                                    ),
                                    onPressed: () =>
                                        Navigator.of(dialogCtx).pop(),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 1, color: c.borderSubtle),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          isRtl ? 'وضعیت MatrixRTC' : 'MatrixRTC',
                                          style: BriskType.caption(
                                            isPersian: isRtl,
                                            color: c.textSecondary,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        widget.discovery.supported
                                            ? (isRtl ? 'متصل' : 'Connected')
                                            : (isRtl ? 'حالت پیش‌نمایش' : 'Preview mode'),
                                        style: BriskType.caption(
                                          isPersian: isRtl,
                                          color: widget.discovery.supported
                                              ? c.statusOnline
                                              : c.statusWarning,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          isRtl ? 'شرکت‌کنندگان' : 'Participants',
                                          style: BriskType.caption(
                                            isPersian: isRtl,
                                            color: c.textSecondary,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        BriskDigits.localize(
                                          '$participantsCount',
                                          isPersian: isRtl,
                                        ),
                                        style: BriskType.caption(
                                          isPersian: isRtl,
                                          color: c.textPrimary,
                                          weight: FontWeight.w600,
                                          tabular: true,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: c.surface2,
                                      borderRadius: BriskRadius.sm,
                                      border: Border.all(color: c.borderSubtle),
                                    ),
                                    child: Text(
                                      widget.discovery.supported &&
                                              (widget.discovery.livekitServiceUrl
                                                      ?.isNotEmpty ??
                                                  false)
                                          ? '${widget.discovery.detail}\n${widget.discovery.livekitServiceUrl}'
                                          : widget.discovery.detail,
                                      key: const ValueKey(
                                        'group_call_diagnostics_detail',
                                      ),
                                      style: BriskType.caption(
                                        isPersian: isRtl,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 1, color: c.borderSubtle),
                            _GroupExportDiagnosticsRow(
                              recorder: recorder,
                              isRtl: isRtl,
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
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final locale = Localizations.maybeLocaleOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl ||
        locale?.languageCode == 'fa';
    final signalColor = widget.discovery.supported
        ? const Color(0xFF3CCB7F)
        : Colors.amber;
    final activeBars = widget.discovery.supported ? 4 : 2;

    return Material(
      color: const Color(0xFF0D1117),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: widget.layoutController,
          builder: (_, _) {
            final ctrl = widget.layoutController;
            return Column(
              children: [
                // Header
                Container(
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  color: const Color(0xFF161B22),
                  child: Row(
                    children: [
                      const Icon(Icons.groups_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${widget.roomName} · Group Call',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SegmentedButton<CallLayoutMode>(
                        style: ButtonStyle(
                          foregroundColor: WidgetStateProperty.all(Colors.white),
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(
                            value: CallLayoutMode.grid,
                            icon: Icon(Icons.grid_view_rounded, size: 15),
                            label: Text('Grid', style: TextStyle(fontSize: 12)),
                          ),
                          ButtonSegment(
                            value: CallLayoutMode.speaker,
                            icon: Icon(Icons.speaker_notes_outlined, size: 15),
                            label: Text('Speaker', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                        selected: {ctrl.layoutMode},
                        onSelectionChanged: (s) => ctrl.setLayoutMode(s.first),
                      ),
                      const SizedBox(width: 12),
                      if (ctrl.layoutMode == CallLayoutMode.grid) ...[
                        const Icon(Icons.photo_size_select_large_rounded, color: Colors.white54, size: 16),
                        SizedBox(
                          width: 110,
                          child: Slider(
                            min: 0.65,
                            max: 1.6,
                            value: ctrl.tileScale,
                            onChanged: ctrl.setTileScale,
                          ),
                        ),
                      ],
                      if (ctrl.maximizedTileId != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: p.accent),
                          icon: const Icon(Icons.close_fullscreen_rounded, size: 15),
                          label: const Text('Restore'),
                          onPressed: ctrl.clearMaximize,
                        ),
                      if (_roomLocked) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xE6DC2626),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_rounded, color: Colors.white, size: 12),
                              SizedBox(width: 4),
                              Text(
                                'Locked',
                                style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Tooltip(
                        message: isRtl
                            ? 'وضعیت اتصال و عیب‌یابی'
                            : 'Connection & diagnostics',
                        child: Semantics(
                          button: true,
                          label: isRtl
                              ? 'وضعیت اتصال و عیب‌یابی'
                              : 'Connection & diagnostics',
                          child: Material(
                            color: const Color(0xFF1F2735),
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              key: const ValueKey('group_call_signal_indicator'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _openDiagnosticsPopover(context, ctrl),
                              child: Container(
                                height: 30,
                                padding: const EdgeInsets.symmetric(horizontal: 9),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: Colors.white12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    for (int i = 0; i < 4; i++) ...[
                                      if (i > 0) const SizedBox(width: 2),
                                      Container(
                                        width: 3,
                                        height: 5.0 + i * 3.0,
                                        margin: const EdgeInsets.only(bottom: 7),
                                        decoration: BoxDecoration(
                                          color: i < activeBars
                                              ? signalColor
                                              : Colors.white.withValues(alpha: 0.22),
                                          borderRadius: BorderRadius.circular(1.5),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.isHost) ...[
                        const SizedBox(width: 8),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: _adminDrawerOpen
                                ? p.accent
                                : Colors.white.withValues(alpha: 0.1),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          icon: const Icon(Icons.admin_panel_settings_rounded, size: 16),
                          label: const Text('Admin', style: TextStyle(fontSize: 12)),
                          onPressed: () => setState(() => _adminDrawerOpen = !_adminDrawerOpen),
                        ),
                      ],
                      const SizedBox(width: 8),
                      IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: Colors.redAccent),
                        tooltip: 'Close group stage',
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                        onPressed: widget.onClose,
                      ),
                    ],
                  ),
                ),
                // Main Stage + optional Admin Controls drawer
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: LayoutBuilder(
                            builder: (_, box) {
                              if (ctrl.tiles.isEmpty) {
                                return const Center(
                                  child: Text(
                                    'No participants in stage',
                                    style: TextStyle(color: Colors.white54, fontSize: 14),
                                  ),
                                );
                              }
                              if (ctrl.maximizedTileId != null) {
                                final tile = ctrl.tiles.firstWhere(
                                  (t) => t.id == ctrl.maximizedTileId,
                                  orElse: () => ctrl.tiles.first,
                                );
                                return _buildTile(
                                  tile: tile,
                                  widthPx: box.maxWidth,
                                  isMaximized: true,
                                  ctrl: ctrl,
                                );
                              }
                              if (ctrl.layoutMode == CallLayoutMode.speaker) {
                                return _buildSpeakerLayout(ctrl, box);
                              }
                              return _buildGridLayout(ctrl, box);
                            },
                          ),
                        ),
                      ),
                      if (widget.isHost && _adminDrawerOpen)
                        _buildAdminDrawer(ctrl, p.accent),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildGridLayout(GroupCallLayoutController ctrl, BoxConstraints box) {
    final ordered = ctrl.orderedTiles;
    final baseTileWidth = (280.0 * ctrl.tileScale).clamp(170.0, 520.0);
    final rawCols = (box.maxWidth / baseTileWidth).floor().clamp(1, 5);
    final cols = ordered.length <= 4 && rawCols > 2 && box.maxHeight > 360
        ? (ordered.length <= 2 ? ordered.length.clamp(1, 2) : 2)
        : rawCols;
    final tileW = (box.maxWidth - (cols - 1) * 12) / cols;
    final rows = (ordered.length / cols).ceil().clamp(1, 6);
    final idealH = ((box.maxHeight - (rows - 1) * 12) / rows).clamp(160.0, 420.0);
    final aspect = (tileW / idealH).clamp(1.25, 1.9);

    return GridView.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: aspect,
      ),
      itemCount: ordered.length,
      itemBuilder: (_, i) => _buildDraggableTile(
        tile: ordered[i],
        widthPx: tileW,
        ctrl: ctrl,
      ),
    );
  }

  Widget _buildSpeakerLayout(GroupCallLayoutController ctrl, BoxConstraints box) {
    final hero = ctrl.heroTiles;
    final strip = ctrl.stripTiles;
    final heroHeight = (box.maxHeight * ctrl.speakerHeroRatio).clamp(180.0, box.maxHeight - 100);

    return Column(
      children: [
        SizedBox(
          height: heroHeight,
          child: Row(
            children: [
              for (int i = 0; i < hero.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(
                  child: _buildDraggableTile(
                    tile: hero[i],
                    widthPx: (box.maxWidth - (hero.length - 1) * 12) / hero.length,
                    ctrl: ctrl,
                  ),
                ),
              ],
            ],
          ),
        ),
        // Draggable split resize bar
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (d) {
            final nextRatio = (heroHeight + d.delta.dy) / box.maxHeight;
            ctrl.setSpeakerHeroRatio(nextRatio);
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeRow,
            child: SizedBox(
              height: 16,
              child: Center(
                child: Container(
                  width: 56,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: strip.isEmpty
              ? const SizedBox.shrink()
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: strip.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, i) => SizedBox(
                    width: 210,
                    child: _buildDraggableTile(
                      tile: strip[i],
                      widthPx: 210,
                      ctrl: ctrl,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildDraggableTile({
    required CallTile tile,
    required double widthPx,
    required GroupCallLayoutController ctrl,
  }) {
    return DragTarget<String>(
      onAcceptWithDetails: (details) => ctrl.reorderTile(details.data, tile.id),
      builder: (_, candidateData, _) {
        final highlighted = candidateData.isNotEmpty;
        return LongPressDraggable<String>(
          data: tile.id,
          delay: const Duration(milliseconds: 120),
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 220,
              height: 135,
              child: Opacity(
                opacity: 0.85,
                child: _buildTile(tile: tile, widthPx: 220, isMaximized: false, ctrl: ctrl),
              ),
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: highlighted ? Border.all(color: context.briskColors.glacierAccent, width: 2.0) : null,
            ),
            child: _buildTile(tile: tile, widthPx: widthPx, isMaximized: false, ctrl: ctrl),
          ),
        );
      },
    );
  }

  Widget _buildTile({
    required CallTile tile,
    required double widthPx,
    required bool isMaximized,
    required GroupCallLayoutController ctrl,
  }) {
    final pinned = ctrl.isPinned(tile.id);
    final tier = GroupCallLayoutController.recommendedQuality(
      isVisible: true,
      isMaximized: isMaximized,
      isScreenShare: tile.isScreenShare,
      tileWidthPx: widthPx,
    );
    final locale = Localizations.maybeLocaleOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl ||
        locale?.languageCode == 'fa';
    final bg = tile.isScreenShare
        ? const Color(0xFF14212E)
        : const Color(0xFF101724);
    final showSecondaryMxid = _looksLikeGroupMatrixId(tile.participantId) &&
        tile.participantId.trim().toLowerCase() !=
            tile.displayName.trim().toLowerCase();
    final isCompactTile = !isMaximized && widthPx < 240;

    return GestureDetector(
      onDoubleTap: () => ctrl.toggleMaximize(tile.id),
      child: Container(
        key: ValueKey('group_call_tile_${tile.id}'),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: tile.isSpeaking
                ? context.briskColors.glacierAccent
                : (pinned ? context.briskColors.brandPrimary : Colors.white12),
            width: tile.isSpeaking || pinned ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Center(
              child: tile.isScreenShare
                  ? const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.present_to_all_rounded, color: Colors.white54, size: 42),
                        SizedBox(height: 6),
                        Text('Screen Share', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      ],
                    )
                  : Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompactTile ? 10 : 18,
                        vertical: isCompactTile ? 10 : 16,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(120.0, widthPx - 28.0),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: EdgeInsets.all(isMaximized ? 4.5 : 3.0),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: tile.isSpeaking
                                        ? context.briskColors.glacierAccent
                                            .withValues(alpha: 0.65)
                                        : Colors.white.withValues(alpha: 0.16),
                                    width: isMaximized ? 2.0 : 1.5,
                                  ),
                                ),
                                child: BriskAvatar(
                                  key: ValueKey('group_call_avatar_${tile.id}'),
                                  initials: BriskAvatarHelper.initialsFor(
                                    tile.displayName,
                                  ),
                                  color: BriskAvatarHelper.toneFor(
                                    tile.participantId,
                                    BriskColors.dark,
                                  ),
                                  size: isMaximized ? 88 : (isCompactTile ? 46 : 58),
                                  fontSize: isMaximized ? 32 : (isCompactTile ? 18 : 22),
                                  borderColor: Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              SizedBox(height: isMaximized ? 12 : 8),
                              Text(
                                tile.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                textDirection: _looksLikeGroupMatrixId(tile.displayName)
                                    ? TextDirection.ltr
                                    : null,
                                style: TextStyle(
                                  fontFamily: BriskType.fontFamily,
                                  color: Colors.white,
                                  fontSize: isMaximized ? 18 : (isCompactTile ? 12.5 : 14),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (showSecondaryMxid) ...[
                                const SizedBox(height: 2),
                                Text(
                                  tile.participantId,
                                  key: ValueKey('group_call_mxid_${tile.id}'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                    fontFamily: BriskType.fontFamily,
                                    color: Color(0xFF94A3B8),
                                    fontSize: 11.5,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                              if (!tile.isCameraOn) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1A2436),
                                    borderRadius: BriskRadius.full,
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        LucideIcons.videoOff,
                                        size: 11,
                                        color: Colors.white70,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        isRtl ? 'دوربین خاموش' : 'Camera off',
                                        style: const TextStyle(
                                          fontFamily: BriskType.fontFamily,
                                          color: Colors.white70,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w500,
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
                    ),
            ),
            // Top-left adaptive stream tier pill
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _qualityLabel(tier),
                  style: const TextStyle(color: Colors.white70, fontSize: 9.5, fontFamily: 'Menlo'),
                ),
              ),
            ),
            // Top-right admin / pin / maximize controls
            Positioned(
              top: 6,
              right: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.isHost && !tile.isScreenShare && !tile.isLocal) ...[
                    IconButton(
                      tooltip: tile.isMuted ? 'Unmute participant' : 'Mute participant',
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(
                        backgroundColor: tile.isMuted ? const Color(0xE6DC2626) : Colors.black45,
                      ),
                      icon: Icon(
                        tile.isMuted ? LucideIcons.micOff : LucideIcons.mic,
                        color: Colors.white,
                        size: 14,
                      ),
                      onPressed: () => _toggleParticipantMute(tile),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Remove participant',
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(backgroundColor: Colors.black45),
                      icon: const Icon(
                        Icons.person_remove_rounded,
                        color: Colors.redAccent,
                        size: 14,
                      ),
                      onPressed: () => _confirmRemoveParticipant(tile),
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    tooltip: pinned ? 'Unpin tile' : 'Pin tile',
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      backgroundColor: pinned ? context.palette.accent : Colors.black45,
                    ),
                    icon: Icon(
                      pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      color: Colors.white,
                      size: 14,
                    ),
                    onPressed: () => ctrl.togglePin(tile.id),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: isMaximized ? 'Restore' : 'Maximize (or double-click)',
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(backgroundColor: Colors.black45),
                    icon: Icon(
                      isMaximized ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    onPressed: () => ctrl.toggleMaximize(tile.id),
                  ),
                ],
              ),
            ),
            // Bottom-left screen-share label / bottom-right crisp red Muted badge
            if (tile.isScreenShare || tile.isMuted)
              Positioned(
                left: 10,
                bottom: 8,
                right: 10,
                child: Row(
                  children: [
                    if (tile.isScreenShare)
                      Expanded(
                        child: Text(
                          tile.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    if (tile.isMuted) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xE6DC2626),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.mic_off_rounded, color: Colors.white, size: 11),
                            SizedBox(width: 3),
                            Text(
                              'Muted',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdminDrawer(GroupCallLayoutController ctrl, Color accent) {
    final participants = ctrl.tiles.where((t) => !t.isScreenShare).toList();
    return Container(
      width: 312,
      decoration: const BoxDecoration(
        color: Color(0xFF161B22),
        border: Border(left: BorderSide(color: Colors.white12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
            child: Row(
              children: [
                Icon(Icons.admin_panel_settings_rounded, color: accent, size: 18),
                const SizedBox(width: 8),
                const Flexible(
                  child: Text(
                    'Admin Controls',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: accent.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    'HOST',
                    style: TextStyle(
                      color: accent,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close admin panel',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                  onPressed: () => setState(() => _adminDrawerOpen = false),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white10),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 10),
              children: [
                // Quick actions
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.mic_off_rounded, size: 17),
                    label: const Text('Mute all participants', style: TextStyle(fontSize: 12.5)),
                    onPressed: participants.any((t) => !t.isLocal && !t.isMuted)
                        ? _muteAllParticipants
                        : null,
                  ),
                ),
                const SizedBox(height: 14),
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 0, 14, 6),
                  child: Text(
                    'SESSION LOCKS',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                _buildLockTile(
                  icon: Icons.lock_rounded,
                  title: 'Lock call room',
                  subtitle: 'Block new participants from joining',
                  value: _roomLocked,
                  accent: accent,
                  onChanged: (v) => setState(() => _roomLocked = v),
                ),
                _buildLockTile(
                  icon: Icons.mic_rounded,
                  title: 'Allow participants to unmute',
                  subtitle: 'When off, only host can unmute',
                  value: _allowUnmute,
                  accent: accent,
                  onChanged: (v) => setState(() => _allowUnmute = v),
                ),
                _buildLockTile(
                  icon: Icons.videocam_rounded,
                  title: 'Allow cameras',
                  subtitle: 'Permit participant video streams',
                  value: _allowCameras,
                  accent: accent,
                  onChanged: (v) => setState(() => _allowCameras = v),
                ),
                _buildLockTile(
                  icon: Icons.screen_share_rounded,
                  title: 'Allow screen sharing',
                  subtitle: 'Permit presenting screen or windows',
                  value: _allowScreenShare,
                  accent: accent,
                  onChanged: (v) => setState(() => _allowScreenShare = v),
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: Colors.white10),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                  child: Row(
                    children: [
                      Text(
                        'PARTICIPANTS (${participants.length})',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
                for (final tile in participants)
                  _buildParticipantRow(tile, ctrl, accent),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required Color accent,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      child: Row(
        children: [
          Icon(icon, color: Colors.white60, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white38, fontSize: 10.5),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.82,
            child: Switch(
              value: value,
              activeTrackColor: accent,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParticipantRow(
    CallTile tile,
    GroupCallLayoutController ctrl,
    Color accent,
  ) {
    final pinned = ctrl.isPinned(tile.id);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: pinned ? accent.withValues(alpha: 0.5) : Colors.white10,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: tile.isSpeaking
                  ? context.briskColors.glacierAccent
                  : Colors.white12,
              child: Text(
                BriskAvatarHelper.initialsFor(tile.displayName),
                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tile.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                  if (tile.isMuted)
                    const Text(
                      'Muted',
                      style: TextStyle(color: Color(0xFFF87171), fontSize: 10, fontWeight: FontWeight.w600),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: pinned ? 'Unpin' : 'Spotlight / Pin',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              icon: Icon(
                pinned ? Icons.push_pin_rounded : Icons.center_focus_strong_rounded,
                color: pinned ? accent : Colors.white70,
                size: 15,
              ),
              onPressed: () => pinned ? ctrl.togglePin(tile.id) : _spotlightParticipant(tile),
            ),
            IconButton(
              tooltip: tile.isMuted ? 'Unmute' : 'Mute',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              icon: Icon(
                tile.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                color: tile.isMuted ? const Color(0xFFF87171) : Colors.white70,
                size: 15,
              ),
              onPressed: () => _toggleParticipantMute(tile),
            ),
            if (!tile.isLocal)
              IconButton(
                tooltip: 'Remove participant',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.person_remove_rounded, color: Colors.redAccent, size: 15),
                onPressed: () => _confirmRemoveParticipant(tile),
              ),
          ],
        ),
      ),
    );
  }
}

class _GroupExportDiagnosticsRow extends StatefulWidget {
  const _GroupExportDiagnosticsRow({
    required this.recorder,
    required this.isRtl,
  });

  final CallDiagnosticsRecorder recorder;
  final bool isRtl;

  @override
  State<_GroupExportDiagnosticsRow> createState() =>
      _GroupExportDiagnosticsRowState();
}

class _GroupExportDiagnosticsRowState
    extends State<_GroupExportDiagnosticsRow> {
  bool _exporting = false;
  String? _status;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _status = null;
    });
    final res = await CallDiagnosticsService.exportToFile(
      recorder: widget.recorder,
    );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      if (res.cancelled) {
        _status = null;
      } else if (res.saved) {
        final name = res.path == null
            ? 'diagnostics.json'
            : res.path!.split(RegExp(r'[/\\]')).last;
        _status = widget.isRtl ? 'ذخیره شد: $name' : 'Saved $name';
      } else {
        _status = widget.isRtl ? 'خروجی ناموفق بود' : 'Export failed';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final title =
        widget.isRtl ? 'خروجی عیب‌یابی تماس' : 'Export call diagnostics';
    final defaultSub = widget.isRtl
        ? 'فقط آمار صوت و شبکه (بدون IP یا توکن)'
        : 'Audio & network stats only (no IPs or tokens)';
    final btnLabel = _exporting
        ? (widget.isRtl ? 'در حال ذخیره…' : 'Saving…')
        : (widget.isRtl ? 'خروجی' : 'Export');

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      child: Row(
        children: [
          Icon(LucideIcons.fileDown, color: c.textSecondary, size: 17),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: BriskType.bodyCompact(
                    isPersian: widget.isRtl,
                    color: c.textPrimary,
                    weight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _status ?? defaultSub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BriskType.micro(
                    isPersian: widget.isRtl,
                    color: _status == null ? c.textMuted : c.statusOnline,
                    tabular: false,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('group-call-diagnostics-export-btn'),
            onPressed: _exporting ? null : _export,
            child: Text(btnLabel),
          ),
        ],
      ),
    );
  }
}

/// Builds sample tiles from room members when MatrixRTC isn't live yet so the
/// layout engine (Grid / Speaker / Multi-pin / Drag / Resize / Double-click)
/// can be verified directly inside the macOS app without modifying example.org.
List<CallTile> buildPreviewTiles(String selfName, List<String> memberNames) {
  final tiles = <CallTile>[
    CallTile(
      id: 'local',
      participantId: 'local',
      displayName: '$selfName (You)',
      isLocal: true,
      isSpeaking: false,
    ),
  ];
  for (int i = 0; i < memberNames.length && i < 5; i++) {
    tiles.add(
      CallTile(
        id: 'm-$i',
        participantId: memberNames[i],
        displayName: memberNames[i],
        isSpeaking: i == 0,
        isMuted: i == 2,
      ),
    );
  }
  if (tiles.length < 3) {
    tiles.addAll(const [
      CallTile(id: 'demo-1', participantId: 'alice', displayName: 'Alice', isSpeaking: true),
      CallTile(id: 'demo-2', participantId: 'sara', displayName: 'Sara', isMuted: true),
    ]);
  }
  tiles.add(
    const CallTile(
      id: 'share-1',
      participantId: 'share',
      displayName: 'Shared Screen',
      kind: ParticipantTileKind.screenShare,
    ),
  );
  return tiles;
}
