import 'dart:io';

import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart'
    as pili_refresh;
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart' hide RefreshIndicator;

Widget _buildGridHarness({
  required double width,
  required double height,
  required ScrollController controller,
  required int itemCount,
  bool offstage = false,
  GlobalKey<pili_refresh.RefreshIndicatorState>? refreshKey,
  Future<void> Function()? onRefresh,
  bool includeNestedHorizontalList = false,
}) {
  return MaterialApp(
    home: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        height: height,
        child: Offstage(
          offstage: offstage,
          child: pili_refresh.refreshIndicator(
            key: refreshKey,
            onRefresh: onRefresh ?? () async {},
            child: CustomScrollView(
              controller: controller,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (includeNestedHorizontalList)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 40,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: 10,
                        itemBuilder: (_, index) => SizedBox(
                          width: 100,
                          child: Text('tab $index'),
                        ),
                      ),
                    ),
                  ),
                SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithExtentAndRatio(
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    maxCrossAxisExtent: 240,
                    childAspectRatio: 16 / 10,
                    mainAxisExtent: 90,
                  ),
                  itemCount: itemCount,
                  itemBuilder: (_, index) => ColoredBox(
                    color: Colors.blue,
                    child: Text('item $index'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus_scroll_test_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'restores portrait scroll position after landscape clamping on long grid',
    (WidgetTester tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
        ),
      );

      final double portraitMax = controller.position.maxScrollExtent;
      final double targetOffset = portraitMax - 120;
      controller.jumpTo(targetOffset);
      await tester.pump();
      expect(controller.offset, closeTo(targetOffset, 0.01));

      // Simulate offstage background relayout in landscape fullscreen (4 cols).
      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 40,
          offstage: true,
        ),
      );
      expect(controller.position.maxScrollExtent, lessThan(targetOffset));
      expect(
        controller.offset,
        closeTo(controller.position.maxScrollExtent, 0.01),
      );

      // Return to portrait.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
          offstage: false,
        ),
      );
      expect(controller.offset, closeTo(targetOffset, 0.01));
    },
  );

  testWidgets(
    'restores portrait scroll position even when landscape clamps to zero',
    (WidgetTester tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 8,
        ),
      );

      final double targetOffset = controller.position.maxScrollExtent;
      expect(targetOffset, greaterThan(100));
      controller.jumpTo(targetOffset);
      await tester.pump();

      // 8 items fit in 2 landscape rows -> maxScrollExtent drops to 0.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 840,
          height: 520,
          controller: controller,
          itemCount: 8,
          offstage: true,
        ),
      );
      expect(controller.position.maxScrollExtent, 0.0);
      expect(controller.offset, 0.0);

      // Return to portrait -> restores original offset instead of staying at 0.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 8,
          offstage: false,
        ),
      );
      expect(controller.offset, closeTo(targetOffset, 0.01));
    },
  );

  testWidgets(
    'ignores load-more expansion in landscape and restores on portrait return',
    (WidgetTester tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 16,
        ),
      );

      final double targetOffset = controller.position.maxScrollExtent - 40;
      controller.jumpTo(targetOffset);
      await tester.pump();

      // Clamped in landscape.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 16,
          offstage: true,
        ),
      );
      final double landscapeOffset = controller.offset;
      expect(landscapeOffset, lessThan(targetOffset));

      // More items load while still in landscape: keep landscape position.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 36,
          offstage: true,
        ),
      );
      expect(controller.offset, closeTo(landscapeOffset, 0.01));

      // Returning to portrait restores the saved portrait offset.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 36,
          offstage: false,
        ),
      );
      expect(controller.offset, closeTo(targetOffset, 0.01));
    },
  );

  testWidgets(
    'clears saved anchor on user drag or programmatic jumpToTop',
    (WidgetTester tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
        ),
      );

      final double targetOffset = controller.position.maxScrollExtent - 100;
      controller.jumpTo(targetOffset);
      await tester.pump();

      // Rotate to landscape (clamped).
      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 40,
        ),
      );
      expect(controller.offset, lessThan(targetOffset));

      // User drags in landscape -> saved anchor must be cleared.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 120));
      await tester.pumpAndSettle();
      final double userScrolledOffset = controller.offset;

      // Rotate back to portrait -> should NOT jump back to old targetOffset.
      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
        ),
      );
      expect(controller.offset, closeTo(userScrolledOffset, 0.01));
    },
  );

  testWidgets(
    'clears saved anchor on RefreshIndicator.show and ignores nested horizontal list',
    (WidgetTester tester) async {
      final controller = ScrollController();
      final refreshKey = GlobalKey<pili_refresh.RefreshIndicatorState>();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
          refreshKey: refreshKey,
          includeNestedHorizontalList: true,
        ),
      );

      final double targetOffset = controller.position.maxScrollExtent - 100;
      controller.jumpTo(targetOffset);
      await tester.pump();

      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 40,
          refreshKey: refreshKey,
          includeNestedHorizontalList: true,
        ),
      );
      final double clampedOffset = controller.offset;

      // Trigger programmatic refresh -> clears saved anchor.
      final future = refreshKey.currentState!.show();
      await tester.pumpAndSettle();
      await future;

      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
          refreshKey: refreshKey,
          includeNestedHorizontalList: true,
        ),
      );
      expect(controller.offset, closeTo(clampedOffset, 0.01));

      // Verify nested horizontal list does not corrupt a subsequent portrait->landscape->portrait restore.
      controller.jumpTo(targetOffset);
      await tester.pump();
      await tester.pumpWidget(
        _buildGridHarness(
          width: 800,
          height: 340,
          controller: controller,
          itemCount: 40,
          refreshKey: refreshKey,
          includeNestedHorizontalList: true,
        ),
      );
      await tester.pumpWidget(
        _buildGridHarness(
          width: 390,
          height: 700,
          controller: controller,
          itemCount: 40,
          refreshKey: refreshKey,
          includeNestedHorizontalList: true,
        ),
      );
      expect(controller.offset, closeTo(targetOffset, 0.01));
    },
  );
}
