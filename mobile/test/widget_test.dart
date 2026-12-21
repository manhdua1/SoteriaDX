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

void main() {
  testWidgets('Clear all clears an unmatched search and includes all difficulties', (tester) async {
    final repository = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('explorer-search-');
      addTearDown(() => directory.delete(recursive: true));
      final client = MockClient((request) async =>
          request.headers['If-None-Match'] == explorerEtag
              ? http.Response('', 304)
              : explorerSnapshot());
      addTearDown(client.close);
      final repository = await CatalogRepository.open(
        databasePath: p.join(directory.path, 'catalog.sqlite'),
        client: client,
      );
      addTearDown(repository.close);
      final result = await repository.refresh();
      expect(result.status, CatalogRefreshStatus.updated, reason: '${result.error}');
      return repository;
    }))!;
    await tester.pumpWidget(MyApp(
      openCatalog: () async => repository,
      coverBuilder: (_, size) => SizedBox.square(dimension: size),
    ));
    await tester.pump();
    await expectFullExplorerList(tester);

    final search = find.byKey(const ValueKey('search'));
    await tester.enterText(search, 'no such chart');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No matching charts'), findsOneWidget);
    expect(find.byType(ChartRow), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pump();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(find.text('No matching charts'), findsNothing);
    expect(find.text('Filters'), findsOneWidget);
    await expectFullExplorerList(tester, allDifficulties: true);
  });
}
