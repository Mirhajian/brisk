import 'dart:io';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/blurhash_helper.dart';
import '../../core/text_direction.dart';
import '../design/design_system.dart';

/// A media item loaded into memory for preview and non-destructive editing
/// inside [BriskMobileMediaSendSheet].
@immutable
class BriskPickedMediaItem {
  const BriskPickedMediaItem({
    required this.id,
    required this.filename,
    required this.mimeType,
    required this.bytes,
    this.isImage = true,
    this.isVideo = false,
  });

  final String id;
  final String filename;
  final String mimeType;
  final Uint8List bytes;
  final bool isImage;
  final bool isVideo;

  int get byteLength => bytes.length;
}

/// Finalized item emitted by [BriskMobileMediaSendSheet] after applying any
/// in-memory rotation/square-crop edits and extracting `(width, height, blurHash)`.
@immutable
class BriskMobileMediaSendItemResult {
  const BriskMobileMediaSendItemResult({
    required this.filename,
    required this.mimeType,
    required this.bytes,
    required this.isImage,
    required this.isVideo,
    this.width,
    this.height,
    this.blurHash,
    this.quarterTurns = 0,
    this.isSquareCropped = false,
  });

  final String filename;
  final String mimeType;
  final Uint8List bytes;
  final bool isImage;
  final bool isVideo;
  final int? width;
  final int? height;
  final String? blurHash;
  final int quarterTurns;
  final bool isSquareCropped;
}

/// Output returned when the user submits [BriskMobileMediaSendSheet].
///
/// [caption] is intended for inline Matrix `AttachmentConfig` caption sending
/// (`BUG-A2-07`), never split into a separate unlinked message.
@immutable
class BriskMobileMediaSendResult {
  const BriskMobileMediaSendResult({
    required this.items,
    required this.caption,
  });

  final List<BriskMobileMediaSendItemResult> items;
  final String caption;
}

/// Injectable picker backend abstracting `image_picker` (Android/iOS) and
/// `file_selector` (desktop fallback) for deterministic unit/widget tests.
abstract class BriskMediaPickerBackend {
  Future<BriskPickedMediaItem?> pickCameraImage();

  Future<List<BriskPickedMediaItem>> pickGalleryImages({int? limit});
}

/// Production media picker using `image_picker` on Android/iOS and safe
/// `file_selector` fallback on desktop (macOS/Windows/Linux).
class DefaultBriskMediaPickerBackend implements BriskMediaPickerBackend {
  DefaultBriskMediaPickerBackend({ImagePicker? imagePicker})
      : _imagePicker = imagePicker ?? ImagePicker();

  final ImagePicker _imagePicker;
  int _idCounter = 0;

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<BriskPickedMediaItem?> pickCameraImage() async {
    if (_isMobilePlatform) {
      final picked = await _imagePicker.pickImage(source: ImageSource.camera);
      if (picked == null) return null;
      return _fromXFile(picked);
    }
    // Desktop fallback via file_selector when camera plugin is unavailable.
    final files = await _pickDesktopImages(allowMultiple: false);
    return files.isEmpty ? null : files.first;
  }

  @override
  Future<List<BriskPickedMediaItem>> pickGalleryImages({int? limit}) async {
    if (_isMobilePlatform) {
      final picked = await _imagePicker.pickMultiImage(limit: limit);
      if (picked.isEmpty) return const <BriskPickedMediaItem>[];
      final out = <BriskPickedMediaItem>[];
      for (final file in picked) {
        out.add(await _fromXFile(file));
      }
      return out;
    }
    final files = await _pickDesktopImages(allowMultiple: true);
    if (limit != null && files.length > limit) {
      return files.sublist(0, limit);
    }
    return files;
  }

