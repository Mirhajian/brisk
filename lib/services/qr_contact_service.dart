import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Outcome of validating a scanned or pasted QR payload for starting a private chat.
enum QrContactParseStatus {
  /// Valid Matrix user ID ready for user confirmation before opening a DM.
  validUser,

  /// The scanned QR belongs to the currently signed-in account.
  selfUser,

  /// Rejected because the payload looks like a sign-in QR (MSC4108), recovery
  /// key, access token, or secret rather than a public contact identifier.
  rejectedSecretOrLoginQr,

  /// Rejected because the QR points to a room/event rather than a user.
  notAUserLink,

  /// Malformed or unrelated QR content.
  invalid,
}

@immutable
class QrContactParseResult {
  const QrContactParseResult({
    required this.status,
    this.userId,
    this.canonicalLink,
  });

  final QrContactParseStatus status;
  final String? userId;
  final String? canonicalLink;

  bool get isValid =>
      status == QrContactParseStatus.validUser &&
      userId != null &&
      userId!.isNotEmpty;
}

/// Pure, security-hardened helpers for Brisk's "My QR" and "Scan" contact flow.
///
/// Guarantees:
/// - Generated QR payloads contain ONLY a public Matrix ID (`https://matrix.to/#/@user:server`)
///   — never access tokens, device keys, recovery keys, or MSC4108 login secrets.
/// - Scanned payloads are strictly validated to a Matrix user ID before the UI
///   presents a mandatory confirmation step.
class QrContactService {
  QrContactService._();

  /// Strict Matrix user ID pattern: `@localpart:server_name`.
  static final RegExp _matrixUserIdRegex = RegExp(
    r'^@[a-zA-Z0-9._=\/\-+]+:[a-zA-Z0-9.\-\[\]]+(?::\d{1,5})?$',
  );

  /// Keywords / prefixes that indicate a sign-in QR, recovery key, or token.
  static final RegExp _secretOrLoginPattern = RegExp(
    r'(?:^MATRIX[\x00-\x1f]|access_token=|refresh_token=|device_id=|recovery_key=|m\.login|syt_|sbp_|password=|secret=|^Es[A-Za-z0-9]{20,})',
    caseSensitive: false,
  );

  /// Returns `true` if [value] is a syntactically valid Matrix user ID.
  static bool isValidMatrixUserId(String value) {
    final trimmed = value.trim();
    if (trimmed.length < 4 || trimmed.length > 255) return false;
    if (trimmed.contains(RegExp(r'[\s?#&]'))) return false;
    return _matrixUserIdRegex.hasMatch(trimmed);
  }

  /// Builds the canonical `matrix.to` contact URL for [userId].
  /// Throws [ArgumentError] if [userId] is not a valid Matrix user ID.
  static String buildMatrixToContactLink(String userId) {
    final trimmed = userId.trim();
    if (!isValidMatrixUserId(trimmed)) {
      throw ArgumentError.value(
        userId,
        'userId',
        'Must be a valid Matrix user ID (@localpart:server)',
      );
    }
    return 'https://matrix.to/#/$trimmed';
  }

