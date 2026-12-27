import 'dart:async';
import 'dart:math' show pi;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soteria_dx/data/repositories/preview_repository.dart';
import 'package:soteria_dx/domain/models/catalog.dart';
import 'package:soteria_dx/engine/preview/simai_compiler.dart';
import 'package:soteria_dx/ui/chart_details.dart';
import 'package:soteria_dx/ui/chart_preview.dart';
import 'package:soteria_dx/ui/preview_board.dart';
import 'package:soteria_dx/ui/preview_metrics.dart';
import 'package:soteria_dx/ui/preview_skin.dart';
import 'package:soteria_dx/ui/preview_tracks.dart';

void main() {
  group('Simai slide geometry', () {
    PreviewPathLeg leg(String text) {
      final timeline = compileSimai(
        '(120){4}$text[4:1],E',
        initialBpm: 120,
        offsetMs: 0,
      );
      return (timeline.notes.single as PreviewSlide)
          .branches.single.sections.single.legs.single;
    }

    test('7s3 bends down then up, 7z3 mirrors across the 7-3 axis', () {
      for (final (text, sign) in [('7s3', 1), ('7z3', -1)]) {
        final track = previewTracks(leg(text)).single;
        final first = track.getTangentForOffset(track.length * .36)!.position;
        final last = track.getTangentForOffset(track.length * .64)!.position;
        expect(first.dy * sign, greaterThan(34));
        expect(first.dx * sign, lessThan(-12));
        expect((first + last).distance, lessThan(.1));
      }
    });

    test('outer arcs stay on the judgment line including a full turn', () {
      for (final text in ['1>1', '5<7', '8^2']) {
        final track = previewTracks(leg(text)).single;
        final mid = track.getTangentForOffset(track.length / 2)!;
        expect(mid.position.distance, closeTo(100, .5), reason: text);
        if (text == '1>1') expect(track.length, closeTo(628, 2));
      }
    });

    test('central loops use tangent exits and mirror the full turn', () {
      final full = previewTracks(leg('1q4')).single;
      final mirror = previewTracks(leg('1p6')).single;
      expect(full.length, closeTo(425, 2));
      expect(mirror.length, closeTo(full.length, .1));
      final back = previewTracks(leg('1p1')).single;
      final start = back.getTangentForOffset(0)!;
      final end = back.getTangentForOffset(back.length)!;
      expect((start.position - end.position).distance, lessThan(.01));
      expect((start.vector + end.vector).distance, greaterThan(.7));
    });

    test('side loops preserve extra turns after rotation and reflection', () {
      double turns(String text) {
        final track = previewTracks(leg(text)).single;
        var previous = track.getTangentForOffset(0)!.vector.direction;
        var rotation = 0.0;
        for (var i = 1; i <= 100; i++) {
          final sample = track.getTangentForOffset(track.length * i / 100)!;
          final angle = sample.vector.direction;
          rotation += (angle - previous + pi) % (2 * pi) - pi;
          previous = angle;
        }
        return rotation / (2 * pi);
      }

      for (final text in ['1pp4', '1pp5', '8pp3']) {
        expect(turns(text), lessThan(-1), reason: text);
      }
      expect(turns('1qq6'), closeTo(-turns('1pp4'), .01));
      expect(turns('1qq5'), closeTo(-turns('1pp5'), .01));
      expect(turns('1pp6'), inExclusiveRange(-1, 0));
    });
  });

  testWidgets('Classic HOLD keeps its base size as the tail extends', (tester) async {
    final skin = (await tester.runAsync(PreviewSkin.load))!;
    addTearDown(skin.dispose);
    for (final suffix in ['', '_each', '_break']) {
      for (final length in [0.0, 42.0]) {
        final canvas = TestRecordingCanvas();
        skin.hold(canvas, suffix, length, true);
        final scale = _calls(canvas, #scale).first.first as double;
        final layers = _calls(canvas, #drawImageNine);
        expect(layers, hasLength(2));
        for (final layer in layers) {
          final bounds = layer[2] as Rect;
          expect(bounds.width * scale, closeTo(100 * 1.22 / 4.8, .001));
          expect(bounds.height * scale - length, closeTo(100 * 1.42 / 4.8, .001));
          expect(bounds.center.dy * scale, closeTo(length / 2, .001));
        }
      }
    }
  });

  testWidgets('bundled skin paints mixed notes and advancing fan slides', (tester) async {
    final skin = (await tester.runAsync(PreviewSkin.load))!;
    addTearDown(skin.dispose);
    final timeline = compileSimai(
      '(120){4}1x-4[4:2]*w5[4:2],3bh[4:2]/C1h[4:2],6x/8b,A1,E',
      initialBpm: 120,
      offsetMs: 0,
    );
    final time = ValueNotifier(-120000);
    addTearDown(time.dispose);
    final board = PreviewBoard(PreviewMetrics(timeline), time, 6, 6, skin: skin);
    expect(_calls(_paint(board), #drawImageRect).length, greaterThan(3));
    time.value = 800000;
    final active = _paint(board);
    expect(_calls(active, #drawImageNine), isNotEmpty);
    expect(_calls(active, #drawImageRect).length, greaterThan(10));
    time.value = 1600000;
    expect(_calls(_paint(board), #drawImageNine), isEmpty);
  });

  testWidgets('a paired TAP does not turn a single slide rail yellow', (tester) async {
    final skin = (await tester.runAsync(PreviewSkin.load))!;
    addTearDown(skin.dispose);
    final time = ValueNotifier(200000);
    addTearDown(time.dispose);
    for (final (notes, sprite) in [
      ('3/7s3[6:1]', 'slide'),
      ('3-7[6:1]/7s3[6:1]', 'slide_each'),
      ('7s3[6:1]*-4[6:1]', 'slide_each'),
      ('3/7s3[6:1]b', 'slide_break'),
    ]) {
      final timeline = compileSimai(
        '(73.5){12}$notes,E',
        initialBpm: 73.5,
        offsetMs: 0,
      );
      final board = PreviewBoard(PreviewMetrics(timeline), time, 6, 6, skin: skin);
      final expected = TestRecordingCanvas();
      skin.draw(expected, sprite);
      final image = _calls(expected, #drawImageRect).single.first;
      final rendered = _calls(_paint(board), #drawImageRect);
      expect(rendered.first.first, same(image), reason: notes);
    }
  });

  test('TAP and TOUCH paint separate growth and travel phases', () {
    for (final touch in [false, true]) {
      final timeline = compileSimai(
        '(120){4}${touch ? 'B1' : '1'},E',
        initialBpm: 120,
        offsetMs: 0,
      );
      final metrics = PreviewMetrics(timeline);
      final hit = timeline.notes.single.hitUs;
      final time = ValueNotifier(hit);
      addTearDown(time.dispose);
      for (final (speed, travel, growth) in [
        (6.0, 349904, 369341),
        (7.5, 288947, 304997),
        (10.0, 224095, 236543),
      ]) {
        final board = PreviewBoard(
          metrics,
          time,
          touch ? 1 : speed,
          touch ? speed : 1,
        );
        expect(touch ? board.touchApproachUs : board.approachUs, travel);
        expect(touch ? board.touchScaleUs : board.scaleUs, growth);

        TestRecordingCanvas paintAt(int untilHit) {
          time.value = hit - untilHit;
          return _paint(board);
        }

        expect(_calls(paintAt(travel + growth), #scale), hasLength(1));
        for (final (untilHit, scale, radial, gap) in [
          (travel + growth ~/ 2, .5, 25.52, 16.0),
          (travel, 1.0, 25.52, 16.0),
          (travel ~/ 2, 1.0, 62.76, 10.0),
          (0, 1.0, 100.0, 4.0),
        ]) {
          final canvas = paintAt(untilHit);
          final noteScale = _calls(canvas, #scale).skip(1).single.first;
          expect(noteScale, closeTo(scale, .00001));
          final translation = _calls(canvas, #translate).skip(1).single;
          final center = Offset(
            translation[0] as double,
            translation[1] as double,
          );
          expect(center.distance, closeTo(touch ? 49 : radial, .01));
          if (touch) {
            final petal = _calls(canvas, #drawPath).first.first as Path;
            expect(petal.getBounds().left, closeTo(gap, .0001));
          }
        }
      }
    }
  });

  test('slide cursor and trimmed rail follow unequal leg lengths', () {
    final timeline = compileSimai(
      '(120){4}1-2-6[4:4],E',
      initialBpm: 120,
      offsetMs: 0,
    );
    final slide = timeline.notes.single as PreviewSlide;
    final section = slide.branches.single.sections.single;
    final [first, last] = section.legs;
    Offset point(PreviewPosition position) {
      final (x: x, y: y) = position.point;
      return Offset(x, y) * 100;
    }

    final a = point(first.from), b = point(first.to), c = point(last.to);
    final short = (b - a).distance, long = (c - b).distance;
    expect(short, lessThan(long));
    final time = ValueNotifier(0);
    addTearDown(time.dispose);
    final board = PreviewBoard(PreviewMetrics(timeline), time, 6, 6);

    for (final progress in [.25, .5]) {
        time.value =
          section.travelFromUs +
          ((section.endUs - section.travelFromUs) * progress).round();
      final distance = (short + long) * progress;
      final expected = distance < short
          ? Offset.lerp(a, b, distance / short)!
          : Offset.lerp(b, c, (distance - short) / long)!;
      final paths = _calls(_paint(board), #drawPath).toList();
      final fill = paths.singleWhere(
        (args) => (args[1] as Paint).style == PaintingStyle.fill,
      );
      final star = fill.first as Path;
      final tip = star.computeMetrics().single.getTangentForOffset(0)!.position;
      expect((tip - const Offset(0, -9) - expected).distance, lessThan(.01));

      final rails = paths.where((args) {
        final paint = args[1] as Paint;
        return paint.strokeWidth == 5 && paint.color.a < 1;
      });
      expect(rails, hasLength(distance < short ? 2 : 1));
      final rail = rails.last.first as Path;
      final railStart = rail.computeMetrics().single.getTangentForOffset(0)!;
      expect((railStart.position - expected).distance, lessThan(.01));
    }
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
      expect(start, -3109713);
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

  testWidgets('appearance and speed extremes keep seek coordinates fixed', (
    tester,
  ) async {
    final ready = PreviewReady(
      compileSimai('(120){1}1/B1,,,2,E', initialBpm: 120, offsetMs: -250),
    );
    await tester.pumpWidget(
      MaterialApp(home: ChartPreview(_chart, loader: (_) async => ready)),
    );
    await tester.pumpAndSettle();

    const preRoll = 3109713;
    final start = _board(tester).time.value;
    expect(start, ready.timeline.notes.first.hitUs - preRoll);
    final seek = find.byKey(const ValueKey('preview-seek'));
    final plot = find.byKey(const ValueKey('preview-density'));
    final initialSeek = tester.widget<Slider>(seek);
    final initialBins = _board(tester).metrics.bins;
    expect(initialSeek.min, start);
    expect(initialSeek.max, ready.timeline.endUs);

    Future<int> seekAt(double fraction) async {
      await tester.ensureVisible(seek);
      await tester.pump();
      final track = tester.getRect(plot);
      await tester.tapAt(
        Offset(track.left + track.width * fraction, tester.getCenter(seek).dy),
      );
      await tester.pump();
      return _board(tester).time.value;
    }

    Future<void> tune(String id, {required bool max}) async {
      final slider = find.byKey(ValueKey('preview-$id'));
      await tester.ensureVisible(slider);
      await tester.pump();
      final rect = tester.getRect(slider);
      await tester.tapAt(
        Offset(max ? rect.right - 9 : rect.left + 9, rect.center.dy),
      );
      await tester.pump();
    }

    final scrubbed = await seekAt(.4);
    expect(scrubbed, inExclusiveRange(start, ready.timeline.endUs));
    await tune('tap-speed', max: false);
    await tune('touch-speed', max: true);
    await tune('appearance-lead', max: false);
    var board = _board(tester);
    expect((board.tapSpeed, board.touchSpeed, board.appearance), (1, 10, .25));
    expect((board.approachUs, board.touchApproachUs), (1203765, 224095));
    expect(
      (board.scaleUs, board.touchScaleUs, board.lookAheadUs),
      (317658, 59136, 1521423),
    );
    expect(board.time.value, scrubbed);

    await tune('tap-speed', max: true);
    await tune('touch-speed', max: false);
    await tune('appearance-lead', max: true);
    board = _board(tester);
    expect((board.tapSpeed, board.touchSpeed, board.appearance), (10, 1, 1.5));
    expect((board.approachUs, board.touchApproachUs), (224095, 1203765));
    expect(
      (board.scaleUs, board.touchScaleUs, board.lookAheadUs),
      (354815, 1905948, preRoll),
    );
    expect(board.time.value, scrubbed);
    expect(board.metrics.bins, initialBins);
    final changedSeek = tester.widget<Slider>(seek);
    expect(
      (changedSeek.min, changedSeek.max),
      (initialSeek.min, initialSeek.max),
    );
    expect(await seekAt(.4), scrubbed);
    await _tapControl(tester, 'Forward 5 seconds');
    await _tapControl(tester, 'Forward 5 seconds');
    expect(board.time.value, ready.timeline.endUs);
    await _tapControl(tester, 'Restart');
    expect(board.time.value, start);
    await _tapControl(tester, 'Back 0.1 seconds');
    expect(board.time.value, start);
    expect(tester.takeException(), isNull);
  });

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

TestRecordingCanvas _paint(PreviewBoard board) {
  final canvas = TestRecordingCanvas();
  board.paint(canvas, const Size.square(200));
  return canvas;
}

Iterable<List<Object?>> _calls(TestRecordingCanvas canvas, Symbol method) =>
  canvas.invocations
    .map((call) => call.invocation)
    .where((call) => call.memberName == method)
    .map((call) => call.positionalArguments);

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
