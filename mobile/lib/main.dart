import 'package:material_ui/material_ui.dart';

import 'data/repositories/catalog_repository.dart';
import 'ui/chart_row.dart';
import 'ui/explorer.dart';
import 'ui/explorer_model.dart';
import 'ui/navigation.dart';
import 'ui/style.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    this.openCatalog = CatalogRepository.open,
    this.coverBuilder = catalogCover,
    this.arcadeBuilder,
  });

  final OpenCatalog openCatalog;
  final CoverBuilder coverBuilder;
  final WidgetBuilder? arcadeBuilder;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SoteriaDX',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xff0e1219),
      colorScheme: const ColorScheme.dark(
        primary: mint, onPrimary: Color(0xff092c25), surface: Color(0xff131821),
        secondaryContainer: Color(0xff20534a), onSecondaryContainer: mint,
      ),
      dividerColor: line,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none,
        ),
      ),
    ),
    home: AppNavigation(
      songs: Explorer(openCatalog, coverBuilder),
      arcadeBuilder: arcadeBuilder,
    ),
  );
}