  Future<List<BriskPickedMediaItem>> _pickDesktopImages({
    required bool allowMultiple,
  }) async {
    const typeGroup = fs.XTypeGroup(
      label: 'Images',
      extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'gif'],
    );
    final selected = allowMultiple
        ? await fs.openFiles(acceptedTypeGroups: const <fs.XTypeGroup>[typeGroup])
        : <fs.XFile>[
            if (await fs.openFile(
                  acceptedTypeGroups: const <fs.XTypeGroup>[typeGroup],
                )
                case final fs.XFile single)
              single,
          ];
    final out = <BriskPickedMediaItem>[];
    for (final file in selected) {
      final bytes = await file.readAsBytes();
      final name = file.name.isNotEmpty ? file.name : 'image_${++_idCounter}.png';
      final mime = _inferMime(name, file.mimeType);
      out.add(
        BriskPickedMediaItem(
          id: 'pick_${++_idCounter}',
          filename: name,
          mimeType: mime,
          bytes: bytes,
          isImage: mime.startsWith('image/'),
          isVideo: mime.startsWith('video/'),
        ),
      );
    }
    return out;
  }

  Future<BriskPickedMediaItem> _fromXFile(XFile file) async {
    final bytes = await file.readAsBytes();
    final name = file.name.isNotEmpty ? file.name : 'photo_${++_idCounter}.jpg';
    final mime = _inferMime(name, file.mimeType);
    return BriskPickedMediaItem(
      id: 'pick_${++_idCounter}',
      filename: name,
      mimeType: mime,
      bytes: bytes,
      isImage: mime.startsWith('image/'),
      isVideo: mime.startsWith('video/'),
    );
  }

  static String _inferMime(String filename, String? hint) {
    if (hint != null && hint.trim().isNotEmpty) return hint.trim();
    final dot = filename.lastIndexOf('.');
    final ext = dot >= 0 ? filename.substring(dot + 1).toLowerCase() : '';
    return switch (ext) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'heic' => 'image/heic',
      'mp4' => 'video/mp4',
      'mov' => 'video/quicktime',
      _ => 'image/jpeg',
    };
  }
}

/// High-level media picker service wrapping [BriskMediaPickerBackend].
class BriskMediaPickerService {
  BriskMediaPickerService({BriskMediaPickerBackend? backend})
      : _backend = backend ?? DefaultBriskMediaPickerBackend();

  final BriskMediaPickerBackend _backend;

  Future<BriskPickedMediaItem?> pickFromCamera() => _backend.pickCameraImage();

  Future<List<BriskPickedMediaItem>> pickFromGallery({int? limit}) =>
      _backend.pickGalleryImages(limit: limit);
}

/// Formats a byte count cleanly with localized EN/FA units & Persian digits.
String formatBriskFileSize(int bytes, {required bool isPersian}) {
  final safe = bytes < 0 ? 0 : bytes;
  final String raw;
  if (safe < 1024) {
    raw = isPersian ? '$safe بایت' : '$safe B';
  } else if (safe < 1024 * 1024) {
    final kb = (safe / 1024.0).toStringAsFixed(1);
    raw = isPersian ? '$kb کیلوبایت' : '$kb KB';
  } else {
    final mb = (safe / (1024.0 * 1024.0)).toStringAsFixed(1);
    raw = isPersian ? '$mb مگابایت' : '$mb MB';
  }
  return BriskDigits.localize(raw, isPersian: isPersian);
}

class _EditableMediaEntry {
  _EditableMediaEntry(this.source) : previewBytes = source.bytes;

  final BriskPickedMediaItem source;
  int quarterTurns = 0;
  bool squareCrop = false;
  Uint8List previewBytes;

  bool get isEdited => quarterTurns != 0 || squareCrop;

  void recomputePreview() {
    if (!source.isImage || !isEdited) {
      previewBytes = source.bytes;
      return;
    }
    final edited = BriskBlurHashHelper.applyInMemoryEdits(
      source.bytes,
      quarterTurns: quarterTurns,
      squareCrop: squareCrop,
    );
    previewBytes = edited ?? source.bytes;
  }
}

/// Presents [BriskMobileMediaSendSheet] as a flat-tonal modal bottom sheet
/// (zero `BackdropFilter`).
Future<BriskMobileMediaSendResult?> showBriskMobileMediaSendSheet(
  BuildContext context, {
  required List<BriskPickedMediaItem> items,
  bool isRtl = false,
  String initialCaption = '',
  BriskMediaPickerService? pickerService,
}) {
  if (items.isEmpty) return Future<BriskMobileMediaSendResult?>.value(null);
  return showModalBottomSheet<BriskMobileMediaSendResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99080B10),
    builder: (ctx) => BriskMobileMediaSendSheet(
      initialItems: items,
      isRtl: isRtl,
      initialCaption: initialCaption,
      pickerService: pickerService,
      onCancel: () => Navigator.of(ctx).pop(),
      onSubmit: (result) => Navigator.of(ctx).pop(result),
    ),
  );
}

