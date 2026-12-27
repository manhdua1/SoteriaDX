import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/repositories/preview_repository.dart';
import '../domain/models/catalog.dart';
import 'preview_board.dart';
import 'preview_metrics.dart';
import 'preview_skin.dart';
import 'style.dart';

typedef PreviewLoader = Future<PreviewResult> Function(String chartId);

bool supportsPreview(CatalogChart chart) => const {
  ChartDifficulty.expert,
  ChartDifficulty.master,
  ChartDifficulty.remaster,
}.contains(chart.difficulty);

Future<PreviewResult> _load(String id) async {
  final repository = await PreviewRepository.open();
  try {
    return await repository.load(id);
  } finally {
    await repository.close();
  }
}

class ChartPreview extends StatefulWidget {
  const ChartPreview(this.chart, {super.key, this.loader});

  final CatalogChart chart;
  final PreviewLoader? loader;

  @override
  State<ChartPreview> createState() => _ChartPreviewState();
}

class _ChartPreviewState extends State<ChartPreview> {
  late Future<PreviewResult> request = fetch();

  Future<PreviewResult> fetch() async =>
      (widget.loader ?? _load)(widget.chart.chartId);

  @override
  void didUpdateWidget(ChartPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chart.chartId != widget.chart.chartId &&
        supportsPreview(widget.chart)) {
      request = fetch();
    }
  }

  void retry() {
    final next = fetch();
    setState(() {
      request = next;
    });
  }

  Widget message(String text, {bool retryable = false, bool loading = false}) =>
      Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              if (loading)
                const CircularProgressIndicator(color: mint)
              else
                const Icon(Icons.info_outline, color: quiet, size: 32),
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(text, textAlign: TextAlign.center),
              ),
              if (retryable)
                TextButton.icon(
                  onPressed: retry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Chart preview', overflow: TextOverflow.ellipsis),
    ),
    body: SafeArea(
      child: !supportsPreview(widget.chart)
          ? message(
              'Preview is available for Expert, Master and Re:MASTER charts only.',
            )
          : FutureBuilder<PreviewResult>(
              future: request,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return message('Loading preview...', loading: true);
                }
                final result = snapshot.data;
                if (result is PreviewReady) {
                  if (result.timeline.notes.isEmpty) {
                    return message('This chart has no playable notes.');
                  }
                  return _Player(
                    widget.chart,
                    result,
                    retry,
                    key: ObjectKey(result),
                  );
                }
                final kind = result is PreviewFailure
                    ? result.kind
                    : PreviewFailureKind.unavailable;
                return message(switch (kind) {
                  PreviewFailureKind.invalidChart =>
                    'This chart format is not supported.',
                  PreviewFailureKind.absent =>
                    'No preview is available for this chart yet.',
                  PreviewFailureKind.timeout =>
                    'The preview took too long to load.',
                  PreviewFailureKind.unavailable =>
                    'Could not load the preview. Check your connection.',
                }, retryable: true);
              },
            ),
    ),
  );
}

class _Player extends StatefulWidget {
  const _Player(this.chart, this.ready, this.retry, {super.key});

  final CatalogChart chart;
  final PreviewReady ready;
  final VoidCallback retry;

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  PreviewTimeline get timeline => widget.ready.timeline;
  late final metrics = PreviewMetrics(timeline);
  late final start = metrics.startUs;
  late final time = ValueNotifier<int>(start);
  late final ticker = createTicker(tick);
  late int anchor;
  double rate = 1;
  double tapSpeed = 6;
  double touchSpeed = 6;
  double appearance = 1;
  bool resumeAfterScrub = false;
  PreviewSkin? skin;

