import 'package:material_ui/material_ui.dart';

import '../domain/models/catalog.dart';
import 'explorer_model.dart';
import 'style.dart';

class FilterSheet extends StatefulWidget {
  const FilterSheet(this.model, {super.key});
  final ExplorerModel model;

  @override
  State<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<FilterSheet> {
  late final initial = widget.model.filter;
  late var server = initial.server;
  late var options = widget.model.options!;
  late String? level = initial.level;
  late String? version = initial.version;
  late ChartType? type = initial.type;
  late final difficulties = initial.difficulties.toSet();
  late final tags = initial.tagIds.toSet();
  late final low = TextEditingController(text: initial.minInternalLevel?.toString());
  late final high = TextEditingController(text: initial.maxInternalLevel?.toString());
  String? error;

  @override
  void dispose() {
    low.dispose();
    high.dispose();
    super.dispose();
  }

  void selectServer(CatalogServer value) {
    try {
      final next = widget.model.optionsFor(value);
      setState(() {
        server = value;
        options = next;
        if (!options.levels.contains(level)) level = null;
        if (!options.versions.contains(version)) version = null;
        tags.retainAll(options.tags.map((tag) => tag.id));
        error = null;
      });
    } catch (_) {
      setState(() => error = 'Could not load server filters. Try again.');
    }
  }

  void reset() {
    selectServer(CatalogServer.intl);
    setState(() {
      level = version = null;
      difficulties
        ..clear()
        ..addAll(CatalogFilter.defaultDifficulties);
      type = null;
      tags.clear();
      low.clear();
      high.clear();
    });
  }

  void apply() {
    double? parse(String input) => input.trim().isEmpty
        ? null
        : double.tryParse(input.trim().replaceAll(',', '.')) ?? double.nan;
    final min = parse(low.text);
    final max = parse(high.text);
    if ([min, max].nonNulls.any((n) => !n.isFinite || n < 0)) {
      setState(() => error = 'Use positive numbers or leave a bound empty.');
      return;
    }
    if (min != null && max != null && min > max) {
      setState(() => error = 'Minimum cannot exceed maximum.');
      return;
    }
    Navigator.pop(context, CatalogFilter(
      server: server,
      level: level,
      version: version,
      type: type,
      difficulties: difficulties,
      minInternalLevel: min,
      maxInternalLevel: max,
      tagIds: tags,
      favoritesOnly: initial.favoritesOnly,
    ));
  }

  Widget section(String title, List<Widget> choices) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: label),
      const SizedBox(height: 4),
      Wrap(spacing: 6, children: choices),
    ]),
  );

  Widget menu(String name, List<String> choices, String? value,
      ValueChanged<String?> select) {
    return DropdownButtonFormField<String>(
      key: ValueKey('$name:$server:$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: name),
      hint: const Text('Any'),
      items: [
        const DropdownMenuItem<String>(child: Text('Any')),
        for (final item in {...choices, ?value})
          DropdownMenuItem(value: item, child: Text(item, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) => setState(() => select(v)),
    );
  }

  Widget bound(String name, TextEditingController controller) => Expanded(
    child: TextField(
      key: ValueKey(name),
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: name),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final short = MediaQuery.sizeOf(context).height - inset < 300;
    final actions = [
      if (error != null) Text(error!, style: const TextStyle(color: Colors.redAccent)),
      Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(width: double.infinity, child: FilledButton(
          onPressed: apply, child: const Text('Apply filters'),
        )),
      ),
    ];
    return SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: FractionallySizedBox(
        heightFactor: .94,
        child: Column(children: [
          Expanded(child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Row(children: [
                const Expanded(child: Text('Filters', style: heading)),
                TextButton(onPressed: reset, child: const Text('Reset')),
                const CloseButton(),
              ]),
              section('Server', [
                for (final s in CatalogServer.values)
                  ChoiceChip(label: Text(s.title), selected: server == s,
                    onSelected: (_) => selectServer(s)),
              ]),
              section('Difficulty', [
                FilterChip(
                  key: const ValueKey('all-difficulties'),
                  label: const Text('All'),
                  selected: difficulties.isEmpty,
                  onSelected: (_) => setState(difficulties.clear),
                ),
                for (final d in ChartDifficulty.values)
                  FilterChip(
                    label: Text(d.title, style: label.copyWith(color: d.ink)),
                    selected: difficulties.contains(d),
                    selectedColor: d.ink.withValues(alpha: .18),
                    checkmarkColor: d.ink,
                    onSelected: (on) => setState(() {
                      if (on) {
                        difficulties.add(d);
                      } else {
                        difficulties.remove(d);
                      }
                    }),
                  ),
              ]),
              section('Chart type', [
                for (final t in ChartType.values)
                  ChoiceChip(label: Text(t.title), selected: type == t,
                    onSelected: (on) => setState(() => type = on ? t : null)),
              ]),
              menu('Level', options.levels, level, (v) => level = v),
              const SizedBox(height: 16),
              const Text('Internal level (inclusive)', style: label),
              const SizedBox(height: 8),
              Row(children: [bound('Min', low), const SizedBox(width: 12), bound('Max', high)]),
              const SizedBox(height: 16),
              menu('Chart version', options.versions, version, (v) => version = v),
              const SizedBox(height: 16),
              section('Skill tags - match all (${tags.length})', [
                if (options.tags.isEmpty) const Text('No tags available'),
                for (final tag in options.tags)
                  FilterChip(
                    label: Text(tag.name, style: label),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    selected: tags.contains(tag.id),
                    onSelected: (on) => setState(() {
                      if (on) {
                        tags.add(tag.id);
                      } else {
                        tags.remove(tag.id);
                      }
                    }),
                  ),
              ]),
              if (short) ...actions,
            ],
          )),
          if (!short) ...actions,
        ]),
      ),
    ),
  );
  }
}