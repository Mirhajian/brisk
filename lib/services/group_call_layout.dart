import 'package:flutter/foundation.dart';

enum CallLayoutMode { grid, speaker }

enum StreamQualityTier { off, low, medium, high }

enum ParticipantTileKind { camera, screenShare }

@immutable
class MatrixRtcDiscovery {
  const MatrixRtcDiscovery({
    required this.supported,
    required this.source,
    required this.detail,
    this.livekitServiceUrl,
  });

  final bool supported;
  final String source;
  final String detail;
  final String? livekitServiceUrl;
}

@immutable
class CallTile {
  const CallTile({
    required this.id,
    required this.participantId,
    required this.displayName,
    this.kind = ParticipantTileKind.camera,
    this.isSpeaking = false,
    this.isMuted = false,
    this.isCameraOn = true,
    this.isLocal = false,
  });

  final String id;
  final String participantId;
  final String displayName;
  final ParticipantTileKind kind;
  final bool isSpeaking;
  final bool isMuted;
  final bool isCameraOn;
  final bool isLocal;

  bool get isScreenShare => kind == ParticipantTileKind.screenShare;
}

/// Manages group-call tile ordering, multi-pinning, grid/speaker layouts,
/// double-click maximize, tile scale/resizing, and adaptive-stream quality
/// selection (wired to LiveKit AdaptiveStream once server supports MatrixRTC).
class GroupCallLayoutController extends ChangeNotifier {
  GroupCallLayoutController({
    List<CallTile> initialTiles = const [],
  }) : _tiles = List<CallTile>.from(initialTiles);

  List<CallTile> _tiles;
  final Set<String> _pinnedIds = {};
  CallLayoutMode layoutMode = CallLayoutMode.grid;
  String? maximizedTileId;
  double tileScale = 1.0; // 0.65 .. 1.6
  double speakerHeroRatio = 0.68; // 0.45 .. 0.85

  List<CallTile> get tiles => List.unmodifiable(_tiles);
  Set<String> get pinnedIds => Set.unmodifiable(_pinnedIds);
  bool isPinned(String tileId) => _pinnedIds.contains(tileId);

  List<CallTile> get orderedTiles {
    final pinned = _tiles.where((t) => _pinnedIds.contains(t.id)).toList();
    final rest = _tiles.where((t) => !_pinnedIds.contains(t.id)).toList();
    return [...pinned, ...rest];
  }

  /// Tiles promoted to the hero/stage area in Speaker mode (multi-pin aware).
  List<CallTile> get heroTiles {
    if (_tiles.isEmpty) return const [];
    final pinned = _tiles.where((t) => _pinnedIds.contains(t.id)).toList();
    if (pinned.isNotEmpty) return pinned;
    final share = _tiles.where((t) => t.isScreenShare).toList();
    if (share.isNotEmpty) return [share.first];
    final speaking = _tiles.where((t) => t.isSpeaking).toList();
    if (speaking.isNotEmpty) return [speaking.first];
    return [_tiles.first];
  }

  List<CallTile> get stripTiles {
    final heroIds = heroTiles.map((t) => t.id).toSet();
    return _tiles.where((t) => !heroIds.contains(t.id)).toList();
  }

  void setTiles(List<CallTile> next) {
    _tiles = List<CallTile>.from(next);
    final ids = _tiles.map((t) => t.id).toSet();
    _pinnedIds.removeWhere((id) => !ids.contains(id));
    if (maximizedTileId != null && !ids.contains(maximizedTileId)) {
      maximizedTileId = null;
    }
    notifyListeners();
  }

  void setLayoutMode(CallLayoutMode mode) {
    if (layoutMode == mode) return;
    layoutMode = mode;
    maximizedTileId = null;
    notifyListeners();
  }

  void togglePin(String tileId) {
    if (_pinnedIds.contains(tileId)) {
      _pinnedIds.remove(tileId);
    } else {
      _pinnedIds.add(tileId);
    }
    notifyListeners();
  }

  void toggleMaximize(String tileId) {
    maximizedTileId = maximizedTileId == tileId ? null : tileId;
    notifyListeners();
  }

  void clearMaximize() {
    if (maximizedTileId == null) return;
    maximizedTileId = null;
    notifyListeners();
  }

  void reorderTile(String draggedId, String targetId) {
    if (draggedId == targetId) return;
    final fromIdx = _tiles.indexWhere((t) => t.id == draggedId);
    final toIdx = _tiles.indexWhere((t) => t.id == targetId);
    if (fromIdx == -1 || toIdx == -1) return;
    final moved = _tiles.removeAt(fromIdx);
    _tiles.insert(toIdx, moved);
    notifyListeners();
  }

  void setTileScale(double next) {
    tileScale = next.clamp(0.65, 1.6);
    notifyListeners();
  }

  void setSpeakerHeroRatio(double next) {
    speakerHeroRatio = next.clamp(0.45, 0.85);
    notifyListeners();
  }

  /// Computes the adaptive-stream decode tier for a tile so off-screen or tiny
  /// tiles stop decoding high-resolution streams (meets bandwidth/RAM budgets).
  static StreamQualityTier recommendedQuality({
    required bool isVisible,
    required bool isMaximized,
    required bool isScreenShare,
    required double tileWidthPx,
  }) {
    if (!isVisible) return StreamQualityTier.off;
    if (isMaximized || isScreenShare || tileWidthPx >= 640) {
      return StreamQualityTier.high;
    }
    if (tileWidthPx >= 280) return StreamQualityTier.medium;
    return StreamQualityTier.low;
  }
}
