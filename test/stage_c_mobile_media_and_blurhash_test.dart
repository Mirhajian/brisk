import 'package:brisk/core/blurhash_helper.dart';
import 'package:brisk/core/theme.dart';
import 'package:brisk/ui/widgets/mobile_media_send_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;

Uint8List _makeSyntheticPng({
  required int width,
  required int height,
  int redBase = 40,
  int greenBase = 110,
  int blueBase = 210,
}) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final r = (redBase + (x * 160 ~/ width)).clamp(0, 255);
      final g = (greenBase + (y * 100 ~/ height)).clamp(0, 255);
      final b = blueBase.clamp(0, 255);
      image.setPixelRgba(x, y, r, g, b, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

class _FakeMediaPickerBackend implements BriskMediaPickerBackend {
  _FakeMediaPickerBackend({
    this.cameraItem,
    this.galleryItems = const <BriskPickedMediaItem>[],
  });

  final BriskPickedMediaItem? cameraItem;
  final List<BriskPickedMediaItem> galleryItems;

  @override
  Future<BriskPickedMediaItem?> pickCameraImage() async => cameraItem;

  @override
  Future<List<BriskPickedMediaItem>> pickGalleryImages({int? limit}) async {
    if (limit != null && galleryItems.length > limit) {
      return galleryItems.sublist(0, limit);
    }
    return galleryItems;
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: BriskTheme.build(Brightness.light, BriskAccent.azure),
    home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: child)),
  );
}

