import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/repositories/catalog_repository.dart';
import '../domain/models/catalog.dart';

enum SyncState { loading, ready, offline, failed }

typedef OpenCatalog = Future<CatalogRepository> Function();

class ExplorerModel extends ChangeNotifier {
  ExplorerModel(this._open);

  final OpenCatalog _open;
  CatalogRepository? _repository;
  final sync = ValueNotifier(SyncState.ready);
  final _hearts = <String, ValueNotifier<bool>>{};
  final _writing = <String>{};
  Timer? _debounce;
  bool _disposed = false;
  String _search = '';
  CatalogFilter _filter = CatalogFilter();
  CatalogOptions? _options;
  final _rows = <CatalogChart>[];
  static const pageSize = 50;
  bool _more = false;
  int _generation = 0;
  bool _readFailed = false;

  CatalogOptions? get options => _options;
  CatalogOptions optionsFor(CatalogServer server) => server == _filter.server
      ? _options!
      : _repository!.options(server: server);
  CatalogFilter get filter => _filter;
  int get length => _rows.length;
  CatalogChart operator [](int index) => _rows[index];
  bool get hasMore => _more;
  int get generation => _generation;
  bool get readFailed => _readFailed;

  Future<void> refresh() async {
    if (_disposed || sync.value == SyncState.loading) return;
    sync.value = SyncState.loading;
    try {
      if (_repository == null) {
        final db = await _open();
        if (_disposed) {
          await db.close();
          return;
        }
        _repository = db;
        if (db.hasSnapshot) _reload(optionsChanged: true);
      }
      final result = await _repository!.refresh();
      if (_disposed) return;
      if (result.status == CatalogRefreshStatus.updated) {
        _reload(optionsChanged: true);
      }
      sync.value = result.status == CatalogRefreshStatus.failed
          ? _failureState
          : SyncState.ready;
    } catch (_) {
      if (!_disposed) sync.value = _failureState;
    }
  }

  SyncState get _failureState =>
      _options == null ? SyncState.failed : SyncState.offline;

  void search(String text) {
    _search = text;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => apply(_filter));
  }

  void apply(CatalogFilter next, {bool? favoritesOnly}) {
    _debounce?.cancel();
    final changed = next.server != _filter.server;
    _filter = CatalogFilter(
      server: next.server,
      search: _search,
      favoritesOnly: favoritesOnly ?? next.favoritesOnly,
      level: next.level,
      minInternalLevel: next.minInternalLevel,
      maxInternalLevel: next.maxInternalLevel,
      difficulties: next.difficulties,
      type: next.type,
      version: next.version,
      tagIds: next.tagIds,
    );
    _reload(optionsChanged: changed);
  }

  void _reload({bool optionsChanged = false}) {
    _generation++;
    _rows.clear();
    _more = true;
    try {
      if (optionsChanged || _options == null) {
        _options = _repository!.options(server: _filter.server);
      }
    } catch (_) {
      _options = null;
      _readFailed = true;
      notifyListeners();
      return;
    }
    loadMore(_generation);
  }

  void retryRead() => _reload(optionsChanged: true);

  // SQLite reads are synchronous. Reject queued list callbacks from old pages.
  void loadMore(int generation) {
    if (_disposed || generation != _generation || !_more) return;
    try {
      final page = _repository!.query(
        filter: _filter, limit: pageSize, offset: _rows.length,
      );
      _rows.addAll(page);
      _more = page.length == pageSize;
      _readFailed = false;
    } catch (_) {
      _readFailed = true;
    }
    notifyListeners();
  }

  ValueListenable<bool> favorite(CatalogChart chart) => _hearts.putIfAbsent(
    chart.songId, () => ValueNotifier(chart.isFavorite),
  );

  Future<bool> toggle(CatalogChart chart) async {
    final id = chart.songId;
    if (_disposed || !_writing.add(id)) return true;
    final heart = _hearts.putIfAbsent(id, () => ValueNotifier(chart.isFavorite));
    heart.value = !heart.value;
    try {
      await _repository!.setFavorite(id, heart.value);
      if (!_disposed && _filter.favoritesOnly) _reload();
      return true;
    } catch (_) {
      if (!_disposed) heart.value = !heart.value;
      return false;
    } finally {
      _writing.remove(id);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    for (final heart in _hearts.values) {
      heart.dispose();
    }
    sync.dispose();
    unawaited(_repository?.close());
    super.dispose();
  }
}