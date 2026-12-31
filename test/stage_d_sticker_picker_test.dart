import 'dart:io';
import 'dart:typed_data';

import 'package:brisk/core/theme.dart';
import 'package:brisk/services/sticker_store.dart';
import 'package:brisk/ui/widgets/expression_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Minimal valid 1x1 transparent PNG bytes.
final Uint8List _kTinyPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Widget _wrapPanel({
  required Widget child,
  bool isRtl = false,
  Brightness brightness = Brightness.dark,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Stage D #19a: ExpressionPanel StickerPackStore integration', () {
    testWidgets(
      'empty StickerPackStore shows calm empty state + Import sticker pack button (EN & FA/RTL, zero BackdropFilter)',
      (tester) async {
        var importCalls = 0;

        await tester.pumpWidget(
          _wrapPanel(
            isRtl: false,
            child: ExpressionPanel(
              onSelectEmoji: (_) {},
              stickerPacks: const [],
              onImportStickerPack: () async => importCalls++,
              animationsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('expression_tab_btn_stickers')));
        await tester.pumpAndSettle();

        expect(find.text('Stickers coming later'), findsOneWidget);
        expect(find.text('Import sticker pack'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.tap(find.byKey(const ValueKey('sticker_import_pack_btn')));
        await tester.pump();
        expect(importCalls, 1);

        // Verify Persian RTL copy and zero BackdropFilter.
        await tester.pumpWidget(
          _wrapPanel(
            isRtl: true,
            child: ExpressionPanel(
              onSelectEmoji: (_) {},
              stickerPacks: const [],
              onImportStickerPack: () async => importCalls++,
              animationsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('استیکرها به‌زودی'), findsOneWidget);
        expect(find.text('افزودن بسته استیکر'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'populated sticker packs render pack tabs, switch grids, and invoke onStickerSelected (EN & FA/RTL)',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('brisk_sticker_ui_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final fileA1 = File('${tempDir.path}/cat_wave.png')
          ..writeAsBytesSync(_kTinyPng);
        final fileA2 = File('${tempDir.path}/cat_sleep.png')
          ..writeAsBytesSync(_kTinyPng);
        final fileB1 = File('${tempDir.path}/fox_hi.png')
          ..writeAsBytesSync(_kTinyPng);

        final packs = [
          StickerPack(
            id: 'pack_cats',
            name: 'Cats',
            items: [
              StickerPackItem(
                id: 'cat_1',
                name: 'cat_wave',
                filePath: fileA1.path,
                mimeType: 'image/png',
              ),
              StickerPackItem(
                id: 'cat_2',
                name: 'cat_sleep',
                filePath: fileA2.path,
                mimeType: 'image/png',
              ),
            ],
          ),
          StickerPack(
            id: 'pack_foxes',
            name: 'Foxes',
            items: [
              StickerPackItem(
                id: 'fox_1',
                name: 'fox_hi',
                filePath: fileB1.path,
                mimeType: 'image/png',
              ),
            ],
          ),
        ];

        StickerPackItem? selected;

        await tester.pumpWidget(
          _wrapPanel(
            isRtl: false,
            child: ExpressionPanel(
              onSelectEmoji: (_) {},
              stickerPacks: packs,
              onStickerSelected: (item) => selected = item,
              animationsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Stickers tab.
        await tester.tap(find.byKey(const ValueKey('expression_tab_btn_stickers')));
        await tester.pumpAndSettle();

        // Pack tabs and first pack's sticker grid are visible with zero BackdropFilter.
        expect(find.byKey(const ValueKey('sticker_pack_tabs')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_pack_tab_pack_cats')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_pack_tab_pack_foxes')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_item_cat_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_item_cat_2')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_item_fox_1')), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);

        // Tap sticker in first pack.
        await tester.tap(find.byKey(const ValueKey('sticker_item_cat_2')));
        await tester.pump();
        expect(selected?.id, 'cat_2');
        expect(selected?.name, 'cat_sleep');
        expect(selected?.mimeType, 'image/png');

        // Switch to second pack tab.
        await tester.tap(find.byKey(const ValueKey('sticker_pack_tab_pack_foxes')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sticker_item_fox_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('sticker_item_cat_1')), findsNothing);

        // Tap sticker in second pack under RTL layout.
        await tester.pumpWidget(
          _wrapPanel(
            isRtl: true,
            child: ExpressionPanel(
              onSelectEmoji: (_) {},
              stickerPacks: packs,
              onStickerSelected: (item) => selected = item,
              animationsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('sticker_item_fox_1')));
        await tester.pump();
        expect(selected?.id, 'fox_1');
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'default StickerPackStore.instance mounts cleanly without crashing in headless test env',
      (tester) async {
        await tester.pumpWidget(
          _wrapPanel(
            child: ExpressionPanel(
              onSelectEmoji: (_) {},
              stickerStore: StickerPackStore.instance,
              animationsEnabled: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('expression_tab_btn_stickers')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('expression_tab_stickers')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