/// Mobile-first media preview & caption sheet supporting multi-item carousel
/// thumbnails, item removal, non-destructive in-memory 90° rotation & 1:1
/// square crop (never leaving plaintext temp files on disk), file size readout,
/// and inline caption input (`BUG-A2-07`).
///
/// Full EN/FA + RTL support, zero `BackdropFilter`.
class BriskMobileMediaSendSheet extends StatefulWidget {
  const BriskMobileMediaSendSheet({
    super.key,
    required this.initialItems,
    required this.onSubmit,
    this.onCancel,
    this.pickerService,
    this.isRtl = false,
    this.initialCaption = '',
  });

  final List<BriskPickedMediaItem> initialItems;
  final ValueChanged<BriskMobileMediaSendResult> onSubmit;
  final VoidCallback? onCancel;
  final BriskMediaPickerService? pickerService;
  final bool isRtl;
  final String initialCaption;

  static const Key closeButtonKey = Key('brisk_mobile_media_close');
  static const Key rotateButtonKey = Key('brisk_mobile_media_rotate');
  static const Key squareCropButtonKey = Key('brisk_mobile_media_square_crop');
  static const Key captionFieldKey = Key('brisk_mobile_media_caption');
  static const Key sendButtonKey = Key('brisk_mobile_media_send');
  static const Key fileSizeTextKey = Key('brisk_mobile_media_file_size');
  static const Key counterTextKey = Key('brisk_mobile_media_counter');
  static const Key addMoreButtonKey = Key('brisk_mobile_media_add_more');

  static Key thumbnailKey(int index) => Key('brisk_mobile_media_thumb_$index');
  static Key removeItemKey(int index) => Key('brisk_mobile_media_remove_$index');

  @override
  State<BriskMobileMediaSendSheet> createState() =>
      _BriskMobileMediaSendSheetState();
}

class _BriskMobileMediaSendSheetState extends State<BriskMobileMediaSendSheet> {
  late final List<_EditableMediaEntry> _entries;
  late final TextEditingController _captionController;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _entries = widget.initialItems
        .map(_EditableMediaEntry.new)
        .toList(growable: true);
    _captionController = TextEditingController(text: widget.initialCaption);
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  _EditableMediaEntry? get _currentEntry =>
      _entries.isEmpty ? null : _entries[_selectedIndex.clamp(0, _entries.length - 1)];

  void _rotateSelected() {
    final entry = _currentEntry;
    if (entry == null || !entry.source.isImage) return;
    setState(() {
      entry.quarterTurns = (entry.quarterTurns + 1) % 4;
      entry.recomputePreview();
    });
  }

  void _toggleSquareCrop() {
    final entry = _currentEntry;
    if (entry == null || !entry.source.isImage) return;
    setState(() {
      entry.squareCrop = !entry.squareCrop;
      entry.recomputePreview();
    });
  }

  void _removeAt(int index) {
    if (index < 0 || index >= _entries.length) return;
    setState(() {
      _entries.removeAt(index);
      if (_entries.isEmpty) {
        _selectedIndex = 0;
      } else if (_selectedIndex >= _entries.length) {
        _selectedIndex = _entries.length - 1;
      }
    });
    if (_entries.isEmpty) {
      widget.onCancel?.call();
    }
  }

  Future<void> _addMoreFromGallery() async {
    final picker = widget.pickerService;
    if (picker == null) return;
    final added = await picker.pickFromGallery();
    if (!mounted || added.isEmpty) return;
    setState(() {
      final firstNewIndex = _entries.length;
      for (final item in added) {
        _entries.add(_EditableMediaEntry(item));
      }
      _selectedIndex = firstNewIndex;
    });
  }

  void _handleSubmit() {
    if (_entries.isEmpty) return;
    final results = <BriskMobileMediaSendItemResult>[];
    for (final entry in _entries) {
      final finalBytes = entry.previewBytes;
      final meta = entry.source.isImage
          ? BriskBlurHashHelper.extractMetadata(finalBytes)
          : null;
      final filename = entry.isEdited && entry.source.isImage
          ? _replaceExtension(entry.source.filename, 'png')
          : entry.source.filename;
      final mime = entry.isEdited && entry.source.isImage
          ? 'image/png'
          : entry.source.mimeType;

      results.add(
        BriskMobileMediaSendItemResult(
          filename: filename,
          mimeType: mime,
          bytes: finalBytes,
          isImage: entry.source.isImage,
          isVideo: entry.source.isVideo,
          width: meta?.width,
          height: meta?.height,
          blurHash: meta?.blurHash,
          quarterTurns: entry.quarterTurns,
          isSquareCropped: entry.squareCrop,
        ),
      );
    }

    widget.onSubmit(
      BriskMobileMediaSendResult(
        items: List<BriskMobileMediaSendItemResult>.unmodifiable(results),
        caption: _captionController.text.trim(),
      ),
    );
  }

