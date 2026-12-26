import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soteria_dx/data/repositories/preview_repository.dart';
import 'package:soteria_dx/domain/models/catalog.dart';
import 'package:soteria_dx/engine/preview/simai_compiler.dart';
import 'package:soteria_dx/ui/chart_details.dart';
import 'package:soteria_dx/ui/chart_preview.dart';
import 'package:soteria_dx/ui/preview_board.dart';
import 'package:soteria_dx/ui/preview_metrics.dart';

void main() {
  test('community speed anchors separate radial travel from scale-in', () {
    for (final (speed, radialMs) in [(6.0, 350), (7.5, 289), (10.0, 224)]) {
      final travel = previewTravelUs(speed);
      expect(travel / 1000, closeTo(radialMs, 1));
      expect(
        previewRadius(travel + previewScaleUs, travel),
        closeTo(.255, .001),
      );
      expect(previewRadius(travel, travel), closeTo(.255, .001));
      expect(previewRadius(travel ~/ 2, travel), closeTo(.628, .001));
      expect(previewRadius(0, travel), 1);
    }
    expect(previewScaleUs, 90000);
  });

  testWidgets('details opens preview on demand and retries failures', (
    tester,
  ) async {
    final failures = {
      PreviewFailureKind.timeout: 'The preview took too long to load.',
      PreviewFailureKind.unavailable:
          'Could not load the preview. Check your connection.',
      PreviewFailureKind.absent: 'No preview is available for this chart yet.',
      PreviewFailureKind.invalidChart: 'This chart format is not supported.',
    };
    final requests = <Completer<PreviewResult>>[];
    await _showDetails(tester, (id) {
      expect(id, _chart.chartId);
      final request = Completer<PreviewResult>();
      requests.add(request);
      return request.future;
    });
    expect(requests, isEmpty);

    await tester.tap(find.text('Chart preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(ChartPreview), findsOneWidget);
    expect(find.text('Loading preview...'), findsOneWidget);

    var count = 1;
    for (final failure in failures.entries) {
      expect(requests, hasLength(count++));
      requests.last.complete(PreviewFailure(failure.key));
      await tester.pumpAndSettle();
      expect(find.text(failure.value), findsOneWidget);
      expect(_boardFinder, findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(find.text('Loading preview...'), findsOneWidget);
    }
    expect(requests, hasLength(count));
    requests.last.complete(_ready(staleBecause: PreviewFailureKind.timeout));
    await tester.pumpAndSettle();
    expect(_boardFinder, findsOneWidget);
    expect(find.text('Cached preview may be outdated.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(requests, hasLength(count + 1));
    expect(find.text('Loading preview...'), findsOneWidget);
    requests.last.complete(_ready());
    await tester.pumpAndSettle();
    expect(_boardFinder, findsOneWidget);
    expect(find.text('Cached preview may be outdated.'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChartDetails), findsOneWidget);
    expect(find.byType(ChartPreview), findsNothing);
    expect(requests, hasLength(count + 1));
  });

  for (final size in [
    const Size(320, 568),
    const Size(640, 320),
    const Size(844, 390),
  ]) {
    testWidgets('preview controls and lifecycle at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      await _showDetails(tester, (id) async => _ready());
      await tester.tap(find.text('Chart preview'));
      await tester.pumpAndSettle();

      final start = _board(tester).time.value;
      expect(start, lessThanOrEqualTo(-1500000));
      expect(-start, greaterThanOrEqualTo(previewTravelUs(1) + previewScaleUs));
      expect(_board(tester).approachUs, previewTravelUs(6));
      expect(_board(tester).touchApproachUs, previewTravelUs(6));
      expect(find.text('6.00'), findsNWidgets(2));
      final boardSize = tester.getSize(_boardFinder);
      expect(boardSize.width, boardSize.height);
      await _selectSpeed(tester, 'Playback', '2.0x');
      expect(_board(tester).approachUs, previewTravelUs(6));
      expect(_board(tester).touchApproachUs, previewTravelUs(6));
      await _tapControl(tester, 'Increase TAP speed');
      expect(_board(tester).approachUs, previewTravelUs(6.25));
      expect(_board(tester).touchApproachUs, previewTravelUs(6));
      await _tapControl(tester, 'Decrease TOUCH speed');
      expect(_board(tester).approachUs, previewTravelUs(6.25));
      expect(_board(tester).touchApproachUs, previewTravelUs(5.75));
      expect(find.text('6.25'), findsOneWidget);
      expect(find.text('5.75'), findsOneWidget);
      expect(_board(tester).time.value, start);

      await _tapControl(tester, 'Play');
      await tester.pump(const Duration(seconds: 1));
      expect(_board(tester).time.value, start + 2000000);
      await _tapControl(tester, 'Pause');
      await tester.pump(const Duration(seconds: 1));
      expect(_board(tester).time.value, start + 2000000);
      await _tapControl(tester, 'Forward 0.1 seconds');
      expect(_board(tester).time.value, start + 2100000);
      await _tapControl(tester, 'Back 0.1 seconds');
      expect(_board(tester).time.value, start + 2000000);
      await _tapControl(tester, 'Forward 5 seconds');
      expect(_board(tester).time.value, start + 7000000);
      await _tapControl(tester, 'Back 5 seconds');
      expect(_board(tester).time.value, start + 2000000);
      await _tapControl(tester, 'Restart');
      expect(_board(tester).time.value, start);

      final slider = find.byKey(const ValueKey('preview-seek'));
      await tester.ensureVisible(slider);
      await tester.pump();
      await tester.tap(slider);
      await tester.pump();
      final seekTime = _board(tester).time.value;
      expect(seekTime, greaterThan(0));
      await _tapControl(tester, 'Play');
      await tester.pump(const Duration(milliseconds: 250));
      final beforeBackground = _board(tester).time.value;
      expect(beforeBackground, seekTime + 500000);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(_board(tester).time.value, beforeBackground);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('seeking updates HUD inputs and the density cursor', (
    tester,
  ) async {
    final ready = PreviewReady(
      compileSimai(
        '(120){4}1/5b,C1/2h[4:2],3-7[4:2],(180)4b/8/C1,6,,,E',
        initialBpm: 120,
        offsetMs: 0,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: ChartPreview(_chart, loader: (_) async => ready)),
    );
    await tester.pumpAndSettle();

    final board = _board(tester);
    final metrics = board.metrics;
    final density = find.byKey(const ValueKey('preview-density'));
    final seek = find.byKey(const ValueKey('preview-seek'));
    await tester.ensureVisible(seek);
    await tester.pump();
    final plot = tester.getRect(density);
    final cursor = find.descendant(
      of: find.ancestor(of: density, matching: find.byType(Stack)).first,
      matching: find.byType(Align),
    );
    double cursorX() => tester
        .getCenter(
          find.descendant(of: cursor, matching: find.byType(ColoredBox)),
        )
        .dx;

    expect(metrics.bpmAt(board.time.value), 120);
    expect(metrics.allAt(board.time.value), 0);
    expect(metrics.breaksAt(board.time.value), 0);
    expect(metrics.total, 10);
    expect(metrics.breakTotal, 2);
    expect(cursorX(), closeTo(plot.left, 1));
    final totals = [
      for (final kind in DensityKind.values)
        metrics.bins.fold(0, (sum, bin) => sum + bin[kind.index]),
    ];
    expect(totals, [4, 1, 2, 1, 2]);

    Future<void> seekTo(int us) async {
      final x =
          plot.left +
          plot.width *
              (us - metrics.startUs) /
              (ready.timeline.endUs - metrics.startUs);
      await tester.tapAt(Offset(x, tester.getCenter(seek).dy));
      await tester.pump();
      expect(board.time.value, closeTo(us, 1000));
      expect(cursorX(), closeTo(x, 1));
    }

    await seekTo(1650000);
    expect(find.text('0:01  /  0:02'), findsOneWidget);
    expect(metrics.bpmAt(board.time.value), 180);
    expect(metrics.allAt(board.time.value), 8);
    expect(metrics.breaksAt(board.time.value), 2);
    await seekTo(750000);
    expect(find.text('0:00  /  0:02'), findsOneWidget);
    expect(metrics.bpmAt(board.time.value), 120);
    expect(metrics.allAt(board.time.value), 4);
    expect(metrics.breaksAt(board.time.value), 1);
    expect(tester.takeException(), isNull);
  });
}

final _chart = CatalogChart(
  chartId: 'test',
  songId: 'demo',
  title: 'Demo',
  artist: 'A',
  type: ChartType.dx,
  difficulty: ChartDifficulty.master,
  level: '13',
  internalLevel: 13,
  version: 'V',
  notes: const NoteCounts(),
  isFavorite: false,
  tags: [],
);

PreviewReady _ready({PreviewFailureKind? staleBecause}) => PreviewReady(
  compileSimai('(120){1}1,,,2,,,3,,,4,E', initialBpm: 120, offsetMs: 0),
  staleBecause: staleBecause,
);

Future<void> _showDetails(WidgetTester tester, PreviewLoader loader) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChartDetails(_chart, previewLoader: loader),
          ),
        ),
      ),
    );

final _boardFinder = find.byKey(const ValueKey('preview-board'));

PreviewBoard _board(WidgetTester tester) =>
    tester.widget<CustomPaint>(_boardFinder).painter! as PreviewBoard;

Future<void> _tapControl(WidgetTester tester, String tooltip) async {
  final control = find.byTooltip(tooltip);
  await tester.ensureVisible(control);
  await tester.pump();
  await tester.tap(control);
  await tester.pump();
}

Future<void> _selectSpeed(
  WidgetTester tester,
  String menu,
  String value,
) async {
  await _tapControl(tester, menu);
  await tester.pumpAndSettle();
  final option = find.ancestor(
    of: find.text(value),
    matching: find.byType(CheckedPopupMenuItem<double>),
  );
  await tester.ensureVisible(option);
  await tester.pumpAndSettle();
  await tester.tap(option);
  await tester.pumpAndSettle();
}
