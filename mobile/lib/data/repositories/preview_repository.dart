import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../engine/preview/simai_compiler.dart';
import '../services/preview_cache.dart';

export '../../engine/preview/preview_timeline.dart';

enum PreviewFailureKind { invalidChart, absent, unavailable, timeout }

sealed class PreviewResult {
  const PreviewResult();
}

final class PreviewReady extends PreviewResult {
  const PreviewReady(this.timeline, {this.staleBecause});

  final PreviewTimeline timeline;

  /// Null for a validated 200 or 304; otherwise the refresh failure.
  final PreviewFailureKind? staleBecause;
}

final class PreviewFailure extends PreviewResult {
  const PreviewFailure(this.kind);

  final PreviewFailureKind kind;
}

/// Call [load] on a preview tap, not at startup or while listing charts.
final class PreviewRepository {
  PreviewRepository._(
    this._origin,
    this._cache,
    this._client,
    this._ownsClient,
    this._requestTimeout,
  );

  final Uri? _origin;
  final PreviewCache _cache;
  final http.Client _client;
  final bool _ownsClient;
  final Duration _requestTimeout;
  final _inFlight = <String, Future<PreviewResult>>{};
  Future<void>? _closing;

  static final _chartIdPattern = RegExp(
    r'^dsht_[23456789abcdefghjkmnpqrstvwxyz]{10}$',
  );
  static final _etagPattern = RegExp(r'^(?:W/)?"[\x21\x23-\x7e\x80-\xff]*"$');
  static const _maxBytes = 1024 * 1024;

