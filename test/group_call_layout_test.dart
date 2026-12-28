import 'package:brisk/core/theme.dart';
import 'package:brisk/services/group_call_layout.dart';
import 'package:brisk/ui/group_call_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GroupCallLayoutController', () {
    test('supports multi-pinning and promotes pinned tiles in speaker mode', () {
      final ctrl = GroupCallLayoutController(
        initialTiles: const [
          CallTile(id: 'a', participantId: 'a', displayName: 'Alice'),
          CallTile(id: 'b', participantId: 'b', displayName: 'Bob'),
          CallTile(id: 'c', participantId: 'c', displayName: 'Carol'),
        ],
      );

      ctrl.togglePin('b');
      ctrl.togglePin('c');
      expect(ctrl.orderedTiles.map((t) => t.id).toList(), ['b', 'c', 'a']);
      expect(ctrl.heroTiles.map((t) => t.id).toList(), ['b', 'c']);
      expect(ctrl.stripTiles.map((t) => t.id).toList(), ['a']);

      ctrl.togglePin('b');
      expect(ctrl.heroTiles.map((t) => t.id).toList(), ['c']);
    });

    test('reorders tiles via drag-and-drop and clamps resize scale', () {
      final ctrl = GroupCallLayoutController(
        initialTiles: const [
          CallTile(id: '1', participantId: '1', displayName: 'One'),
          CallTile(id: '2', participantId: '2', displayName: 'Two'),
          CallTile(id: '3', participantId: '3', displayName: 'Three'),
        ],
      );
      ctrl.reorderTile('3', '1');
      expect(ctrl.tiles.map((t) => t.id).toList(), ['3', '1', '2']);

      ctrl.setTileScale(5.0);
      expect(ctrl.tileScale, 1.6);
      ctrl.setTileScale(0.1);
      expect(ctrl.tileScale, 0.65);

      ctrl.setSpeakerHeroRatio(0.95);
      expect(ctrl.speakerHeroRatio, 0.85);
    });

    test('computes adaptive stream quality tiers accurately', () {
      expect(
        GroupCallLayoutController.recommendedQuality(
          isVisible: false,
          isMaximized: false,
          isScreenShare: false,
          tileWidthPx: 400,
        ),
        StreamQualityTier.off,
      );
      expect(
        GroupCallLayoutController.recommendedQuality(
          isVisible: true,
          isMaximized: false,
          isScreenShare: true,
          tileWidthPx: 200,
        ),
        StreamQualityTier.high,
      );
      expect(
        GroupCallLayoutController.recommendedQuality(
          isVisible: true,
          isMaximized: false,
          isScreenShare: false,
          tileWidthPx: 320,
        ),
        StreamQualityTier.medium,
      );
      expect(
        GroupCallLayoutController.recommendedQuality(
          isVisible: true,
          isMaximized: false,
          isScreenShare: false,
          tileWidthPx: 180,
        ),
        StreamQualityTier.low,
      );
    });
  });

  testWidgets('GroupCallStage switches layouts, pins, and maximizes on double-tap', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = GroupCallLayoutController(
      initialTiles: buildPreviewTiles('Kurosh', const ['Alice', 'Bob']),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: BriskTheme.build(Brightness.dark, BriskAccent.azure),
        home: GroupCallStage(
          roomName: 'Team Room',
          discovery: const MatrixRtcDiscovery(
            supported: false,
            source: 'none',
            detail: 'No MatrixRTC yet',
          ),
          layoutController: ctrl,
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Team Room · Group Call'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);

    await tester.tap(find.text('Speaker'));
    await tester.pumpAndSettle();
    expect(ctrl.layoutMode, CallLayoutMode.speaker);

    await tester.tap(find.text('Alice'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(ctrl.maximizedTileId, isNotNull);
    expect(find.text('Restore'), findsOneWidget);

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(ctrl.maximizedTileId, isNull);
  });
}
