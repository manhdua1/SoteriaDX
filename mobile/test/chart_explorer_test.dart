import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:soteria_dx/data/repositories/catalog_repository.dart';
import 'package:soteria_dx/domain/models/catalog.dart';
import 'package:soteria_dx/main.dart';
import 'package:soteria_dx/ui/chart_row.dart';

import 'chart_explorer_fixture.dart';
import 'chart_list_expectations.dart';

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _heart(String chart) => _key('favorite:$chart');
Finder _difficulty(String name) => find.widgetWithText(FilterChip, name);

void main() {
  late String path;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('explorer-widget-');
    addTearDown(() => directory.delete(recursive: true));
    path = p.join(directory.path, 'catalog.sqlite');
  });

  Future<void> seedCatalog() async {
    final client = MockClient((_) async => explorerSnapshot());
    final repository = await CatalogRepository.open(
      databasePath: path,
      client: client,
    );
    try {
      final result = await repository.refresh();
      expect(result.status, CatalogRefreshStatus.updated, reason: '${result.error}');
    } finally {
      await repository.close();
      client.close();
    }
  }

  Future<CatalogRepository> mount(
    WidgetTester tester, {
    Future<http.Response> Function(http.Request)? respond,
  }) async {
    final client = MockClient(respond ?? (request) async {
      expect(request.headers['If-None-Match'], explorerEtag);
      return http.Response('', 304);
    });
    addTearDown(client.close);
    final repository = (await tester.runAsync(() => CatalogRepository.open(
      databasePath: path,
      client: client,
    )))!;
    addTearDown(repository.close);
    await tester.pumpWidget(MyApp(
      openCatalog: () async => repository,
      coverBuilder: (songId, size) => SizedBox.square(
        key: ValueKey('cover:$songId:$size'),
        dimension: size,
      ),
    ));
    return repository;
  }

  testWidgets('difficulty filters apply defaults, combine selections, and reset', (
    tester,
  ) async {
    await tester.runAsync(seedCatalog);
    await mount(tester);
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    final all = _key('all-difficulties');
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    void expectSelection(Set<String> selected) {
      expect(tester.widget<FilterChip>(all).selected, selected.isEmpty);
      for (final name in ['BAS', 'ADV', 'EXP', 'MAS', 'Re:MASTER']) {
        expect(tester.widget<FilterChip>(_difficulty(name)).selected,
            selected.contains(name), reason: name);
      }
    }

    Future<void> apply() async {
      await tap(find.widgetWithText(FilledButton, 'Apply filters'));
      expect(sheet, findsNothing);
    }

    const defaults = {'EXP', 'MAS', 'Re:MASTER'};
    expect(find.text('Filters (3)'), findsOneWidget);
    await expectFullExplorerList(tester);
    await tap(_key('filters'));
    expectSelection(defaults);

    await tap(all);
    expectSelection({});
    await tap(_difficulty('BAS'));
    await tap(_difficulty('EXP'));
    expectSelection({'BAS', 'EXP'});
    await apply();
    expect(find.text('Filters (2)'), findsOneWidget);
    await expectExplorerCharts(tester, {'basic', 'expert'});

    await tap(_key('filters'));
    expectSelection({'BAS', 'EXP'});
    await tap(_difficulty('EXP'));
    expectSelection({'BAS'});
    await tap(_difficulty('BAS'));
    expectSelection({});
    await apply();
    expect(find.text('Filters'), findsOneWidget);
    await expectFullExplorerList(tester, allDifficulties: true);

    await tap(_key('filters'));
    expectSelection({});
    await tap(find.widgetWithText(ChoiceChip, 'Japan'));
    await tap(find.widgetWithText(TextButton, 'Reset'));
    expectSelection(defaults);
    expect(tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'International'),
    ).selected, isTrue);
    await apply();
    expect(find.text('Filters (3)'), findsOneWidget);
    await expectFullExplorerList(tester);
  });

  testWidgets('narrow explorer combines MASTER, inclusive bounds and all tags', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(seedCatalog);
    await mount(tester);
    await tester.pumpAndSettle();

    expect(find.text('International'), findsOneWidget);
    await expectFullExplorerList(tester);
    for (final chart in ['floor', 'sibling']) {
      expect(find.descendant(of: _key(chart), matching: _key('cover:aurora:40.0')),
          findsOneWidget);
    }
    await tester.tap(_key('filters'));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    final scrollable = find.descendant(
      of: find.descendant(of: sheet, matching: find.byType(ListView)),
      matching: find.byType(Scrollable),
    ).first;
    Future<void> reveal(Finder target) async {
      await tester.scrollUntilVisible(target, 150, scrollable: scrollable);
      await tester.pumpAndSettle();
    }

    await reveal(_key('all-difficulties'));
    await tester.tap(_key('all-difficulties'));
    await tester.pumpAndSettle();
    await reveal(_difficulty('MAS'));
    await tester.tap(_difficulty('MAS'));
    await tester.pumpAndSettle();
    await reveal(_key('Min'));
    await tester.enterText(_key('Min'), '13.0');
    await tester.enterText(_key('Max'), '13.5');
    // Leave less than 300 logical pixels above a simulated keyboard.
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    for (final name in ['Burst', 'Stamina']) {
      final tag = find.widgetWithText(FilterChip, name);
      await reveal(tag);
      expect(tester.widget<FilterChip>(tag).tooltip, isNull);
      await tester.tap(tag);
      await tester.pumpAndSettle();
    }
    expect(find.text('Short, dense patterns'), findsNothing);
    final apply = find.widgetWithText(FilledButton, 'Apply filters');
    await reveal(apply);
    await tester.tap(apply);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    expect(sheet, findsNothing);
    expect(find.text('Filters (5)'), findsOneWidget);
    expect(find.byType(ChartRow), findsNWidgets(2));
    expect(_key('floor'), findsOneWidget);
    expect(_key('ceiling'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('alias search, shared song heart, favorites and chart details', (
    tester,
  ) async {
    await tester.runAsync(seedCatalog);
    final repository = await mount(tester);
    await tester.pumpAndSettle();

    await tester.enterText(_key('search'), 'nOrThErN lIgHtS');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(ChartRow), findsNWidgets(2));
    expect(find.text('Aurora'), findsNWidgets(2));
    expect(find.text('Beacon'), findsNothing);

    await tester.tap(_heart('floor'));
    // Advance widget microtasks while allowing the SQLite worker to finish.
    final favorites = CatalogFilter(favoritesOnly: true);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (repository.query(filter: favorites).isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(repository.query(filter: favorites).map((chart) => chart.chartId), [
      'floor',
      'sibling',
    ]);
    await tester.pumpAndSettle();
    for (final chart in ['floor', 'sibling']) {
      expect(tester.widget<IconButton>(_heart(chart)).tooltip, 'Remove song from favorites');
    }

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Favorites only'));
    await tester.pumpAndSettle();
    expect(find.byType(ChartRow), findsNWidgets(2));
    expect(_key('floor'), findsOneWidget);
    expect(_key('sibling'), findsOneWidget);

    await tester.tap(find.descendant(of: _key('floor'), matching: find.text('Aurora')));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    Finder detail(String text) => find.descendant(of: sheet, matching: find.text(text));
    expect(find.descendant(of: sheet, matching: _key('cover:aurora:84.0')), findsOneWidget);
    expect(detail('Chart version: Fixture Release'), findsOneWidget);
    expect(detail('Designer: Fixture Designer'), findsOneWidget);
    expect(detail('Notes'), findsOneWidget);
    expect(detail('Tap'), findsOneWidget);
    expect(detail('31'), findsOneWidget);
    expect(detail('Skill tags'), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.byType(Chip)), findsNWidgets(2));
    for (final name in ['Burst', 'Stamina']) {
      expect(find.descendant(of: sheet, matching: find.widgetWithText(Chip, name)),
          findsOneWidget);
    }
    expect(detail('Short, dense patterns'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Songs opens by default and preserves search and filters across tabs', (
    tester,
  ) async {
    await tester.runAsync(seedCatalog);
    await mount(tester);
    await tester.pumpAndSettle();

    final bar = find.byType(NavigationBar);
    Finder tab(String label) => find.descendant(of: bar, matching: find.text(label));
    String selectedTab() {
      final navigation = tester.widget<NavigationBar>(bar);
      return (navigation.destinations[navigation.selectedIndex] as NavigationDestination).label;
    }

    expect(selectedTab(), 'Songs');
    expect(find.text('SoteriaDX').hitTestable(), findsOneWidget);
    expect(find.text('International').hitTestable(), findsOneWidget);
    expect(find.text('Planned features'), findsNothing);

    await tester.enterText(_key('search'), 'Northern Lights');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(_key('sibling'), findsOneWidget);
    await tester.tap(_key('filters'));
    await tester.pumpAndSettle();
    await tester.tap(_key('all-difficulties'));
    await tester.pumpAndSettle();
    await tester.tap(_difficulty('MAS'));
    final apply = find.widgetWithText(FilledButton, 'Apply filters');
    final sheetScroll = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(apply, 150, scrollable: sheetScroll);
    await tester.tap(apply);
    await tester.pumpAndSettle();

    void expectFilteredSongs() {
      expect(tester.widget<TextField>(_key('search')).controller!.text, 'Northern Lights');
      expect(find.text('Filters (1)'), findsOneWidget);
      expect(find.byType(ChartRow), findsOneWidget);
      expect(_key('floor'), findsOneWidget);
    }

    expectFilteredSongs();
    const previews = {
      'Home': ['Trending', 'Daily', 'Recently', 'Goals'],
      'Play': ['Random', 'Challenge', 'Roulette', 'Practice'],
      'Progress': ['Best 50', 'Rating', 'Plates', 'Analytics'],
      'Profile': ['Account', 'Sync', 'Settings', 'Arcade Map'],
    };
    for (final preview in previews.entries) {
      await tester.tap(tab(preview.key));
      await tester.pumpAndSettle();
      expect(selectedTab(), preview.key);
      expect(find.text('Planned features').hitTestable(), findsOneWidget);
      expect(_key('search'), findsNothing);
      for (final feature in preview.value) {
        expect(find.text(feature).hitTestable(), findsOneWidget);
      }
    }

    await tester.tap(tab('Songs'));
    await tester.pumpAndSettle();
    expect(selectedTab(), 'Songs');
    expect(find.text('Planned features'), findsNothing);
    expectFilteredSongs();
  });

  testWidgets('cold failure can retry, and a reopened cache stays visible offline', (
    tester,
  ) async {
    final headers = <String?>[];
    final repository = await mount(tester, respond: (request) async {
      headers.add(request.headers['If-None-Match']);
      return headers.length == 1 ? http.Response('', 503) : explorerSnapshot();
    });
    await tester.pump();
    expect(find.text('Could not load catalog'), findsOneWidget);
    expect(find.byType(ChartRow), findsNothing);

    // Start the import in real time so the SQLite isolate can finish.
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      final result = await repository.refresh().timeout(const Duration(seconds: 10));
      expect(result.status, CatalogRefreshStatus.updated, reason: '${result.error}');
    });
    await tester.pump();
    expect(headers, [null, null]);
    expect(find.text('SoteriaDX'), findsOneWidget);
    expect(_key('floor'), findsOneWidget);

    await tester.runAsync(repository.close);
    await tester.pumpWidget(const SizedBox.shrink());
    final unavailable = Completer<http.Response>();
    await mount(tester, respond: (request) async {
      headers.add(request.headers['If-None-Match']);
      if (headers.length == 3) return unavailable.future;
      return http.Response('', 304);
    });
    await tester.pump();
    expect(_key('floor'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    unavailable.complete(http.Response('', 503));
    await tester.pump();
    final offline = find.text('Offline - showing saved charts');
    expect(offline, findsOneWidget);
    expect(_key('floor'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(headers, [null, null, explorerEtag, explorerEtag]);
    expect(offline, findsNothing);
    expect(_key('floor'), findsOneWidget);
  });
}