import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:soteria_dx/data/repositories/preview_repository.dart';

void main() {
  final id = Platform.environment['PREVIEW_SMOKE_CHART_ID'];
  test(
    'local Worker cold load, conditional restart and offline restart',
    () async {
      final temp = await Directory.systemTemp.createTemp('preview-worker-');
      addTearDown(() => temp.delete(recursive: true));
      final path = '${temp.path}${Platform.pathSeparator}previews.sqlite';
      final client = _RecordingClient(http.Client());
      addTearDown(client.close);

      Future<void> load(PreviewFailureKind? stale) async {
        final repo = await PreviewRepository.open(
          databasePath: path,
          client: client,
        );
        try {
          final result = await repo.load(id!);
          // Do not print the requested ID, public headers, or any chart content.
          expect(
            result is PreviewReady && result.staleBecause == stale,
            isTrue,
          );
        } finally {
          await repo.close();
        }
      }

      await load(null);
      await load(null);
      expect(client.statuses, [200, 304]);
      client.offline = true;
      await load(PreviewFailureKind.unavailable);
      expect(client.statuses, [200, 304]);
    },
    skip: id == null
        ? 'Set PREVIEW_SMOKE_CHART_ID for a seeded local Worker.'
        : false,
  );
}

final class _RecordingClient extends http.BaseClient {
  _RecordingClient(this._inner);

  final http.Client _inner;
  final statuses = <int>[];
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline || request.url.origin != 'http://127.0.0.1:8787') {
      throw http.ClientException('Local smoke transport unavailable');
    }
    try {
      final response = await _inner.send(request);
      statuses.add(response.statusCode);
      return response;
    } on http.ClientException {
      throw http.ClientException('Local smoke transport unavailable');
    }
  }

  @override
  void close() => _inner.close();
}