  static String _replaceExtension(String filename, String ext) {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0) return '$filename.$ext';
    return '${filename.substring(0, dot)}.$ext';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final current = _currentEntry;
    final title = widget.isRtl ? 'پیش‌نمایش ارسال رسانه' : 'Send media';
    final rotateLabel = widget.isRtl ? 'چرخش ۹۰°' : 'Rotate 90°';
    final cropLabel = widget.isRtl ? 'مربع ۱:۱' : 'Square 1:1';
    final captionHint = widget.isRtl ? 'توضیحی بنویسید…' : 'Add a caption…';
    final sendLabel = widget.isRtl ? 'ارسال' : 'Send';
    final emptyLabel = widget.isRtl ? 'رسانه‌ای انتخاب نشده' : 'No media selected';

    final counterLabel = _entries.isEmpty
        ? ''
        : BriskDigits.localize(
            '${_selectedIndex + 1} / ${_entries.length}',
            isPersian: widget.isRtl,
          );
    final fileSizeLabel = current == null
        ? ''
        : formatBriskFileSize(
            current.previewBytes.length,
            isPersian: widget.isRtl,
          );
    final captionDirection = BidiDetector.detect(
      _captionController.text,
      fallback: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
    );

    return Directionality(
      textDirection: widget.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Container(
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(BriskRadius.rLg),
          ),
          border: Border.all(color: c.borderSubtle, width: 1.0),
        ),
        padding: EdgeInsets.only(
          left: BriskSpacing.sp16,
          right: BriskSpacing.sp16,
          top: BriskSpacing.sp12,
          bottom: MediaQuery.viewInsetsOf(context).bottom + BriskSpacing.sp16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Header bar
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: BriskType.sectionTitle(
                        isPersian: widget.isRtl,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  if (counterLabel.isNotEmpty)
                    Container(
                      key: BriskMobileMediaSendSheet.counterTextKey,
                      padding: const EdgeInsets.symmetric(
                        horizontal: BriskSpacing.sp8,
                        vertical: BriskSpacing.sp2,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BriskRadius.full,
                      ),
                      child: Text(
                        counterLabel,
                        style: BriskType.micro(
                          isPersian: widget.isRtl,
                          color: c.textSecondary,
                          tabular: true,
                        ),
                      ),
                    ),
                  const SizedBox(width: BriskSpacing.sp8),
                  IconButton(
                    key: BriskMobileMediaSendSheet.closeButtonKey,
                    onPressed: widget.onCancel,
                    visualDensity: VisualDensity.compact,
                    tooltip: widget.isRtl ? 'بستن' : 'Close',
                    icon: Icon(LucideIcons.x, size: 18, color: c.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: BriskSpacing.sp12),
              // Main preview stage
              Container(
                height: 220,
                decoration: BoxDecoration(
                  color: c.canvas,
                  borderRadius: BriskRadius.md,
                  border: Border.all(color: c.borderSubtle, width: 1.0),
                ),
                clipBehavior: Clip.antiAlias,
                child: current == null
                    ? Center(
                        child: Text(
                          emptyLabel,
                          style: BriskType.bodyCompact(
                            isPersian: widget.isRtl,
                            color: c.textMuted,
                          ),
                        ),
                      )
                    : current.source.isImage
                        ? Image.memory(
                            current.previewBytes,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Center(
                              child: Icon(
                                LucideIcons.imageOff,
                                size: 32,
                                color: c.textMuted,
                              ),
                            ),
                          )
                        : Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  current.source.isVideo
                                      ? LucideIcons.fileVideo
                                      : LucideIcons.file,
                                  size: 36,
                                  color: c.textSecondary,
                                ),
                                const SizedBox(height: BriskSpacing.sp8),
                                Text(
                                  current.source.filename,
                                  style: BriskType.caption(
                                    isPersian: widget.isRtl,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
              ),
              const SizedBox(height: BriskSpacing.sp12),
              // Non-destructive edit toolbar + file size
              if (current != null)
                Row(
                  children: <Widget>[
                    if (current.source.isImage) ...<Widget>[
                      OutlinedButton.icon(
                        key: BriskMobileMediaSendSheet.rotateButtonKey,
                        onPressed: _rotateSelected,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.textPrimary,
                          side: BorderSide(color: c.borderStrong),
                          padding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp12,
                            vertical: BriskSpacing.sp8,
                          ),
                        ),
                        icon: const Icon(LucideIcons.rotateCw, size: 15),
                        label: Text(
                          rotateLabel,
                          style: BriskType.caption(
                            isPersian: widget.isRtl,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: BriskSpacing.sp8),
                      OutlinedButton.icon(
                        key: BriskMobileMediaSendSheet.squareCropButtonKey,
                        onPressed: _toggleSquareCrop,
                        style: OutlinedButton.styleFrom(
                          backgroundColor:
                              current.squareCrop ? c.brandSubtle : null,
                          foregroundColor: current.squareCrop
                              ? c.brandText
                              : c.textPrimary,
                          side: BorderSide(
                            color: current.squareCrop
                                ? c.borderSelected
                                : c.borderStrong,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: BriskSpacing.sp12,
                            vertical: BriskSpacing.sp8,
                          ),
                        ),
                        icon: const Icon(LucideIcons.crop, size: 15),
                        label: Text(
                          cropLabel,
                          style: BriskType.caption(
                            isPersian: widget.isRtl,
                            color: current.squareCrop
                                ? c.brandText
                                : c.textPrimary,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Text(
                      fileSizeLabel,
                      key: BriskMobileMediaSendSheet.fileSizeTextKey,
                      style: BriskType.micro(
                        isPersian: widget.isRtl,
                        color: c.textMuted,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: BriskSpacing.sp12),
              // Multi-item carousel strip with remove badges
              if (_entries.isNotEmpty)
                SizedBox(
                  height: 64,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _entries.length +
                        (widget.pickerService != null ? 1 : 0),
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: BriskSpacing.sp8),
                    itemBuilder: (context, index) {
                      if (index == _entries.length) {
                        return InkWell(
                          key: BriskMobileMediaSendSheet.addMoreButtonKey,
                          borderRadius: BriskRadius.sm,
                          onTap: _addMoreFromGallery,
                          child: Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: c.surface2,
                              borderRadius: BriskRadius.sm,
                              border: Border.all(color: c.borderStrong),
                            ),
                            child: Icon(
                              LucideIcons.plus,
                              size: 20,
                              color: c.textSecondary,
                            ),
                          ),
                        );
                      }
                      final item = _entries[index];
                      final isSelected = index == _selectedIndex;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          InkWell(
                            key: BriskMobileMediaSendSheet.thumbnailKey(index),
                            borderRadius: BriskRadius.sm,
                            onTap: () => setState(() => _selectedIndex = index),
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BriskRadius.sm,
                                border: Border.all(
                                  color: isSelected
                                      ? c.brandPrimary
                                      : c.borderSubtle,
                                  width: isSelected ? 2.0 : 1.0,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: item.source.isImage
                                  ? Image.memory(
                                      item.previewBytes,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    )
                                  : Icon(
                                      LucideIcons.file,
                                      size: 20,
                                      color: c.textSecondary,
                                    ),
                            ),
                          ),
                          PositionedDirectional(
                            top: 2,
                            end: 2,
                            child: Material(
                              color: c.mediaTimestampPill,
                              shape: const CircleBorder(),
                              child: InkWell(
                                key: BriskMobileMediaSendSheet.removeItemKey(
                                  index,
                                ),
                                customBorder: const CircleBorder(),
                                onTap: () => _removeAt(index),
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    LucideIcons.x,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              const SizedBox(height: BriskSpacing.sp12),
              // Inline caption input + Send button (BUG-A2-07 inline caption)
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: BriskMobileMediaSendSheet.captionFieldKey,
                      controller: _captionController,
                      textDirection: captionDirection,
                      onChanged: (_) => setState(() {}),
                      style: BriskType.bodyCompact(
                        isPersian: widget.isRtl,
                        color: c.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: captionHint,
                        isDense: true,
                        filled: true,
                        fillColor: c.surface2,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: BriskSpacing.sp12,
                          vertical: BriskSpacing.sp12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BriskRadius.md,
                          borderSide: BorderSide(color: c.borderSubtle),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: BriskSpacing.sp8),
                  FilledButton.icon(
                    key: BriskMobileMediaSendSheet.sendButtonKey,
                    onPressed: _entries.isEmpty ? null : _handleSubmit,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.brandPrimary,
                      foregroundColor: c.brandOnPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: BriskSpacing.sp16,
                        vertical: BriskSpacing.sp12,
                      ),
                    ),
                    icon: const Icon(LucideIcons.sendHorizontal, size: 16),
                    label: Text(
                      sendLabel,
                      style: BriskType.labelStrong(
                        isPersian: widget.isRtl,
                        color: c.brandOnPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
