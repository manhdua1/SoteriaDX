import 'package:material_ui/material_ui.dart';

import '../domain/models/catalog.dart';
import 'chart_row.dart';
import 'explorer_model.dart';
import 'filters.dart';
import 'navigation.dart';
import 'style.dart';

class Explorer extends StatefulWidget {
  const Explorer(this.open, this.cover, {super.key});
  final OpenCatalog open;
  final CoverBuilder cover;

  @override
  State<Explorer> createState() => _ExplorerState();
}

class _ExplorerState extends State<Explorer> {
  late final model = ExplorerModel(widget.open);
  final search = TextEditingController();
  final searchFocus = FocusNode();
  final scroll = ScrollController();
  int generation = 0;

  @override
  void initState() {
    super.initState();
    model.addListener(resetPosition);
    model.refresh();
  }

  void resetPosition() {
    if (generation == model.generation) return;
    generation = model.generation;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  void dispose() {
    model.dispose();
    scroll.dispose();
    searchFocus.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> filters() async {
    FocusScope.of(context).unfocus();
    final result = await showModalBottomSheet<CatalogFilter>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => FilterSheet(model),
    );
    if (mounted && result != null) model.apply(result);
  }

  void clear() {
    search.clear();
    model.apply(CatalogFilter(difficulties: const []), search: '');
  }

  Widget searchField() {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final empty = search.text.isEmpty;
    return ListenableBuilder(
      listenable: searchFocus,
      builder: (_, child) => AnimatedContainer(
        duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 120),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: searchFocus.hasFocus ? mint : line),
        ),
        child: child,
      ),
      child: TextField(
        key: const ValueKey('search'),
        controller: search,
        focusNode: searchFocus,
        onChanged: model.search,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Title, artist or alias',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: SizedBox.square(
            dimension: 48,
            child: AnimatedOpacity(
              opacity: empty ? 0 : 1,
              duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 100),
              child: empty
                  ? const IgnorePointer(child: Icon(Icons.close))
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        search.clear();
                        model.search('');
                      },
                      icon: const Icon(Icons.close),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget controls() {
    final f = model.filter;
    final active = [
      f.level, f.type, f.version, f.minInternalLevel, f.maxInternalLevel,
    ].nonNulls.length + f.difficulties.length + f.tagIds.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppTitle(
          trailing: IconButton(
            tooltip: 'Favorites only',
            isSelected: f.favoritesOnly,
            selectedIcon: const Icon(Icons.favorite, color: Color(0xffff7798)),
            icon: const Icon(Icons.favorite_border),
            onPressed: () => model.apply(f, favoritesOnly: !f.favoritesOnly),
          ),
        ),
        const SizedBox(height: 6),
        searchField(),
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(onPressed: filters, icon: const Icon(Icons.public, size: 18),
              label: Text(f.server.title)),
            TextButton.icon(key: const ValueKey('filters'), onPressed: filters,
              icon: const Icon(Icons.tune, size: 18),
              label: Text(active == 0 ? 'Filters' : 'Filters ($active)')),
            if (model.length > 0 && (active > 0 || f.favoritesOnly ||
              f.search.isNotEmpty || f.server != CatalogServer.intl))
              TextButton(onPressed: clear, child: const Text('Clear all')),
          ],
        ),
        ValueListenableBuilder(
          valueListenable: model.sync,
          builder: (_, state, _) => switch (state) {
            SyncState.loading => const LinearProgressIndicator(minHeight: 2),
            SyncState.offline => Row(children: [
              const Expanded(child: Text('Offline - showing saved charts')),
              TextButton(onPressed: model.refresh, child: const Text('Retry')),
            ]),
            _ => const Divider(height: 2),
          },
        ),
      ]),
    );
  }

  Widget message(String title, String action, VoidCallback callback) => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(title, style: heading, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      FilledButton(onPressed: callback, child: Text(action)),
    ]),
  );

  Widget status(Widget child) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
    child: Column(children: [
      const AppTitle(),
      const SizedBox(height: 48),
      child,
    ]),
  );

  Widget results(BuildContext context, Widget? child) {
    if (model.readFailed) {
      return status(message('Could not read charts', 'Retry', model.retryRead));
    }
    if (model.options == null) {
      return status(ValueListenableBuilder(
        valueListenable: model.sync,
        builder: (_, state, _) => state == SyncState.failed
            ? message('Could not load catalog', 'Retry', model.refresh)
            : const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading catalog')),
      ));
    }
    return RefreshIndicator(
      onRefresh: model.refresh,
      child: CustomScrollView(
        controller: scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(child: controls()),
          if (model.length == 0)
            SliverFillRemaining(hasScrollBody: false, child: message(
              model.filter.favoritesOnly ? 'No matching favorites' : 'No matching charts',
              'Clear all', clear,
            ))
          else
            SliverList.builder(
              itemCount: model.length + (model.hasMore ? 1 : 0),
              itemBuilder: (_, index) {
                if (index == model.length) {
                  final page = model.generation;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && model.length == index) model.loadMore(page);
                  });
                  return const LinearProgressIndicator();
                }
                final chart = model[index];
                return ChartRow(chart, model, widget.cover, key: ValueKey(chart.chartId));
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: model, builder: results);
}