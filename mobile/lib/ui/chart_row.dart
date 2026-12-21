import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/models/catalog.dart';
import 'explorer_model.dart';
import 'style.dart';

typedef CoverBuilder = Widget Function(String songId, double size);

Widget catalogCover(String songId, double size) {
  const fallback = ColoredBox(
    color: panel,
    child: Center(child: Icon(Icons.graphic_eq, color: quiet)),
  );
  return CachedNetworkImage(
    imageUrl: 'https://shama.dxrating.net/images/cover/v3/${Uri.encodeComponent(songId)}.jpg',
    memCacheWidth: (size * 3).round(),
    fit: BoxFit.cover,
    fadeInDuration: const Duration(milliseconds: 140),
    placeholder: (_, _) => fallback,
    errorWidget: (_, _, _) => fallback,
  );
}

class ChartRow extends StatelessWidget {
  const ChartRow(this.chart, this.model, this.cover, {super.key});

  final CatalogChart chart;
  final ExplorerModel model;
  final CoverBuilder cover;

  Widget artwork(double size) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: SizedBox.square(dimension: size, child: cover(chart.songId, size)),
  );

  Widget heart() => ValueListenableBuilder<bool>(
    valueListenable: model.favorite(chart),
    builder: (context, saved, _) => IconButton(
      key: ValueKey('favorite:${chart.chartId}'),
      tooltip: saved ? 'Remove song from favorites' : 'Add song to favorites',
      icon: Icon(saved ? Icons.favorite : Icons.favorite_border,
        color: saved ? const Color(0xffff7798) : quiet, size: 21),
      onPressed: () async {
        final messenger = ScaffoldMessenger.of(context);
        if (!await model.toggle(chart) && messenger.mounted) {
          messenger.showSnackBar(const SnackBar(content: Text('Could not save favorite.')));
        }
      },
    ),
  );

  Widget metadata() => Wrap(spacing: 8, children: [
    Text(chart.difficulty.title, style: label.copyWith(color: chart.difficulty.ink)),
    Text(chart.type.title, style: label.copyWith(color: quiet)),
  ]);

  Widget level() => Column(mainAxisSize: MainAxisSize.min, children: [
    Text(chart.level, style: heading.copyWith(color: chart.difficulty.ink)),
    Text('${chart.internalLevel}', style: label.copyWith(color: quiet)),
  ]);

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final wide = box.maxWidth >= 620;
    final compact = box.maxWidth < 360;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
    return InkWell(
      onTap: () => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: details,
      ),
      child: Container(
        decoration: BoxDecoration(border: Border(
          left: BorderSide(color: chart.difficulty.ink, width: 3),
          bottom: const BorderSide(color: line),
        )),
        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
        child: Row(children: [
          if (!largeText || wide) ...[
            artwork(compact ? 40 : 56),
            SizedBox(width: compact ? 8 : 12),
          ],
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(chart.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(chart.artist, style: const TextStyle(fontSize: 13, color: quiet),
              maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            metadata(),
          ])),
          if (wide) Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(chart.version, style: const TextStyle(color: quiet)),
          )),
          const SizedBox(width: 8),
          level(),
          heart(),
        ]),
      ),
    );
  });

  Widget details(BuildContext context) {
    final notes = chart.notes;
    final counts = {
      'Tap': notes.tap, 'Hold': notes.hold, 'Slide': notes.slide,
      'Touch': notes.touch, 'Break': notes.breakNotes, 'Total': notes.total,
    };
    return SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          artwork(84),
          const SizedBox(width: 16),
          Expanded(child: metadata()),
          level(),
          heart(),
        ]),
        const SizedBox(height: 16),
        SelectableText(chart.title, style: heading),
        Text(chart.artist, style: const TextStyle(color: quiet)),
        const Divider(height: 32),
        Text('Chart version: ${chart.version}'),
        if (chart.noteDesigner case final designer?) Text('Designer: $designer'),
        const SizedBox(height: 20),
        const Text('Notes', style: heading),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final count in counts.entries)
            Container(
              width: 84,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(8)),
              child: Column(children: [
                Text(count.key, style: const TextStyle(color: quiet)),
                Text(count.value?.toString() ?? '-', style: heading),
              ]),
            ),
        ]),
        const SizedBox(height: 20),
        const Text('Skill tags', style: heading),
        if (chart.tags.isEmpty)
          const Text('No tags listed')
        else ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final tag in chart.tags)
              Chip(
                label: Text(tag.name, style: label.copyWith(color: mint)),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
          ]),
        ],
      ]),
    ));
  }
}