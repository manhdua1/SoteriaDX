import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

typedef CachedPreview = ({Uint8List payload, String etag});

final class PreviewCache {
  PreviewCache._(this._db);

  final Database _db;

  static PreviewCache open(String path) {
    final db = sqlite3.open(path);
    try {
      db.execute('''
        CREATE TABLE IF NOT EXISTS previews (
          endpoint TEXT NOT NULL,
          chart_id TEXT NOT NULL,
          payload BLOB NOT NULL,
          etag TEXT NOT NULL,
          PRIMARY KEY (endpoint, chart_id)
        ) WITHOUT ROWID
      ''');
      return PreviewCache._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  CachedPreview? read(String endpoint, String chartId) {
    final rows = _db.select(
      'SELECT payload, etag FROM previews WHERE endpoint = ? AND chart_id = ?',
      [endpoint, chartId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final payload = row['payload'];
    final etag = row['etag'];
    return payload is Uint8List && etag is String
        ? (payload: payload, etag: etag)
        : null;
  }

  void write(String endpoint, String chartId, CachedPreview entry) =>
      _db.execute(
        '''
    INSERT INTO previews (endpoint, chart_id, payload, etag) VALUES (?, ?, ?, ?)
    ON CONFLICT (endpoint, chart_id) DO UPDATE SET
      payload = excluded.payload, etag = excluded.etag
    ''',
        [endpoint, chartId, entry.payload, entry.etag],
      );

  void remove(String endpoint, String chartId) => _db.execute(
    'DELETE FROM previews WHERE endpoint = ? AND chart_id = ?',
    [endpoint, chartId],
  );

  void close() => _db.close();
}