  /// Parses raw text scanned from a QR code or pasted by the user.
  ///
  /// Accepts:
  /// - `https://matrix.to/#/@user:server` (raw or percent-encoded, ignoring `?via=...`)
  /// - `matrix:u/user:server` (MSC2312 user URI)
  /// - `@user:server`
  ///
  /// Rejects MSC4108 QR login codes, access tokens, recovery keys, room/event
  /// links, self-QR codes, and arbitrary URLs.
  static QrContactParseResult parsePayload(
    String raw, {
    String? currentUserId,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const QrContactParseResult(status: QrContactParseStatus.invalid);
    }

    // Explicitly block MSC4108 QR login binary/text prefixes, access tokens,
    // recovery keys, or secret-bearing URIs.
    if (trimmed.startsWith('MATRIX') || _secretOrLoginPattern.hasMatch(trimmed)) {
      return const QrContactParseResult(
        status: QrContactParseStatus.rejectedSecretOrLoginQr,
      );
    }

    String? extracted;
    var sawNonUserMatrixTarget = false;

    // 1. Direct Matrix user ID: @user:server
    if (trimmed.startsWith('@')) {
      extracted = trimmed;
    } else {
      final uri = Uri.tryParse(trimmed);
      if (uri != null) {
        final scheme = uri.scheme.toLowerCase();
        final host = uri.host.toLowerCase();

        // 2. https://matrix.to/#/@user:server (or www.matrix.to)
        if ((scheme == 'https' || scheme == 'http') &&
            (host == 'matrix.to' || host == 'www.matrix.to')) {
          final fragment = uri.fragment.trim();
          if (fragment.isNotEmpty) {
            // Strip leading `/` and optional query parameters like `?via=...`.
            var target = fragment;
            while (target.startsWith('/')) {
              target = target.substring(1);
            }
            final qIdx = target.indexOf('?');
            if (qIdx >= 0) {
              final query = target.substring(qIdx + 1);
              if (_secretOrLoginPattern.hasMatch(query)) {
                return const QrContactParseResult(
                  status: QrContactParseStatus.rejectedSecretOrLoginQr,
                );
              }
              target = target.substring(0, qIdx);
            }
            String decoded;
            try {
              decoded = Uri.decodeComponent(target).trim();
            } catch (_) {
              decoded = target.trim();
            }
            if (decoded.startsWith('@') && !decoded.contains('/')) {
              extracted = decoded;
            } else if (decoded.startsWith('!') ||
                decoded.startsWith('#') ||
                decoded.contains('/\$')) {
              sawNonUserMatrixTarget = true;
            }
          }
        }
        // 3. matrix:u/user:server (MSC2312)
        else if (scheme == 'matrix') {
          if (_secretOrLoginPattern.hasMatch(uri.query)) {
            return const QrContactParseResult(
              status: QrContactParseStatus.rejectedSecretOrLoginQr,
            );
          }
          var path = uri.path.trim();
          while (path.startsWith('/')) {
            path = path.substring(1);
          }
          if (path.startsWith('u/')) {
            final rest = path.substring(2);
            if (!rest.contains('/')) {
              String decoded;
              try {
                decoded = Uri.decodeComponent(rest).trim();
              } catch (_) {
                decoded = rest.trim();
              }
              extracted = decoded.startsWith('@') ? decoded : '@$decoded';
            }
          } else if (path.startsWith('r/') || path.startsWith('roomid/')) {
            sawNonUserMatrixTarget = true;
          }
        }
      }
    }

    if (sawNonUserMatrixTarget) {
      return const QrContactParseResult(
        status: QrContactParseStatus.notAUserLink,
      );
    }

    if (extracted == null || !isValidMatrixUserId(extracted)) {
      return const QrContactParseResult(status: QrContactParseStatus.invalid);
    }

    final normalizedSelf = currentUserId?.trim().toLowerCase();
    if (normalizedSelf != null &&
        normalizedSelf.isNotEmpty &&
        extracted.toLowerCase() == normalizedSelf) {
      return QrContactParseResult(
        status: QrContactParseStatus.selfUser,
        userId: extracted,
        canonicalLink: buildMatrixToContactLink(extracted),
      );
    }

    return QrContactParseResult(
      status: QrContactParseStatus.validUser,
      userId: extracted,
      canonicalLink: buildMatrixToContactLink(extracted),
    );
  }

  /// Decodes a QR code from raw PNG/JPEG/WebP image bytes using pure-Dart
  /// `zxing2` so scanning from a saved image works on every platform including
  /// Windows. Returns `null` if no QR code is found or the image cannot decode.
  static String? decodeQrFromImageBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        return null;
      }
      final argb = Int32List(decoded.width * decoded.height);
      var idx = 0;
      for (var y = 0; y < decoded.height; y++) {
        for (var x = 0; x < decoded.width; x++) {
          final p = decoded.getPixel(x, y);
          final a = p.a.toInt().clamp(0, 255);
          final r = p.r.toInt().clamp(0, 255);
          final g = p.g.toInt().clamp(0, 255);
          final b = p.b.toInt().clamp(0, 255);
          argb[idx++] = (a << 24) | (r << 16) | (g << 8) | b;
        }
      }
      final source = RGBLuminanceSource(decoded.width, decoded.height, argb);
      final bitmap = BinaryBitmap(HybridBinarizer(source));
      final reader = QRCodeReader();
      final result = reader.decode(bitmap);
      final text = result.text.trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }
}
