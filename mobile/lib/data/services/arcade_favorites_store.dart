import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/models/arcade.dart';
import 'arcade_json.dart';

abstract interface class ArcadeFavoritesStore {
  Future<List<ArcadeVenue>> list();
  Future<ArcadeVenue?> find(String id);
  Future<void> save(ArcadeVenue venue);
  Future<void> remove(String id);
}

class SqliteArcadeFavoritesStore implements ArcadeFavoritesStore {
  SqliteArcadeFavoritesStore({Future<String> Function()? databasePath})
    : _databasePath = databasePath ?? _defaultPath;

  final Future<String> Function() _databasePath;

  static Future<String> _defaultPath() async => p.join(
    (await getApplicationSupportDirectory()).path,
    'arcade_favorites.sqlite3',
  );

  Future<T> _withDatabase<T>(T Function(Database) action) async {
    final db = sqlite3.open(await _databasePath());
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('''
        CREATE TABLE IF NOT EXISTS arcade_favorites (
          id TEXT PRIMARY KEY NOT NULL,
          snapshot TEXT NOT NULL
        ) WITHOUT ROWID
        ''');
      return action(db);
    } finally {
      db.close();
    }
  }

  ArcadeVenue _decode(Row row) =>
      arcadeVenueFromJson(jsonDecode(row['snapshot'] as String) as ArcadeJson)!;

  @override
  Future<List<ArcadeVenue>> list() => _withDatabase(
    (db) => List.unmodifiable(
      db
          .select('SELECT snapshot FROM arcade_favorites ORDER BY id')
          .map(_decode),
    ),
  );

  @override
  Future<ArcadeVenue?> find(String id) => _withDatabase((db) {
    final rows = db.select(
      'SELECT snapshot FROM arcade_favorites WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : _decode(rows.single);
  });

  @override
  Future<void> save(ArcadeVenue venue) => _withDatabase((db) {
    db.execute('''
      INSERT INTO arcade_favorites (id, snapshot) VALUES (?, ?)
      ON CONFLICT (id) DO UPDATE SET snapshot = excluded.snapshot
      ''', [venue.id, jsonEncode(arcadeVenueToJson(venue))]);
  });

  @override
  Future<void> remove(String id) => _withDatabase((db) {
    db.execute('DELETE FROM arcade_favorites WHERE id = ?', [id]);
  });
}