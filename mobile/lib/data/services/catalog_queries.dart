import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/models/catalog.dart';

List<CatalogChart> queryCatalog(
  Database db,
  CatalogFilter filter, {
  required int limit,
  required int offset,
}) {
  RangeError.checkValueInInterval(limit, 1, 200, 'limit');
  RangeError.checkNotNegative(offset, 'offset');
  final where = ['v.server = ?'];
  final args = <Object?>[filter.server.name];
  void add(String condition, Object value) {
    where.add(condition);
    args.add(value);
  }

  final search = filter.search.trim().toLowerCase();
  if (search.isNotEmpty) {
    where.add('''(
      instr(s.title_search, ?) > 0 OR instr(s.artist_search, ?) > 0
      OR EXISTS (SELECT 1 FROM aliases a
        WHERE a.song_id = s.id AND instr(a.name, ?) > 0)
    )''');
    args.addAll([search, search, search]);
  }
  if (filter.level case final level?) add('v.level = ?', level);
  if (filter.minInternalLevel case final min?) {
    add('v.internal_level >= ?', min);
  }
  if (filter.maxInternalLevel case final max?) {
    add('v.internal_level <= ?', max);
  }
  if (filter.difficulties.isNotEmpty) {
    final slots = List.filled(filter.difficulties.length, '?').join(', ');
    where.add('v.difficulty IN ($slots)');
    args.addAll(filter.difficulties.map((difficulty) => difficulty.name));
  }
  if (filter.type case final type?) add('v.type = ?', type.name);
  if (filter.version case final version?) add('v.version = ?', version);
  if (filter.favoritesOnly) where.add('f.song_id IS NOT NULL');
  if (filter.tagIds.isNotEmpty) {
    final slots = List.filled(filter.tagIds.length, '?').join(', ');
    where.add('''v.chart_id IN (
      SELECT chart_id FROM chart_tags WHERE tag_id IN ($slots)
      GROUP BY chart_id HAVING count(*) = ?
    )''');
    args.addAll(filter.tagIds);
    args.add(filter.tagIds.length);
  }

  // Page chart rows before joining tags so one chart never occupies two pages.
  final rows = db.select('''
    WITH page AS (
      SELECT c.*, s.title, s.title_search, s.artist, s.image_name,
        s.category, s.bpm, s.is_locked,
        v.level, v.internal_level, v.version, f.song_id IS NOT NULL AS favorite
      FROM chart_variants v JOIN charts c ON c.id = v.chart_id
      JOIN songs s ON s.id = c.song_id
      LEFT JOIN favorites f ON f.song_id = s.id
      WHERE ${where.join(' AND ')}
      ORDER BY s.title_search, c.id LIMIT ? OFFSET ?
    )
    SELECT page.*, t.id AS tag_id, t.name AS tag_name, t.description, t.group_name
    FROM page LEFT JOIN chart_tags ct ON ct.chart_id = page.id
    LEFT JOIN tags t ON t.id = ct.tag_id
    ORDER BY page.title_search, page.id, t.group_name, t.name, t.id
  ''', [...args, limit, offset]);

  final result = <CatalogChart>[];
  for (var index = 0; index < rows.length;) {
    final chart = rows[index];
    final tags = <SkillTag>[];
    do {
      final row = rows[index++];
      if (row['tag_id'] case final int tagId) {
        tags.add(_tag(row, tagId, 'tag_name'));
      }
    } while (index < rows.length && rows[index]['id'] == chart['id']);
    result.add(CatalogChart(
      chartId: chart['id'] as String,
      songId: chart['song_id'] as String,
      title: chart['title'] as String,
      artist: chart['artist'] as String,
      imageName: chart['image_name'] as String?,
      category: chart['category'] as String?,
      bpm: (chart['bpm'] as num?)?.toDouble(),
      isLocked: switch (chart['is_locked']) {
        0 => false,
        1 => true,
        _ => null,
      },
      serverIds: switch (chart['server_ids']) {
        final String json => (jsonDecode(json) as List).cast<String>(),
        _ => null,
      },
      type: ChartType.values.byName(chart['type'] as String),
      difficulty: ChartDifficulty.values.byName(chart['difficulty'] as String),
      level: chart['level'] as String,
      internalLevel: (chart['internal_level'] as num?)?.toDouble(),
      version: chart['version'] as String,
      noteDesigner: chart['note_designer'] as String?,
      comment: chart['comment'] as String?,
      notes: NoteCounts(
        tap: chart['tap'] as int?,
        hold: chart['hold'] as int?,
        slide: chart['slide'] as int?,
        touch: chart['touch'] as int?,
        breakNotes: chart['break_notes'] as int?,
        total: chart['total'] as int?,
      ),
      isFavorite: chart['favorite'] == 1,
      tags: tags,
    ));
  }
  return List.unmodifiable(result);
}

CatalogOptions readCatalogOptions(Database db, CatalogServer server) {
  final args = [server.name];
  db.execute('BEGIN');
  try {
    final levels = db.select('''
      SELECT DISTINCT level FROM chart_variants WHERE server = ?
      ORDER BY CAST(level AS INTEGER), level
    ''', args);
    final versions = db.select('''
      SELECT DISTINCT v.version, r.release_date FROM chart_variants v
      LEFT JOIN versions r ON r.name = v.version WHERE v.server = ?
      ORDER BY r.release_date DESC, v.version
    ''', args);
    final types = db.select('''
      SELECT DISTINCT type FROM chart_variants WHERE server = ?
    ''', args).map((row) => row['type']).toSet();
    final difficulties = db.select('''
      SELECT DISTINCT difficulty FROM chart_variants WHERE server = ?
    ''', args).map((row) => row['difficulty']).toSet();
    final bounds = db.select('''
      SELECT min(internal_level) AS low, max(internal_level) AS high
      FROM chart_variants WHERE server = ?
    ''', args).single;
    final tags = db.select('''
      SELECT t.* FROM tags t WHERE EXISTS (
        SELECT 1 FROM chart_tags ct JOIN chart_variants v ON v.chart_id = ct.chart_id
        WHERE ct.tag_id = t.id AND v.server = ?
      ) ORDER BY t.group_name, t.name, t.id
    ''', args);
    return CatalogOptions(
      levels: levels.map((row) => row['level'] as String),
      versions: versions.map((row) => row['version'] as String),
      types: ChartType.values.where((type) => types.contains(type.name)),
      difficulties: ChartDifficulty.values.where((difficulty) => difficulties.contains(difficulty.name)),
      minInternalLevel: (bounds['low'] as num?)?.toDouble(),
      maxInternalLevel: (bounds['high'] as num?)?.toDouble(),
      tags: tags.map((row) => _tag(row, row['id'] as int, 'name')),
    );
  } finally {
    db.execute('ROLLBACK');
  }
}

SkillTag _tag(Row row, int id, String nameColumn) => SkillTag(
  id: id,
  name: row[nameColumn] as String,
  group: row['group_name'] as String,
  description: row['description'] as String?,
);