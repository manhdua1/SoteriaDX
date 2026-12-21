import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soteria_dx/ui/chart_row.dart';

Future<void> expectFullExplorerList(WidgetTester tester) async {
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

  expect(seen, {
    const ValueKey('floor'),
    const ValueKey('ceiling'),
    const ValueKey('below'),
    const ValueKey('above'),
    const ValueKey('single-tag'),
    const ValueKey('sibling'),
  });
  position.jumpTo(start);
  await tester.pump();
}