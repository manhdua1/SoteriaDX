import 'package:material_ui/material_ui.dart';

import '../domain/models/achievement_rating.dart';
import '../domain/models/catalog.dart';
import 'chart_preview.dart';
import 'style.dart';

const _amber = Color(0xffffcd56);
const _rule = Divider(height: 1, thickness: 1, color: line);
const _numbers = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

String _value(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? 'Unknown' : text;
}

class ChartDetails extends StatelessWidget {
  const ChartDetails(this.chart, {super.key, this.previewLoader});

  final CatalogChart chart;
  final PreviewLoader? previewLoader;

  @override
  Widget build(BuildContext context) {
    final bpm = chart.bpm;
    final servers = chart.serverIds;
    final targets = chart.ratingMilestones;
    return LayoutBuilder(builder: (context, box) {
      final em = MediaQuery.textScalerOf(context).scale(14);
      final width = box.maxWidth / em;

      Widget field(String name, Widget value) {
        final caption = Text(name, style: const TextStyle(color: quiet));
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: width < 19
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  caption, const SizedBox(height: 4), value,
                ])
              : Row(children: [
                  SizedBox(width: em * 8.5, child: caption),
                  Expanded(child: value),
                ]),
        );
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (supportsPreview(chart))
          FilledButton.tonalIcon(
            key: ValueKey('preview:${chart.chartId}'),
            icon: const Icon(Icons.play_circle_outline),
            label: const Text('Chart preview'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ChartPreview(chart, loader: previewLoader),
            )),
          ),
        const SizedBox(height: 12),
        _rule,
        field('Genre', Text(_value(chart.category))),
        _rule,
        field('Artist', Text(_value(chart.artist))),
        _rule,
        field('BPM', Text(_value(bpm?.toString().replaceFirst(RegExp(r'\.0$'), '')))),
        _rule,
        field('Chart designer', Text(_value(chart.noteDesigner))),
        _rule,
        field('Chart version', Text(_value(chart.version))),
        _rule,
        field('Regional availability', servers == null
            ? const Text('Unknown')
            : Wrap(spacing: 12, runSpacing: 6, children: [
                for (final id in const ['jp', 'intl', 'usa', 'cn'])
                  _region(id.toUpperCase(), servers.contains(id)),
              ])),
        _rule,
        field('Unlock', switch (chart.isLocked) {
          true => const Wrap(spacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Icon(Icons.lock_outline, size: 16, color: _amber),
            Text('Required', style: TextStyle(color: _amber)),
          ]),
          false => const Text('Not required'),
          null => const Text('Unknown'),
        }),
        _rule,
        const SizedBox(height: 16),
        const Text('Notes', style: heading),
        const SizedBox(height: 8),
        _notes(box.maxWidth, width >= 36 ? 6 : width >= 18 ? 3 : width >= 11 ? 2 : 1),
        const SizedBox(height: 20),
        const Text('Achievement \u2192 Rating', style: heading),
        const SizedBox(height: 8),
        if (targets == null)
          const Text('Unknown')
        else if (box.maxWidth >= 560 && width >= 38)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _ratings(targets.take(7))),
            const SizedBox(width: 24),
            Expanded(child: _ratings(targets.skip(7))),
          ])
        else
          _ratings(targets, stacked: width < 12),
      ]);
    });
  }

  Widget _region(String name, bool available) => Semantics(
    label: '$name: ${available ? 'Available' : 'Unavailable'}',
    excludeSemantics: true,
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (available) const Icon(Icons.check, size: 15, color: mint),
      Flexible(child: Text(name, style: label.copyWith(
        color: available ? mint : quiet,
        decoration: available ? null : TextDecoration.lineThrough,
      ))),
    ]),
  );

  Widget _notes(double width, int columns) {
    final notes = chart.notes;
    final counts = {
      'Tap': notes.tap, 'Hold': notes.hold, 'Slide': notes.slide,
      'Touch': notes.touch, 'Break': notes.breakNotes, 'Total': notes.total,
    };
    return Wrap(runSpacing: 10, children: [
      for (final count in counts.entries)
        SizedBox(width: width / columns, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(count.key, style: label.copyWith(color: quiet)),
            Text(_value(count.value), style: _numbers.copyWith(
              fontWeight: FontWeight.w700,
              color: count.key == 'Total' ? mint : null,
            )),
          ],
        )),
    ]);
  }

  Widget _ratings(Iterable<AchievementRatingMilestone> targets, {bool stacked = false}) {
    return Column(children: [
      for (final target in targets) ...[
        _rule,
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: MergeSemantics(child: Row(children: [
            Expanded(flex: 3, child: Text(target.rank, style: label.copyWith(
              color: switch (target.rank[0]) {
                'S' => target.rank.startsWith('SSS') ? mint : _amber,
                'A' => const Color(0xffff96ae),
                'B' => const Color(0xff91c8ff),
                _ => quiet,
              },
            ))),
            Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${target.achievementPercent.toStringAsFixed(1)}%', style: _numbers),
              if (stacked) Text('${target.rating}', style: label),
            ])),
            if (!stacked) Expanded(flex: 3, child: Text('${target.rating}',
              textAlign: TextAlign.end, style: _numbers.copyWith(fontWeight: FontWeight.w700))),
          ])),
        ),
      ],
    ]);
  }
}