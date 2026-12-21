import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/models/catalog.dart';
import '../services/catalog_database.dart';
import '../services/catalog_queries.dart';

/// Opens local data without starting a network request.
final class CatalogRepository {
  CatalogRepository._(this._path, this._db, this._client, this._ownsClient);

  static final endpoint = Uri.https('miruku.dxrating.net', '/api/v1/dxdata');
  final String _path;
  final Database _db;
  final http.Client _client;
  final bool _ownsClient;
  Future<CatalogRefreshResult>? _refreshing;
  Future<void> _favoriteWrites = Future.value();
  bool _closed = false;

  /// An optional file path and caller-owned client allow desktop/fixture tests.
  static Future<CatalogRepository> open({
    String? databasePath,
    http.Client? client,
  }) async {
    final path = databasePath ??
        p.join((await getApplicationSupportDirectory()).path, 'catalog.sqlite');
    final db = openCatalogDatabase(path);
    return CatalogRepository._(path, db, client ?? http.Client(), client == null);
  }

  bool get hasSnapshot => _metadata.isNotEmpty;

  ResultSet get _metadata => _db.select('SELECT etag FROM catalog_meta WHERE id = 1');

  List<CatalogChart> query({CatalogFilter? filter, int limit = 50, int offset = 0}) =>
      queryCatalog(_db, filter ?? CatalogFilter(), limit: limit, offset: offset);

  CatalogOptions options({CatalogServer server = CatalogServer.intl}) =>
      readCatalogOptions(_db, server);

  Future<void> setFavorite(String songId, bool favorite) {
    if (_closed) throw StateError('Catalog repository is closed');
    final write = _favoriteWrites.then((_) => compute(
      writeCatalogFavorite,
      (path: _path, songId: songId, favorite: favorite),
    ));
    _favoriteWrites = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  /// Existing data remains readable while refreshing; concurrent calls coalesce.
  Future<CatalogRefreshResult> refresh() {
    if (_closed) throw StateError('Catalog repository is closed');
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<CatalogRefreshResult> _refresh() async {
    try {
      final metadata = _metadata;
      final etag = metadata.isEmpty ? null : metadata.single['etag'] as String?;
      final response = await _client.get(endpoint, headers: {
        'Accept': 'application/json',
        'If-None-Match': ?etag,
      }).timeout(const Duration(seconds: 30));
      if (response.statusCode == 304) {
        if (etag != null) {
          return const CatalogRefreshResult(CatalogRefreshStatus.notModified);
        }
        throw http.ClientException('Unexpected 304 without a catalog ETag', endpoint);
      }
      if (response.statusCode != 200) {
        throw http.ClientException('Catalog HTTP ${response.statusCode}', endpoint);
      }
      await compute(_importResponse, (
        path: _path,
        bytes: TransferableTypedData.fromList([response.bodyBytes]),
        etag: response.headers['etag'],
      ));
      return const CatalogRefreshResult(CatalogRefreshStatus.updated);
    } catch (error) {
      return CatalogRefreshResult(CatalogRefreshStatus.failed, error: error);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _refreshing;
    await _favoriteWrites;
    if (_ownsClient) _client.close();
    _db.close();
  }
}

void _importResponse(({String path, TransferableTypedData bytes, String? etag}) response) {
  importCatalog((
    path: response.path,
    bytes: response.bytes.materialize().asUint8List(),
    etag: response.etag,
  ));
}