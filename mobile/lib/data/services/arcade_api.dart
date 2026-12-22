import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/arcade.dart';
import 'arcade_json.dart';

abstract interface class ArcadeApi {
  Future<ArcadeJson> fetchVenues(ArcadeBounds box, {required String gameId});
  Future<ArcadeJson> fetchGames();
}

class DxRatingArcadeApi implements ArcadeApi {
  /// [baseUri] is the prefix before `/arcades`, e.g. `/api/v1`.
  /// The caller owns and closes [client].
  DxRatingArcadeApi({
    required this._client,
    Uri? baseUri,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUri = baseUri ?? Uri.https('miruku.dxrating.net', '/api/v1');

  final http.Client _client;
  final Uri _baseUri;
  final Duration timeout;

  @override
  Future<ArcadeJson> fetchGames() => _get('games');

  @override
  Future<ArcadeJson> fetchVenues(ArcadeBounds box, {required String gameId}) =>
      _get('venues', {
        'minLatitude': box.south.toString(),
        'maxLatitude': box.north.toString(),
        'minLongitude': box.west.toString(),
        'maxLongitude': box.east.toString(),
        'games': gameId,
      });

  Future<ArcadeJson> _get(String resource, [Map<String, String>? query]) async {
    final uri = _baseUri.replace(
      pathSegments: [
        ..._baseUri.pathSegments.where((segment) => segment.isNotEmpty),
        'arcades',
        resource,
      ],
      queryParameters: query ?? const {},
    );
    final response = await _client
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw ArcadeApiException(resource, response.statusCode);
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! ArcadeJson || decoded['items'] is! List) {
      throw FormatException('Invalid DXRating arcade $resource response');
    }
    return decoded;
  }
}

class ArcadeApiException implements Exception {
  const ArcadeApiException(this.resource, this.statusCode);

  final String resource;
  final int statusCode;

  @override
  String toString() => 'DXRating arcade $resource request failed ($statusCode)';
}