void main() {
  group('BriskBlurHashHelper', () {
    test('extractMetadata encodes downscaled BlurHash and preserves original dimensions', () {
      final png = _makeSyntheticPng(width: 96, height: 64);
      final meta = BriskBlurHashHelper.extractMetadata(png);

      expect(meta, isNotNull);
      expect(meta!.width, 96);
      expect(meta.height, 64);
      expect(meta.blurHash.length, greaterThanOrEqualTo(6));

      // Roundtrip decode to PNG and RGBA preview bytes.
      final previewPng = BriskBlurHashHelper.decodeToPngBytes(
        meta.blurHash,
        width: 24,
        height: 16,
      );
      expect(previewPng, isNotNull);
      final decodedPreview = img.decodePng(previewPng!);
      expect(decodedPreview, isNotNull);
      expect(decodedPreview!.width, 24);
      expect(decodedPreview.height, 16);

      final rgba = BriskBlurHashHelper.decodeToRgbaBytes(
        meta.blurHash,
        width: 16,
        height: 12,
      );
      expect(rgba, isNotNull);
      expect(rgba!.length, 16 * 12 * 4);
    });

    test('returns null safely for malformed BlurHash strings and corrupt image bytes', () {
      expect(BriskBlurHashHelper.extractMetadata(Uint8List(0)), isNull);
      expect(
        BriskBlurHashHelper.extractMetadata(Uint8List.fromList(<int>[1, 2, 3])),
        isNull,
      );
      expect(BriskBlurHashHelper.decodeToPngBytes(null), isNull);
      expect(BriskBlurHashHelper.decodeToPngBytes(''), isNull);
      expect(BriskBlurHashHelper.decodeToPngBytes('abc'), isNull);
      expect(BriskBlurHashHelper.decodeToPngBytes('not-a-valid-blurhash'), isNull);
      expect(BriskBlurHashHelper.decodeToRgbaBytes('%%%bad%%%'), isNull);
    });

    test('applyInMemoryEdits rotates 90 degrees and square-crops without disk I/O', () {
      final png = _makeSyntheticPng(width: 80, height: 40);

      final rotated = BriskBlurHashHelper.applyInMemoryEdits(
        png,
        quarterTurns: 1,
      );
      expect(rotated, isNotNull);
      final rotatedImg = img.decodePng(rotated!);
      expect(rotatedImg!.width, 40);
      expect(rotatedImg.height, 80);

      final cropped = BriskBlurHashHelper.applyInMemoryEdits(
        png,
        quarterTurns: 1,
        squareCrop: true,
      );
      expect(cropped, isNotNull);
      final croppedImg = img.decodePng(cropped!);
      expect(croppedImg!.width, 40);
      expect(croppedImg.height, 40);
    });
  });

  group('BriskMediaPickerService', () {
    test('delegates camera and multi-image gallery picks to injectable backend', () async {
      final camItem = BriskPickedMediaItem(
        id: 'cam1',
        filename: 'camera.png',
        mimeType: 'image/png',
        bytes: _makeSyntheticPng(width: 32, height: 24),
      );
      final galItems = <BriskPickedMediaItem>[
        BriskPickedMediaItem(
          id: 'g1',
          filename: 'one.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 40, height: 30),
        ),
        BriskPickedMediaItem(
          id: 'g2',
          filename: 'two.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 40, height: 30),
        ),
      ];

      final service = BriskMediaPickerService(
        backend: _FakeMediaPickerBackend(
          cameraItem: camItem,
          galleryItems: galItems,
        ),
      );

      expect((await service.pickFromCamera())?.id, 'cam1');
      expect((await service.pickFromGallery(limit: 1)), hasLength(1));
      expect((await service.pickFromGallery()), hasLength(2));
    });
  });

  group('BriskMobileMediaSendSheet (EN & FA RTL, zero BackdropFilter)', () {
    testWidgets('supports multi-item preview, remove, rotate, square crop, and inline caption submit (EN)', (tester) async {
      final items = <BriskPickedMediaItem>[
        BriskPickedMediaItem(
          id: 'img1',
          filename: 'landscape.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 80, height: 40),
        ),
        BriskPickedMediaItem(
          id: 'img2',
          filename: 'second.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 60, height: 30, redBase: 160),
        ),
      ];

      BriskMobileMediaSendResult? submitted;
      await tester.pumpWidget(
        _wrap(
          BriskMobileMediaSendSheet(
            initialItems: items,
            isRtl: false,
            onSubmit: (res) => submitted = res,
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.text('Rotate 90°'), findsOneWidget);
      expect(find.text('Square 1:1'), findsOneWidget);

      // Rotate item 0 by 90° (80x40 -> 40x80) and toggle square crop (-> 40x40).
      await tester.tap(find.byKey(BriskMobileMediaSendSheet.rotateButtonKey));
      await tester.pump();
      await tester.tap(find.byKey(BriskMobileMediaSendSheet.squareCropButtonKey));
      await tester.pump();

      // Remove second item -> count becomes 1 / 1.
      await tester.tap(find.byKey(BriskMobileMediaSendSheet.removeItemKey(1)));
      await tester.pump();
      expect(find.text('1 / 1'), findsOneWidget);

      // Enter inline caption and submit.
      await tester.enterText(
        find.byKey(BriskMobileMediaSendSheet.captionFieldKey),
        '  Sunset from the ridge  ',
      );
      await tester.pump();
      await tester.tap(find.byKey(BriskMobileMediaSendSheet.sendButtonKey));
      await tester.pump();

      expect(submitted, isNotNull);
      expect(submitted!.caption, 'Sunset from the ridge');
      expect(submitted!.items, hasLength(1));
      final sent = submitted!.items.single;
      expect(sent.quarterTurns, 1);
      expect(sent.isSquareCropped, isTrue);
      expect(sent.width, 40);
      expect(sent.height, 40);
      expect(sent.blurHash, isNotNull);
      expect(sent.blurHash!.length, greaterThanOrEqualTo(6));
    });

    testWidgets('renders Persian RTL labels and Persian digits with zero BackdropFilter', (tester) async {
      final items = <BriskPickedMediaItem>[
        BriskPickedMediaItem(
          id: 'fa1',
          filename: 'photo.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 48, height: 32),
        ),
        BriskPickedMediaItem(
          id: 'fa2',
          filename: 'photo2.png',
          mimeType: 'image/png',
          bytes: _makeSyntheticPng(width: 48, height: 32),
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          BriskMobileMediaSendSheet(
            initialItems: items,
            isRtl: true,
            onSubmit: (_) {},
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('پیش‌نمایش ارسال رسانه'), findsOneWidget);
      expect(find.text('۱ / ۲'), findsOneWidget);
      expect(find.text('چرخش ۹۰°'), findsOneWidget);
      expect(find.text('مربع ۱:۱'), findsOneWidget);
      expect(find.text('ارسال'), findsOneWidget);
      expect(
        find.byKey(BriskMobileMediaSendSheet.fileSizeTextKey),
        findsOneWidget,
      );
      final sizeText = tester.widget<Text>(
        find.byKey(BriskMobileMediaSendSheet.fileSizeTextKey),
      );
      expect(RegExp(r'[۰-۹]').hasMatch(sizeText.data ?? ''), isTrue);
    });
  });
}
