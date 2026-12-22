import '../../domain/models/arcade.dart';

typedef ArcadeJson = Map<String, dynamic>;

Iterable<ArcadeJson> arcadeObjects(Object? value) =>
    value is List ? value.whereType<ArcadeJson>() : const [];

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

ArcadeGame? arcadeGameFromJson(ArcadeJson json) {
  final id = _text(json['id']);
  if (id == null) return null;
  return ArcadeGame(
    id: id,
    name: _text(json['name']) ?? id,
    manufacturer: _text(json['manufacturer']),
  );
}

ArcadeVenue? arcadeVenueFromJson(
  ArcadeJson json, {
  Map<String, String> chains = const {},
}) {
  final id = _text(json['id']);
  if (id == null) return null;
  final latitude = _number(json['latitude']);
  final longitude = _number(json['longitude']);
  final chainId = _text(json['chainId']);
  return ArcadeVenue(
    id: id,
    name: _text(json['name']) ?? id,
    point: latitude != null &&
            longitude != null &&
            latitude.abs() <= 90 &&
            longitude.abs() <= 180
        ? ArcadePoint(latitude, longitude)
        : null,
    address: _text(json['address']),
    countryCode: _text(json['countryCode']),
    city: _text(json['city']),
    region: _text(json['region']),
    postalCode: _text(json['postalCode']),
    timezone: _text(json['timezone']),
    phone: _text(json['phone']),
    chainId: chainId,
    chainName: _text(json['chainName']) ?? chains[chainId],
    installations: arcadeObjects(json['installations'])
        .map(_installationFromJson)
        .nonNulls,
  );
}

ArcadeInstallation? _installationFromJson(ArcadeJson json) {
  final gameId = _text(json['gameId']);
  if (gameId == null) return null;
  final observedAt = _text(json['observedAt']);
  final count = json['machineCount'];
  return ArcadeInstallation(
    id: _text(json['id']),
    gameId: gameId,
    gameName: _text(json['gameName']),
    status: _text(json['status']),
    region: _text(json['region']),
    network: _text(json['network']),
    observedAt: observedAt == null ? null : DateTime.tryParse(observedAt),
    machineCount: count is int && count >= 0 ? count : null,
    confidence: _number(json['confidence']),
  );
}

ArcadeJson arcadeVenueToJson(ArcadeVenue venue) => {
  'id': venue.id,
  'name': venue.name,
  'latitude': venue.point?.latitude,
  'longitude': venue.point?.longitude,
  'address': venue.address,
  'countryCode': venue.countryCode,
  'city': venue.city,
  'region': venue.region,
  'postalCode': venue.postalCode,
  'timezone': venue.timezone,
  'phone': venue.phone,
  'chainId': venue.chainId,
  'chainName': venue.chainName,
  'installations': [
    for (final installation in venue.installations)
      {
        'id': installation.id,
        'gameId': installation.gameId,
        'gameName': installation.gameName,
        'status': installation.status,
        'region': installation.region,
        'network': installation.network,
        'observedAt': installation.observedAt?.toIso8601String(),
        'machineCount': installation.machineCount,
        'confidence': installation.confidence,
      },
  ],
};