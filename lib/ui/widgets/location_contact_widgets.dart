import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/link_launcher.dart';
import '../../core/text_direction.dart';
import '../design/design_system.dart';

/// Standard Matrix location message type (`m.location`).
const String kMatrixLocationMsgType = 'm.location';

/// Brisk structured contact-card message type (`im.brisk.contact`).
const String kBriskContactMsgType = 'im.brisk.contact';

/// Default OpenStreetMap raster tile URL template (requires attribution).
const String kOsmTileUrlTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// Mandatory OpenStreetMap attribution notice.
const String kOsmAttributionText = '© OpenStreetMap contributors';

/// Validated geographic coordinate + optional display label for `m.location`.
@immutable
class GeoLocationData {
  const GeoLocationData({
    required this.latitude,
    required this.longitude,
    this.label,
  });

  final double latitude;
  final double longitude;
  final String? label;

  /// Validates that [latitude] is in `[-90, 90]` and [longitude] in `[-180, 180]`.
  static bool isValidCoordinates(double latitude, double longitude) {
    if (!latitude.isFinite || !longitude.isFinite) return false;
    return latitude >= -90.0 &&
        latitude <= 90.0 &&
        longitude >= -180.0 &&
        longitude <= 180.0;
  }

  /// Parses RFC 5870 `geo:lat,lon[,alt][;params]` strings with strict range
  /// validation. Returns `null` if invalid or out of range.
  static GeoLocationData? tryParseGeoUri(String raw, {String? label}) {
    final trimmed = raw.trim();
    if (trimmed.length < 7) return null;
    if (!trimmed.toLowerCase().startsWith('geo:')) return null;

    var coordPart = trimmed.substring(4);
    final semiIdx = coordPart.indexOf(';');
    if (semiIdx >= 0) {
      coordPart = coordPart.substring(0, semiIdx);
    }
    final queryIdx = coordPart.indexOf('?');
    if (queryIdx >= 0) {
      coordPart = coordPart.substring(0, queryIdx);
    }

    final parts = coordPart.split(',');
    if (parts.length < 2 || parts.length > 3) return null;

    final lat = double.tryParse(parts[0].trim());
    final lon = double.tryParse(parts[1].trim());
    if (lat == null || lon == null) return null;
    if (!isValidCoordinates(lat, lon)) return null;

    // Optional altitude must still be a finite number if present.
    if (parts.length == 3) {
      final alt = double.tryParse(parts[2].trim());
      if (alt == null || !alt.isFinite) return null;
    }

    final cleanLabel = label?.trim();
    return GeoLocationData(
      latitude: lat,
      longitude: lon,
      label: (cleanLabel == null || cleanLabel.isEmpty) ? null : cleanLabel,
    );
  }

  /// Formats as a standard RFC 5870 `geo:lat,lon` URI.
  String toGeoUri({int fractionDigits = 6}) {
    return 'geo:${latitude.toStringAsFixed(fractionDigits)},'
        '${longitude.toStringAsFixed(fractionDigits)}';
  }

  /// Human-readable coordinate string (e.g. `35.6892, 51.3890`).
  String formatCoordinates({int fractionDigits = 4}) {
    return '${latitude.toStringAsFixed(fractionDigits)}, '
        '${longitude.toStringAsFixed(fractionDigits)}';
  }

  /// Safe OpenStreetMap external URL suitable for [BriskLinkLauncher.openExternal].
  String get openStreetMapUrl {
    final lat = latitude.toStringAsFixed(6);
    final lon = longitude.toStringAsFixed(6);
    return 'https://www.openstreetmap.org/?mlat=$lat&mlon=$lon#map=15/$lat/$lon';
  }

  /// Convenience Matrix `m.location` event content map.
  Map<String, dynamic> toMatrixJson() => <String, dynamic>{
        'msgtype': kMatrixLocationMsgType,
        'body': (label != null && label!.isNotEmpty)
            ? '$label (${formatCoordinates()})'
            : formatCoordinates(),
        'geo_uri': toGeoUri(),
        if (label != null && label!.isNotEmpty) 'label': label,
      };

  /// Parses Matrix `m.location` event content.
  static GeoLocationData? fromMatrixJson(Object? raw) {
    if (raw is! Map) return null;
    final geoUri = raw['geo_uri'];
    if (geoUri is! String) return null;
    final rawLabel = raw['label'] is String
        ? raw['label'] as String
        : (raw['body'] is String ? raw['body'] as String : null);
    return tryParseGeoUri(geoUri, label: rawLabel);
  }