  Future<void> _loadSkin() async {
    try {
      final loaded = await PreviewSkin.load();
      if (!mounted) {
        loaded.dispose();
        return;
      }
      setState(() => skin = loaded);
    } catch (error) {
      debugPrint('Using vector preview fallback: $error');
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSkin();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      resumeAfterScrub = false;
      if (ticker.isActive) pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    skin?.dispose();
    ticker.dispose();
    time.dispose();
    super.dispose();
  }

  // Ticker elapsed is monotonic. Rebase after jumps or rate changes instead
  // of accumulating rounded frame deltas or counting background time.
  void tick(Duration elapsed) {
    time.value = math.min(
      timeline.endUs,
      anchor + (elapsed.inMicroseconds * rate).round(),
    );
    if (time.value == timeline.endUs) pause();
  }

  void pause() {
    ticker.stop();
    setState(() {});
  }

  void play() {
    if (time.value == timeline.endUs) time.value = start;
    anchor = time.value;
    ticker.start();
    setState(() {});
  }

  void seek(int target) {
    time.value = target.clamp(start, timeline.endUs);
    if (ticker.isActive) {
      pause();
      if (time.value < timeline.endUs) play();
    }
  }

  String stamp(int us) {
    final seconds = us < 0 ? (-us + 999999) ~/ 1000000 : us ~/ 1000000;
    return '${us < 0 ? '-' : ''}${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget speed(String name, double value, ValueChanged<double> change) =>
      PopupMenuButton<double>(
        tooltip: name,
        initialValue: value,
        onSelected: change,
        itemBuilder: (_) => [
          for (final v in const [.25, .5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
            CheckedPopupMenuItem(
              value: v,
              checked: v == value,
              child: Text('${v}x'),
            ),
        ],
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$value\u00d7', style: label.copyWith(color: mint)),
                const Icon(Icons.expand_more, color: mint, size: 16),
              ],
            ),
          ),
        ),
      );

