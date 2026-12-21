import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soteria_dx/ui/chart_row.dart';

Future<void> expectFullExplorerList(
  WidgetTester tester, {
  bool allDifficulties = false,
}) => expectExplorerCharts(tester, {
  'floor', 'ceiling', 'below', 'above', 'single-tag', 'sibling', 'expert',
  if (allDifficulties) ...['advanced', 'basic'],
});

Future<void> expectExplorerCharts(WidgetTester tester, Set<String> ids) async {
  final list = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
  final position = list.controller!.position;
  final start = position.pixels;
  final seen = <Key?>{};

  // Sweep overlapping viewports so lazy rows count only once, even off screen.
  while (true) {
    seen.addAll(
      tester.widgetList<ChartRow>(find.byType(ChartRow).hitTestable())
          .map((row) => row.key),
    );
    if (position.extentAfter == 0) break;
    final previous = position.pixels;
    position.jumpTo(math.min(
      previous + position.viewportDimension / 2,
      position.maxScrollExtent,
    ));
    await tester.pump();
    expect(position.pixels, greaterThan(previous));
  }

  expect(seen, {for (final id in ids) ValueKey(id)});
  position.jumpTo(start);
  await tester.pump();
}