  LatLng get latLng => LatLng(latitude, longitude);

  @override
  bool operator ==(Object other) =>
      other is GeoLocationData &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.label == label;

  @override
  int get hashCode => Object.hash(latitude, longitude, label);
}

/// Structured contact card payload (`userId`, `displayName`, optional `avatarUrl`).
@immutable
class ContactCardData {
  const ContactCardData({
    required this.userId,
    required this.displayName,
    this.avatarUrl,
  });

  final String userId;
  final String displayName;
  final String? avatarUrl;

  static final RegExp _matrixUserIdRegex = RegExp(r'^@[^\s:]+:[^\s]+$');

  /// Returns `true` when [raw] looks like a syntactically valid Matrix user ID.
  static bool isValidMatrixUserId(String raw) =>
      _matrixUserIdRegex.hasMatch(raw.trim());

  /// Display title falling back to [userId] when [displayName] is blank.
  String get effectiveName =>
      displayName.trim().isNotEmpty ? displayName.trim() : userId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'userId': userId,
        'displayName': effectiveName,
        if (avatarUrl != null && avatarUrl!.trim().isNotEmpty)
          'avatarUrl': avatarUrl!.trim(),
      };

  String toJsonString() => jsonEncode(toJson());

  Map<String, dynamic> toMatrixJson() => <String, dynamic>{
        'msgtype': kBriskContactMsgType,
        'body': '$effectiveName ($userId)',
        'contact': toJson(),
      };

  static ContactCardData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final nested = raw['contact'] is Map ? raw['contact'] as Map : raw;
    final rawId = nested['userId'] ?? nested['user_id'];
    if (rawId is! String) return null;
    final userId = rawId.trim();
    if (!isValidMatrixUserId(userId)) return null;

    final rawName = nested['displayName'] ?? nested['display_name'];
    final displayName =
        rawName is String && rawName.trim().isNotEmpty ? rawName.trim() : userId;
    final rawAvatar = nested['avatarUrl'] ?? nested['avatar_url'];
    final avatarUrl =
        rawAvatar is String && rawAvatar.trim().isNotEmpty
            ? rawAvatar.trim()
            : null;

    return ContactCardData(
      userId: userId,
      displayName: displayName,
      avatarUrl: avatarUrl,
    );
  }

  static ContactCardData? fromJsonString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      return fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ContactCardData &&
      other.userId == userId &&
      other.displayName == displayName &&
      other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(userId, displayName, avatarUrl);
}

/// Shows [BriskLocationPickerDialog] so the user can pick coordinates on an
/// interactive OpenStreetMap canvas or enter latitude/longitude manually offline.
Future<GeoLocationData?> showLocationPickerDialog(
  BuildContext context, {
  GeoLocationData? initialLocation,
  bool isPersian = false,
  TileProvider? tileProvider,
}) {
  return showDialog<GeoLocationData>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => BriskLocationPickerDialog(
      initialLocation: initialLocation,
      isPersian: isPersian,
      tileProvider: tileProvider,
    ),
  );
}

/// Interactive location picker with `flutter_map` + OpenStreetMap attribution
/// and an offline-capable manual lat/lon & label input fallback.
///
/// Zero `BackdropFilter`, EN/FA + RTL aware, injectable [tileProvider] for
/// deterministic offline widget tests.
class BriskLocationPickerDialog extends StatefulWidget {
  const BriskLocationPickerDialog({
    super.key,
    this.initialLocation,
    this.isPersian = false,
    this.tileProvider,
  });

  final GeoLocationData? initialLocation;
  final bool isPersian;
  final TileProvider? tileProvider;

  @override
  State<BriskLocationPickerDialog> createState() =>
      _BriskLocationPickerDialogState();
}

class _BriskLocationPickerDialogState extends State<BriskLocationPickerDialog> {
  static const LatLng _defaultCenter = LatLng(35.6892, 51.3890);

  final MapController _mapController = MapController();
  late final TextEditingController _latController;
  late final TextEditingController _lonController;
  late final TextEditingController _labelController;

