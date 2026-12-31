import 'dart:math' as math;

import 'package:blurhash_dart/blurhash_dart.dart';
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;

/// Image dimensions and BlurHash metadata extracted from raw encoded image bytes.
@immutable
class BriskImageMetadata {
  const BriskImageMetadata({
    required this.width,
    required this.height,
    required this.blurHash,
  });

  final int width;
  final int height;
  final String blurHash;

  double get aspectRatio => height > 0 ? width / height : 1.0;
}

/// Safe BlurHash encoder/decoder and non-destructive in-memory image transform
/// helper backed by `blurhash_dart` and `package:image`.
///
/// Always downscales source images to a small bounding box (default ~32×32)
/// before encoding BlurHash so mobile sends never stall the UI isolate.
/// All decode paths return `null` safely on malformed hashes or corrupt bytes.
abstract final class BriskBlurHashHelper {
  /// Extracts `(width, height, blurHash)` from encoded image bytes (PNG, JPEG,
  /// WebP, GIF, etc.).
  ///
  /// Returns `null` safely if [imageBytes] is empty or cannot be decoded.
  static BriskImageMetadata? extractMetadata(
    Uint8List imageBytes, {
    int maxEncodeEdge = 32,
    int numCompX = 4,
    int numCompY = 3,
  }) {
    if (imageBytes.isEmpty) return null;
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        return null;
      }
      final origWidth = decoded.width;
      final origHeight = decoded.height;

      final safeEdge = maxEncodeEdge.clamp(8, 64);
      final img.Image sample;
      if (origWidth > safeEdge || origHeight > safeEdge) {
        final scale = safeEdge / math.max(origWidth, origHeight);
        final targetW = math.max(1, (origWidth * scale).round());
        final targetH = math.max(1, (origHeight * scale).round());
        sample = img.copyResize(
          decoded,
          width: targetW,
          height: targetH,
          interpolation: img.Interpolation.average,
        );
      } else {
        sample = decoded;
      }

      final safeX = numCompX.clamp(1, 9);
      final safeY = numCompY.clamp(1, 9);
      final encoded = BlurHash.encode(
        sample,
        numCompX: safeX,
        numCompY: safeY,
      );

      return BriskImageMetadata(
        width: origWidth,
        height: origHeight,
        blurHash: encoded.hash,
      );
    } catch (_) {
      return null;
    }
  }

  /// Decodes a [blurHash] string into lightweight PNG preview bytes of size
  /// `[width] × [height]` suitable for `Image.memory(...)`.
  ///
  /// Returns `null` safely on `null`, empty, or malformed BlurHash strings.
  static Uint8List? decodeToPngBytes(
    String? blurHash, {
    int width = 32,
    int height = 32,
    double punch = 1.0,
  }) {
    final preview = _decodeToImage(
      blurHash,
      width: width,
      height: height,
      punch: punch,
    );
    if (preview == null) return null;
    try {
      return Uint8List.fromList(img.encodePng(preview));
    } catch (_) {
      return null;
    }
  }

  /// Decodes a [blurHash] string into raw RGBA32 bytes (`width * height * 4`).
  ///
  /// Returns `null` safely on `null`, empty, or malformed BlurHash strings.
  static Uint8List? decodeToRgbaBytes(
    String? blurHash, {
    int width = 32,
    int height = 32,
    double punch = 1.0,
  }) {
    final preview = _decodeToImage(
      blurHash,
      width: width,
      height: height,
      punch: punch,
    );
    if (preview == null) return null;
    try {
      return preview.getBytes(order: img.ChannelOrder.rgba);
    } catch (_) {
      return null;
    }
  }

  /// Applies non-destructive in-memory edits (clockwise 90° [quarterTurns] and
  /// optional centered [squareCrop]) to [imageBytes] and encodes the result as
  /// PNG bytes in memory — NEVER writing plaintext temp files to disk.
  ///
  /// Returns `null` if [imageBytes] cannot be decoded.
  static Uint8List? applyInMemoryEdits(
    Uint8List imageBytes, {
    int quarterTurns = 0,
    bool squareCrop = false,
  }) {
    if (imageBytes.isEmpty) return null;
    final turns = ((quarterTurns % 4) + 4) % 4;
    if (turns == 0 && !squareCrop) {
      return imageBytes;
    }
    try {
      var working = img.decodeImage(imageBytes);
      if (working == null || working.width <= 0 || working.height <= 0) {
        return null;
      }
      if (turns != 0) {
        working = img.copyRotate(working, angle: turns * 90);
      }
      if (squareCrop && working.width != working.height) {
        final side = math.min(working.width, working.height);
        final offsetX = (working.width - side) ~/ 2;
        final offsetY = (working.height - side) ~/ 2;
        working = img.copyCrop(
          working,
          x: offsetX,
          y: offsetY,
          width: side,
          height: side,
        );
      }
      return Uint8List.fromList(img.encodePng(working));
    } catch (_) {
      return null;
    }
  }

  static img.Image? _decodeToImage(
    String? blurHash, {
    required int width,
    required int height,
    required double punch,
  }) {
    final trimmed = blurHash?.trim() ?? '';
    if (trimmed.length < 6) return null;
    if (width <= 0 || height <= 0) return null;
    try {
      final safeW = width.clamp(1, 256);
      final safeH = height.clamp(1, 256);
      final safePunch = punch.isFinite && punch > 0 ? punch : 1.0;
      final decoded = BlurHash.decode(trimmed, punch: safePunch);
      return decoded.toImage(safeW, safeH);
    } catch (_) {
      return null;
    }
  }
}
