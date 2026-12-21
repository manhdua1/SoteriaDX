import 'package:material_ui/material_ui.dart';

import '../domain/models/catalog.dart';

const mint = Color(0xff75f5ce);
const quiet = Color(0xffa4adbb);
const panel = Color(0xff1b212b);
const line = Color(0xff272f39);
const heading = TextStyle(fontWeight: FontWeight.w800, fontSize: 20);
const label = TextStyle(fontWeight: FontWeight.w700, fontSize: 13);

extension ServerName on CatalogServer {
  String get title => switch (this) {
    .intl => 'International',
    .jp => 'Japan',
    .cn => 'China',
    .all => 'All',
  };
}

extension FormatName on ChartType {
  String get title => this == ChartType.dx ? 'DX' : 'Standard';
}

extension Tier on ChartDifficulty {
  (String, Color) get _style => switch (this) {
    .basic => ('BAS', const Color(0xff75e39c)),
    .advanced => ('ADV', const Color(0xffffcd56)),
    .expert => ('EXP', const Color(0xffff7887)),
    .master => ('MAS', const Color(0xffc49aff)),
    .remaster => ('Re:MASTER', const Color(0xffffdbff)),
  };

  String get title => _style.$1;
  Color get ink => _style.$2;
}