  /// [endpoint] is an origin and overrides `PREVIEW_BASE_URL`. Without either,
  /// debug uses the local Worker and all other builds have previews disabled.
  /// Opening the repository performs no HTTP requests; an injected client is
  /// caller-owned. The timeout covers the HTTP headers and body together.
  static Future<PreviewRepository> open({
    Uri? endpoint,
    String? databasePath,
    http.Client? client,
    Duration requestTimeout = const Duration(seconds: 2),
  }) async {
    const configured = String.fromEnvironment('PREVIEW_BASE_URL');
    final origin =
        endpoint ??
        (configured.isNotEmpty
            ? Uri.parse(configured)
            : kDebugMode
            ? Uri.parse('http://127.0.0.1:8787')
            : null);
    if (origin != null &&
        (!origin.hasAuthority ||
            origin.host.isEmpty ||
            origin.authority.contains('@') ||
            (origin.path.isNotEmpty && origin.path != '/') ||
            origin.hasQuery ||
            origin.hasFragment ||
            !(origin.scheme == 'https' ||
                (kDebugMode &&
                    origin.scheme == 'http' &&
                    origin.host == '127.0.0.1')))) {
      throw ArgumentError(
        'Preview endpoint must be an HTTPS origin or debug loopback.',
      );
    }
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError('Preview request timeout must be positive.');
    }
    final path =
        databasePath ??
        p.join(
          (await getApplicationSupportDirectory()).path,
          'previews.sqlite',
        );
    final cache = PreviewCache.open(path);
    return PreviewRepository._(
      origin?.replace(path: '/'),
      cache,
      client ?? http.Client(),
      client == null,
      requestTimeout,
    );
  }

  /// Revalidates the local entry for this Worker sheet ID. A confirmed 404
  /// evicts it; failed refreshes fall back only to a locally validated chart.
  /// Concurrent taps for the same ID share one operation.
  Future<PreviewResult> load(String chartId) {
    if (_closing != null) throw StateError('Preview repository is closed');
    if (chartId.length != 15 || !_chartIdPattern.hasMatch(chartId)) {
      return Future.value(
        const PreviewFailure(PreviewFailureKind.invalidChart),
      );
    }
    final origin = _origin;
    if (origin == null) {
      return Future.value(const PreviewFailure(PreviewFailureKind.unavailable));
    }
    return _inFlight.putIfAbsent(
      chartId,
      () => _load(origin, chartId).whenComplete(() {
        _inFlight.remove(chartId);
      }),
    );
  }

  Future<PreviewResult> _load(Uri origin, String chartId) async {
    try {
      final scope = origin.toString();
      final cached = _cache.read(scope, chartId);
      final etag = cached != null && _validEtag(cached.etag)
          ? cached.etag
          : null;
      // A 304 is useful only if this compiler can still read the stored body.
      final timeline = etag == null
          ? null
          : await _decode(chartId, cached!.payload);
      final validator = timeline == null ? null : etag;

      PreviewResult fallback(PreviewFailureKind kind) => timeline == null
          ? PreviewFailure(kind)
          : PreviewReady(timeline, staleBecause: kind);

      try {
        final response = await _fetch(
          origin.resolve('api/v1/previews/$chartId'),
          validator,
        );
        switch (response.status) {
          case 404:
            _cache.remove(scope, chartId);
            return const PreviewFailure(PreviewFailureKind.absent);
          case 304:
            if (timeline != null && response.etag == validator) {
              return PreviewReady(timeline);
            }
            return fallback(PreviewFailureKind.unavailable);
          case 200:
            final body = response.body;
            final tag = response.etag;
            if (body == null || tag == null || !_validEtag(tag)) {
              return fallback(PreviewFailureKind.invalidChart);
            }
            final replacement = await _decode(chartId, body);
            if (replacement == null) {
              return fallback(PreviewFailureKind.invalidChart);
            }
            _cache.write(scope, chartId, (payload: body, etag: tag));
            return PreviewReady(replacement);
          case 400:
            return fallback(PreviewFailureKind.invalidChart);
          default:
            return fallback(PreviewFailureKind.unavailable);
        }
      } on TimeoutException {
        return fallback(PreviewFailureKind.timeout);
      } on http.ClientException {
        return fallback(PreviewFailureKind.unavailable);
      } on IOException {
        return fallback(PreviewFailureKind.unavailable);
      }
    } on SqliteException {
      return const PreviewFailure(PreviewFailureKind.unavailable);
    }
  }

  static bool _validEtag(String value) =>
      _etagPattern.hasMatch(value) && value.endsWith('"');

  static Future<PreviewTimeline?> _decode(String chartId, Uint8List body) =>
      compute(_compilePayload, (chartId: chartId, body: body));

  Future<({int status, String? etag, Uint8List? body})> _fetch(
    Uri uri,
    String? validator,
  ) async {
    final abort = Completer<void>();
    Future<({int status, String? etag, Uint8List? body})> read() async {
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers['Accept'] = 'application/json';
      if (validator != null) request.headers['If-None-Match'] = validator;
      final response = await _client.send(request);
      final etag = response.headers['etag'];
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > _maxBytes ||
          response.headers['content-type']
                  ?.split(';')
                  .first
                  .trim()
                  .toLowerCase() !=
              'application/json') {
        response.stream.listen(null, onError: (Object _) {}).cancel().ignore();
        return (status: response.statusCode, etag: etag, body: null);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (chunk.length > _maxBytes - bytes.length) {
          return (status: 200, etag: etag, body: null);
        }
        bytes.add(chunk);
      }
      return (status: 200, etag: etag, body: bytes.takeBytes());
    }

    try {
      return await read().timeout(_requestTimeout);
    } finally {
      abort.complete();
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      await Future.wait(_inFlight.values);
    } finally {
      if (_ownsClient) _client.close();
      _cache.close();
    }
  }
}

final _checksumPattern = RegExp(r'^[a-f0-9]{64}$');

PreviewTimeline? _compilePayload(({String chartId, Uint8List body}) input) {
  if (input.body.length > PreviewRepository._maxBytes) return null;
  try {
    final payload = jsonDecode(utf8.decode(input.body));
    if (payload is! Map<String, dynamic> ||
        payload['sheetId'] != input.chartId) {
      return null;
    }
    final simai = payload['simai'];
    final bpm = payload['initialBpm'];
    final offset = payload['offsetMs'];
    final version = payload['version'];
    final checksum = payload['checksum'];
    final updated = payload['updatedAt'];
    if (simai is! String ||
        simai.trim().isEmpty ||
        bpm is! num ||
        !bpm.isFinite ||
        bpm <= 0 ||
        offset is! int ||
        offset < -9007199254740991 ||
        offset > 9007199254740991 ||
        version is! int ||
        version <= 0 ||
        version > 9007199254740991 ||
        checksum is! String ||
        checksum.length != 64 ||
        !_checksumPattern.hasMatch(checksum) ||
        updated is! String ||
        DateTime.tryParse(updated)?.toUtc().toIso8601String() != updated) {
      return null;
    }
    return compileSimai(simai, initialBpm: bpm, offsetMs: offset);
  } on FormatException {
    return null;
  } on SimaiCompileError {
    return null;
  }
}