  late LatLng _selected;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLocation;
    _selected = initial?.latLng ?? _defaultCenter;
    _latController = TextEditingController(
      text: _selected.latitude.toStringAsFixed(6),
    );
    _lonController = TextEditingController(
      text: _selected.longitude.toStringAsFixed(6),
    );
    _labelController = TextEditingController(text: initial?.label ?? '');
  }

  @override
  void dispose() {
    _latController.dispose();
    _lonController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  void _selectFromMap(LatLng point) {
    if (!GeoLocationData.isValidCoordinates(point.latitude, point.longitude)) {
      return;
    }
    setState(() {
      _selected = point;
      _latController.text = point.latitude.toStringAsFixed(6);
      _lonController.text = point.longitude.toStringAsFixed(6);
      _validationError = null;
    });
  }

  void _syncMapFromInputs() {
    final lat = double.tryParse(_latController.text.trim());
    final lon = double.tryParse(_lonController.text.trim());
    if (lat == null || lon == null) return;
    if (!GeoLocationData.isValidCoordinates(lat, lon)) return;
    final next = LatLng(lat, lon);
    setState(() {
      _selected = next;
      _validationError = null;
    });
    try {
      _mapController.move(next, _mapController.camera.zoom);
    } catch (_) {
      // Map controller may not be attached in minimal test layouts.
    }
  }

  void _submit() {
    final fa = widget.isPersian;
    final lat = double.tryParse(_latController.text.trim());
    final lon = double.tryParse(_lonController.text.trim());
    if (lat == null ||
        lon == null ||
        !GeoLocationData.isValidCoordinates(lat, lon)) {
      setState(() {
        _validationError = fa
            ? 'مختصات نامعتبر است (عرض: -90 تا 90، طول: -180 تا 180).'
            : 'Enter valid coordinates (lat -90..90, lon -180..180).';
      });
      return;
    }

    final label = _labelController.text.trim();
    Navigator.of(context).pop(
      GeoLocationData(
        latitude: lat,
        longitude: lon,
        label: label.isEmpty ? null : label,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;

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
                constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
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
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: c.brandSubtle,
                                borderRadius: BriskRadius.sm,
                                border: Border.all(color: c.borderSelected),
                              ),
                              child: Icon(
                                LucideIcons.mapPin,
                                size: 17,
                                color: c.brandText,
                              ),
                            ),
                            const SizedBox(width: BriskSpacing.sp12),
                            Expanded(
                              child: Text(
                                fa ? 'اشتراک‌گذاری موقعیت مکانی' : 'Share location',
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
                        ClipRRect(
                          borderRadius: BriskRadius.md,
                          child: Container(
                            height: 200,
                            decoration: BoxDecoration(
                              color: c.surface2,
                              border: Border.all(color: c.borderSubtle),
                              borderRadius: BriskRadius.md,
                            ),
                            child: Stack(
                              children: [
                                FlutterMap(
                                  mapController: _mapController,
                                  options: MapOptions(
                                    initialCenter: _selected,
                                    initialZoom: 13.0,
                                    onTap: (_, point) => _selectFromMap(point),
                                  ),
                                  children: [
                                    TileLayer(
                                      urlTemplate: kOsmTileUrlTemplate,
                                      userAgentPackageName: 'io.github.mirhajian.brisk',
                                      tileProvider: widget.tileProvider,
                                    ),
                                    MarkerLayer(
                                      markers: <Marker>[
                                        Marker(
                                          point: _selected,
                                          width: 36,
                                          height: 36,
                                          child: Icon(
                                            LucideIcons.mapPin,
                                            size: 28,
                                            color: c.brandPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                Positioned(
                                  right: 6,
                                  bottom: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.surface1.withValues(alpha: 0.92),
                                      borderRadius: BriskRadius.sm,
                                      border: Border.all(color: c.borderSubtle),
                                    ),
                                    child: Text(
                                      kOsmAttributionText,
                                      textDirection: TextDirection.ltr,
                                      style: BriskType.micro(
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: BriskSpacing.sp12),
                        Text(
                          fa
                              ? 'برای انتخاب نقطه روی نقشه بزنید یا مختصات را به‌صورت دستی وارد کنید (قابل استفاده در حالت آفلاین).'
                              : 'Tap the map or enter coordinates manually (works offline).',
                          style: BriskType.caption(
                            isPersian: fa,
                            color: c.textSecondary,
                          ),
                        ),
                        const SizedBox(height: BriskSpacing.sp12),
                        Row(
                          children: [
                            Expanded(
                              child: _LocationInputField(
                                controller: _latController,
                                label: fa ? 'عرض جغرافیایی' : 'Latitude',
                                hint: '35.6892',
                                isPersian: fa,
                                isMono: true,
                                onChanged: (_) => _syncMapFromInputs(),
                              ),
                            ),
                            const SizedBox(width: BriskSpacing.sp8),
                            Expanded(
                              child: _LocationInputField(
                                controller: _lonController,
                                label: fa ? 'طول جغرافیایی' : 'Longitude',
                                hint: '51.3890',
                                isPersian: fa,
                                isMono: true,
                                onChanged: (_) => _syncMapFromInputs(),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: BriskSpacing.sp8),
                        _LocationInputField(
                          controller: _labelController,
                          label: fa ? 'برچسب مکان (اختیاری)' : 'Place label (optional)',
                          hint: fa ? 'مثلاً دفتر مرکزی' : 'e.g. Main office',
                          isPersian: fa,
                          isMono: false,
                        ),
                        if (_validationError != null) ...[
                          const SizedBox(height: BriskSpacing.sp8),
                          Text(
                            _validationError!,
                            style: BriskType.caption(
                              isPersian: fa,
                              color: c.statusDangerText,
                            ),
                          ),
                        ],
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
                              label: fa ? 'ارسال موقعیت' : 'Send location',
                              variant: BriskButtonVariant.primary,
                              compact: true,
                              isPersian: fa,
                              leadingIcon: LucideIcons.mapPin,
                              onPressed: _submit,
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

class _LocationInputField extends StatelessWidget {
  const _LocationInputField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.isPersian,
    required this.isMono,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final bool isPersian;
  final bool isMono;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: BriskType.caption(
            isPersian: isPersian,
            color: c.textSecondary,
          ),
        ),
        const SizedBox(height: BriskSpacing.sp4),
        TextField(
          controller: controller,
          onChanged: onChanged,
          textDirection: isMono ? TextDirection.ltr : null,
          keyboardType: isMono
              ? const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                )
              : TextInputType.text,
          style: isMono
              ? BriskType.mono(color: c.textPrimary)
              : BriskType.bodyCompact(
                  isPersian: isPersian,
                  color: c.textPrimary,
                ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: BriskType.bodyCompact(
              isPersian: isPersian,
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
              borderSide: BorderSide(color: c.glacierAccent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact timeline location bubble with map preview, coordinates, optional
/// place label, OpenStreetMap attribution, and `"Open in Maps"` external launch.
///
/// Zero `BackdropFilter`, EN/FA + RTL aware.
class BriskLocationBubble extends StatelessWidget {
  const BriskLocationBubble({
    super.key,
    required this.location,
    this.isOutgoing = false,
    this.isPersian = false,
    this.tileProvider,
    this.onOpenMaps,
  });

  final GeoLocationData location;
  final bool isOutgoing;
  final bool isPersian;
  final TileProvider? tileProvider;
  final Future<void> Function(String url)? onOpenMaps;

  Future<void> _openMaps() async {
    final url = location.openStreetMapUrl;
    final override = onOpenMaps;
    if (override != null) {
      await override(url);
      return;
    }
    await BriskLinkLauncher.openExternal(url);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = isPersian;

    final cardBg = isOutgoing ? c.bubbleOutgoingQuoteBg : c.surface1;
    final borderColor =
        isOutgoing ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
    final titleColor = isOutgoing ? c.bubbleOutgoingText : c.textPrimary;
    final subColor = isOutgoing ? c.bubbleOutgoingMeta : c.textSecondary;
    final actionColor = isOutgoing ? c.bubbleOutgoingRead : c.brandText;

    final label = location.label;
    final labelDir = label == null
        ? (fa ? TextDirection.rtl : TextDirection.ltr)
        : BidiDetector.detect(
            label,
            fallback: fa ? TextDirection.rtl : TextDirection.ltr,
          );

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BriskRadius.md,
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 132,
                child: Stack(
                  children: [
                    IgnorePointer(
                      child: FlutterMap(
                        options: MapOptions(
                          initialCenter: location.latLng,
                          initialZoom: 14.0,
                          interactionOptions: const InteractionOptions(
                            flags: InteractiveFlag.none,
                          ),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: kOsmTileUrlTemplate,
                            userAgentPackageName: 'io.github.mirhajian.brisk',
                            tileProvider: tileProvider,
                          ),
                          MarkerLayer(
                            markers: <Marker>[
                              Marker(
                                point: location.latLng,
                                width: 32,
                                height: 32,
                                child: Icon(
                                  LucideIcons.mapPin,
                                  size: 26,
                                  color: c.brandPrimary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 6,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface1.withValues(alpha: 0.90),
                          borderRadius: BriskRadius.sm,
                        ),
                        child: Text(
                          kOsmAttributionText,
                          textDirection: TextDirection.ltr,
                          style: BriskType.micro(color: c.textSecondary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(BriskSpacing.sp12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (label != null && label.isNotEmpty) ...[
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textDirection: labelDir,
                        style: BriskType.labelStrong(
                          isPersian: labelDir == TextDirection.rtl,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: BriskSpacing.sp2),
                    ],
                    Text(
                      location.formatCoordinates(),
                      textDirection: TextDirection.ltr,
                      style: BriskType.mono(
                        fontSize: 12,
                        color: subColor,
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp8),
                    InkWell(
                      onTap: _openMaps,
                      borderRadius: BriskRadius.sm,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: BriskSpacing.sp4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.externalLink,
                              size: 14,
                              color: actionColor,
                            ),
                            const SizedBox(width: BriskSpacing.sp4),
                            Flexible(
                              child: Text(
                                fa ? 'باز کردن روی نقشه' : 'Open in Maps',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BriskType.labelStrong(
                                  isPersian: fa,
                                  color: actionColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clean contact card rendered inside a chat timeline with avatar, display name,
/// Matrix user ID, and a `"Message"` / `"ارسال پیام"` action button.
///
/// Zero `BackdropFilter`, EN/FA + RTL aware.
class BriskContactCardBubble extends StatelessWidget {
  const BriskContactCardBubble({
    super.key,
    required this.contact,
    this.isOutgoing = false,
    this.isPersian = false,
    this.onMessage,
  });

  final ContactCardData contact;
  final bool isOutgoing;
  final bool isPersian;
  final ValueChanged<String>? onMessage;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = isPersian;

    final cardBg = isOutgoing ? c.bubbleOutgoingQuoteBg : c.surface1;
    final borderColor =
        isOutgoing ? c.bubbleOutgoingQuoteBorder : c.borderSubtle;
    final titleColor = isOutgoing ? c.bubbleOutgoingText : c.textPrimary;
    final idColor = isOutgoing ? c.bubbleOutgoingMeta : c.textSecondary;
    final initials = BriskAvatarHelper.initialsFor(contact.effectiveName);
    final avatarBg = BriskAvatarHelper.toneFor(contact.userId, c);

    final nameDir = BidiDetector.detect(
      contact.effectiveName,
      fallback: fa ? TextDirection.rtl : TextDirection.ltr,
    );

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Container(
          padding: const EdgeInsets.all(BriskSpacing.sp12),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BriskRadius.md,
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  BriskAvatar(
                    initials: initials,
                    color: avatarBg,
                    size: 40,
                    semanticsLabel: contact.effectiveName,
                  ),
                  const SizedBox(width: BriskSpacing.sp12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          contact.effectiveName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: nameDir,
                          style: BriskType.labelStrong(
                            isPersian: nameDir == TextDirection.rtl,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: BriskSpacing.sp2),
                        Text(
                          contact.userId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: BriskType.mono(
                            fontSize: 11.5,
                            color: idColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: BriskSpacing.sp12),
              BriskButton(
                label: fa ? 'ارسال پیام' : 'Message',
                leadingIcon: LucideIcons.messageSquare,
                variant: isOutgoing
                    ? BriskButtonVariant.secondary
                    : BriskButtonVariant.primary,
                compact: true,
                expand: true,
                isPersian: fa,
                onPressed: onMessage == null
                    ? null
                    : () => onMessage!(contact.userId),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows a dialog allowing the user to pick an existing contact or enter a
/// Matrix ID manually to share a [ContactCardData] in chat.
Future<ContactCardData?> showShareContactDialog(
  BuildContext context, {
  List<ContactCardData> contacts = const <ContactCardData>[],
  bool isPersian = false,
}) {
  return showDialog<ContactCardData>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => _ShareContactDialog(
      contacts: contacts,
      isPersian: isPersian,
    ),
  );
}

class _ShareContactDialog extends StatefulWidget {
  const _ShareContactDialog({
    required this.contacts,
    required this.isPersian,
  });

  final List<ContactCardData> contacts;
  final bool isPersian;

  @override
  State<_ShareContactDialog> createState() => _ShareContactDialogState();
}

class _ShareContactDialogState extends State<_ShareContactDialog> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _userIdController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  String? _validationError;

  @override
  void dispose() {
    _searchController.dispose();
    _userIdController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  List<ContactCardData> get _filteredContacts {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return widget.contacts;
    return widget.contacts.where((c) {
      return c.effectiveName.toLowerCase().contains(q) ||
          c.userId.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  void _submitManual() {
    final fa = widget.isPersian;
    final userId = _userIdController.text.trim();
    if (!ContactCardData.isValidMatrixUserId(userId)) {
      setState(() {
        _validationError = fa
            ? 'شناسه ماتریکس معتبر وارد کنید (مثلاً @user:server.org).'
            : 'Enter a valid Matrix ID (e.g. @user:server.org).';
      });
      return;
    }
    final displayName = _nameController.text.trim();
    Navigator.of(context).pop(
      ContactCardData(
        userId: userId,
        displayName: displayName.isEmpty ? userId : displayName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;
    final filtered = _filteredContacts;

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
                constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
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
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: c.brandSubtle,
                                borderRadius: BriskRadius.sm,
                                border: Border.all(color: c.borderSelected),
                              ),
                              child: Icon(
                                LucideIcons.user,
                                size: 17,
                                color: c.brandText,
                              ),
                            ),
                            const SizedBox(width: BriskSpacing.sp12),
                            Expanded(
                              child: Text(
                                fa ? 'اشتراک‌گذاری مخاطب' : 'Share contact',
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
                        if (widget.contacts.isNotEmpty) ...[
                          const SizedBox(height: BriskSpacing.sp12),
                          TextField(
                            controller: _searchController,
                            onChanged: (_) => setState(() {}),
                            style: BriskType.bodyCompact(
                              isPersian: fa,
                              color: c.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: fa
                                  ? 'جستجو در مخاطبین…'
                                  : 'Search contacts…',
                              hintStyle: BriskType.bodyCompact(
                                isPersian: fa,
                                color: c.textMuted,
                              ),
                              prefixIcon: Icon(
                                LucideIcons.search,
                                size: 16,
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
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 180),
                            child: Material(
                              color: c.surface1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BriskRadius.sm,
                                side: BorderSide(color: c.borderSubtle),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount: filtered.length,
                                separatorBuilder: (_, __) =>
                                    Divider(height: 1, color: c.borderSubtle),
                                itemBuilder: (_, index) {
                                  final contact = filtered[index];
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: BriskSpacing.sp8,
                                    ),
                                    leading: BriskAvatar(
                                      initials: BriskAvatarHelper.initialsFor(
                                        contact.effectiveName,
                                      ),
                                      color: BriskAvatarHelper.toneFor(
                                        contact.userId,
                                        c,
                                      ),
                                      size: 32,
                                    ),
                                    title: Text(
                                      contact.effectiveName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: BriskType.labelStrong(
                                        isPersian: fa,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                    subtitle: Text(
                                      contact.userId,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textDirection: TextDirection.ltr,
                                      style: BriskType.mono(
                                        fontSize: 11,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                    onTap: () =>
                                        Navigator.of(context).pop(contact),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: BriskSpacing.sp12),
                          Divider(height: 1, color: c.borderSubtle),
                        ],
                        const SizedBox(height: BriskSpacing.sp12),
                        _LocationInputField(
                          controller: _userIdController,
                          label: fa ? 'شناسه ماتریکس' : 'Matrix ID',
                          hint: '@alice:example.org',
                          isPersian: fa,
                          isMono: true,
                        ),
                        const SizedBox(height: BriskSpacing.sp8),
                        _LocationInputField(
                          controller: _nameController,
                          label: fa ? 'نام نمایشی (اختیاری)' : 'Display name (optional)',
                          hint: fa ? 'مثلاً سارا' : 'e.g. Alice',
                          isPersian: fa,
                          isMono: false,
                        ),
                        if (_validationError != null) ...[
                          const SizedBox(height: BriskSpacing.sp8),
                          Text(
                            _validationError!,
                            style: BriskType.caption(
                              isPersian: fa,
                              color: c.statusDangerText,
                            ),
                          ),
                        ],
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
                              label: fa ? 'اشتراک‌گذاری' : 'Share',
                              variant: BriskButtonVariant.primary,
                              compact: true,
                              isPersian: fa,
                              onPressed: _submitManual,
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