  Widget tuning({
    required String id,
    required String labelText,
    required String action,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> change,
    String suffix = '',
  }) {
    const step = .25;
    String format(double v) => '${v.toStringAsFixed(2)}$suffix';
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(labelText, style: label),
          ),
        ),
        SizedBox(
          width: 50,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              format(value),
              style: label.copyWith(
                color: mint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('$id-minus'),
          tooltip: 'Decrease $action',
          onPressed: value > min ? () => change(value - step) : null,
          icon: const Icon(Icons.remove, size: 18),
        ),
        Expanded(
          child: Semantics(
            label: suffix.isEmpty
                ? '$labelText note speed'
                : 'Appearance duration multiplier',
            child: Slider(
              key: ValueKey(id),
              min: min,
              max: max,
              divisions: ((max - min) / step).round(),
              value: value,
              activeColor: mint,
              inactiveColor: line,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              semanticFormatterCallback: format,
              onChanged: change,
            ),
          ),
        ),
        IconButton(
          key: ValueKey('$id-plus'),
          tooltip: 'Increase $action',
          onPressed: value < max ? () => change(value + step) : null,
          icon: const Icon(Icons.add, size: 18),
        ),
      ],
    );
  }

  Widget noteSpeed(String name, double value, ValueChanged<double> change) =>
      tuning(
        id: 'preview-${name.toLowerCase()}-speed',
        labelText: name,
        action: '$name speed',
        value: value,
        min: 1,
        max: 10,
        change: change,
      );

  Widget _stats(int us) {
    final bpm = metrics.bpmAt(us);
    final tempo = bpm?.toStringAsFixed(bpm % 1 == 0 ? 0 : 1) ?? '--';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 14,
        children: [
          for (final stat in [
            'BPM $tempo',
            'All ${metrics.allAt(us)}/${metrics.total}',
            'BREAK ${metrics.breaksAt(us)}/${metrics.breakTotal}',
          ])
            Text(stat, style: label.copyWith(color: quiet)),
        ],
      ),
    );
  }

  Widget controls() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ValueListenableBuilder<int>(
        valueListenable: time,
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('preview-density'),
            painter: _Density(metrics),
          ),
        ),
        builder: (_, us, density) => Column(
          children: [
            _stats(us),
            SizedBox(
              height: 60,
              child: Stack(
                children: [
                  Positioned(
                    left: 16,
                    right: 16,
                    top: 6,
                    bottom: 24,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        density!,
                        Align(
                          alignment: Alignment(
                            2 * (us - start) / (timeline.endUs - start) - 1,
                            0,
                          ),
                          child: const SizedBox(
                            width: 1.5,
                            height: double.infinity,
                            child: ColoredBox(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 48,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Slider(
                        key: const ValueKey('preview-seek'),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        min: start.toDouble(),
                        max: timeline.endUs.toDouble(),
                        value: us.toDouble(),
                        activeColor: mint,
                        inactiveColor: line,
                        semanticFormatterCallback: (v) => stamp(v.round()),
                        onChangeStart: (_) {
                          resumeAfterScrub = ticker.isActive;
                          if (resumeAfterScrub) pause();
                        },
                        onChanged: (v) => seek(v.round()),
                        onChangeEnd: (_) {
                          if (resumeAfterScrub && time.value < timeline.endUs) {
                            play();
                          }
                          resumeAfterScrub = false;
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text(
                      '${stamp(us)}  /  ${stamp(timeline.endUs)}',
                      style: const TextStyle(
                        color: quiet,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const Text('Playback', style: label),
                speed(
                  'Playback',
                  rate,
                  (v) => setState(() {
                    rate = v;
                    seek(time.value);
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Restart',
            onPressed: () => seek(start),
            icon: const Icon(Icons.restart_alt),
          ),
          IconButton(
            tooltip: 'Back 5 seconds',
            onPressed: () => seek(time.value - 5000000),
            icon: const Icon(Icons.replay_5),
          ),
          IconButton(
            tooltip: 'Back 0.1 seconds',
            onPressed: () => seek(time.value - 100000),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton.filled(
            tooltip: ticker.isActive ? 'Pause' : 'Play',
            style: IconButton.styleFrom(
              backgroundColor: mint,
              foregroundColor: Colors.black,
              minimumSize: const Size.square(48),
            ),
            onPressed: ticker.isActive ? pause : play,
            icon: Icon(
              ticker.isActive ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 30,
            ),
          ),
          IconButton(
            tooltip: 'Forward 0.1 seconds',
            onPressed: () => seek(time.value + 100000),
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: 'Forward 5 seconds',
            onPressed: () => seek(time.value + 5000000),
            icon: const Icon(Icons.forward_5),
          ),
        ],
      ),
      const Divider(color: line, height: 9),
      noteSpeed('TAP', tapSpeed, (v) => setState(() => tapSpeed = v)),
      noteSpeed('TOUCH', touchSpeed, (v) => setState(() => touchSpeed = v)),
      tuning(
        id: 'preview-appearance-lead',
        labelText: 'Appear',
        action: 'appearance lead',
        value: appearance,
        min: previewMinAppearance,
        max: previewMaxAppearance,
        change: (v) => setState(() => appearance = v),
        suffix: '\u00d7',
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final chart = widget.chart;
      final split = box.maxWidth >= 600 && box.maxWidth > box.maxHeight;
      final width = math.min(box.maxWidth, split ? 1120.0 : 640.0);
      final side = split ? math.min(width - 312, box.maxHeight) : width;
      final board = Semantics(
        label: 'Silent circular chart animation',
        image: true,
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('preview-board'),
            size: Size.square(side.clamp(0.0, 640.0)),
            painter: PreviewBoard(
              metrics,
              time,
              tapSpeed,
              touchSpeed,
              appearance: appearance,
              skin: skin,
            ),
          ),
        ),
      );
      final content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            chart.title,
            style: heading,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            children: [
              Text(
                '${chart.difficulty.title} ${chart.level}',
                style: label.copyWith(color: chart.difficulty.ink),
              ),
              Text(
                '${chart.type.title}  /  Silent',
                style: label.copyWith(color: quiet),
              ),
            ],
          ),
          if (widget.ready.staleBecause != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Cached preview may be outdated.'),
                TextButton(onPressed: widget.retry, child: const Text('Retry')),
              ],
            ),
          if (!split) ...[const SizedBox(height: 8), board],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: controls(),
          ),
        ],
      );
      final scroll = SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: content,
      );
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: split ? 1120 : 640),
          child: split
              ? Row(
                  children: [
                    board,
                    Expanded(child: scroll),
                  ],
                )
              : scroll,
        ),
      );
    },
  );
}

class _Density extends CustomPainter {
  const _Density(this.metrics);
  final PreviewMetrics metrics;

  @override
  void paint(Canvas canvas, Size size) {
    if (metrics.peak == 0) return;
    final width = size.width / metrics.bins.length;
    final unit = size.height / metrics.peak;
    final paint = Paint();
    for (final (index, bin) in metrics.bins.indexed) {
      var y = size.height;
      for (final kind in DensityKind.values) {
        final height = bin[kind.index] * unit;
        if (height == 0) continue;
        y -= height;
        paint.color = switch (kind) {
          DensityKind.tap => const Color(0xffff409a),
          DensityKind.hold => const Color(0xffffd529),
          DensityKind.touch => mint,
          DensityKind.slide => const Color(0xff76d8ff),
          DensityKind.breakNote => const Color(0xffff7626),
        };
        canvas.drawRect(
          Rect.fromLTWH(index * width, y, width * .85, height),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Density oldDelegate) => oldDelegate.metrics != metrics;
}
