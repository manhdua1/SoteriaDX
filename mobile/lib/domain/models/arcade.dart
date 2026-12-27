import 'dart:math' as math;

const defaultArcadeGameId = 'maimai';
const _earthRadiusKm = 6371.0088;

class ArcadePoint {
  ArcadePoint(this.latitude, this.longitude) {
    _checkRange(latitude, -90, 90, 'latitude');
    _checkRange(longitude, -180, 180, 'longitude');
  }

  final double latitude;
  final double longitude;

  double distanceKmTo(ArcadePoint other) {
    final lat1 = _radians(latitude);
    final lat2 = _radians(other.latitude);
    final sinLat = math.sin((lat2 - lat1) / 2);
    final sinLon = math.sin(_radians(other.longitude - longitude) / 2);
    final a = sinLat * sinLat + math.cos(lat1) * math.cos(lat2) * sinLon * sinLon;
    return 2 * _earthRadiusKm * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
  }
}

class ArcadeBounds {
  /// West greater than east wraps across the antimeridian. Unwrapped map
  /// longitudes are accepted; a span of 360 degrees or more covers all of them.
  ArcadeBounds({
    required this.south,
    required this.north,
    required double west,
    required double east,
    }) : west = _viewportLongitude(west, east, -180),
      east = _viewportLongitude(east, west, 180) {
    _checkRange(south, -90, 90, 'south');
    _checkRange(north, south, 90, 'north');
  }

  /// Use an unclipped center and width when a map reports clipped edges.
  factory ArcadeBounds.fromCenter({
    required double south,
    required double north,
    required double longitudeCenter,
    required double longitudeWidth,
  }) {
    _checkRange(longitudeCenter, -180, 180, 'longitudeCenter');
    if (!longitudeWidth.isFinite || longitudeWidth < 0) {
      throw ArgumentError.value(longitudeWidth, 'longitudeWidth');
    }
    return ArcadeBounds(
      south: south,
      north: north,
      west: longitudeCenter - longitudeWidth / 2,
      east: longitudeCenter + longitudeWidth / 2,
    );
  }

  factory ArcadeBounds.around(ArcadePoint center, double radiusKm) {
    _checkRange(radiusKm, 0, math.pi * _earthRadiusKm, 'radiusKm');
    final angularRadius = radiusKm / _earthRadiusKm;
    final lat = _radians(center.latitude);
    final south = lat - angularRadius;
    final north = lat + angularRadius;
    if (south <= -math.pi / 2 || north >= math.pi / 2) {
      return ArcadeBounds(
        south: math.max(-90, _degrees(south)),
        north: math.min(90, _degrees(north)),
        west: -180,
        east: 180,
      );
    }
    final delta = _degrees(math.asin(math.sin(angularRadius) / math.cos(lat)));
    return ArcadeBounds(
      south: _degrees(south),
      north: _degrees(north),
      west: center.longitude - delta,
      east: center.longitude + delta,
    );
  }

  final double south;
  final double north;
  final double west;
  final double east;

  // The API requires ordered longitude bounds; split wrapped viewports.
  Iterable<ArcadeBounds> get queryBoxes sync* {
    if (west <= east) {
      yield this;
    } else {
      yield ArcadeBounds(south: south, north: north, west: west, east: 180);
      yield ArcadeBounds(south: south, north: north, west: -180, east: east);
    }
  }

  bool contains(ArcadePoint point) {
    if (point.latitude < south || point.latitude > north) return false;
    bool includes(double lon) => west <= east
        ? lon >= west && lon <= east
        : lon >= west || lon <= east;
    final lon = point.longitude;
    return includes(lon) || (lon.abs() == 180 && includes(-lon));
  }
}

double _viewportLongitude(double value, double other, double worldEdge) {
  if (!value.isFinite || !other.isFinite) {
    throw ArgumentError('Viewport longitudes must be finite');
  }
  if ((value - other).abs() >= 360) return worldEdge;
  if (value >= -180 && value <= 180) return value;
  final normalized = (value + 180) % 360 - 180;
  return normalized == -180 && value > 0 ? 180 : normalized;
}

double _radians(double degrees) => degrees * math.pi / 180;
double _degrees(double radians) => radians * 180 / math.pi;

class ArcadeGame {
  const ArcadeGame({required this.id, required this.name, this.manufacturer});

  final String id;
  final String name;
  final String? manufacturer;
}

class ArcadeInstallation {
  const ArcadeInstallation({
    required this.id,
    required this.gameId,
    this.gameName,
    this.status,
    this.region,
    this.network,
    this.observedAt,
    this.machineCount,
    this.confidence,
  });

  final String? id;
  final String gameId;
  final String? gameName;
  final String? status;
  final String? region;
  final String? network;
  final DateTime? observedAt;
  final int? machineCount;
  final double? confidence;
}

class ArcadeVenue {
  ArcadeVenue({
    required this.id,
    required this.name,
    required Iterable<ArcadeInstallation> installations,
    this.point,
    this.countryCode,
    this.address,
    this.city,
    this.region,
    this.postalCode,
    this.timezone,
    this.phone,
    this.chainId,
    this.chainName,
  }) : installations = List.unmodifiable(installations);

  final String id;
  final String name;
  final ArcadePoint? point;
  final String? countryCode;
  final String? address;
  final String? city;
  final String? region;
  final String? postalCode;
  final String? timezone;
  final String? phone;
  final String? chainId;
  final String? chainName;
  final List<ArcadeInstallation> installations;

  Iterable<ArcadeInstallation> installationsFor(String gameId) =>
      installations.where((installation) => installation.gameId == gameId);
}

class ArcadeVenueMatch {
  ArcadeVenueMatch({
    required this.venue,
    required String gameId,
    this.distanceKm,
  }) : installations = List.unmodifiable(venue.installationsFor(gameId));

  /// Full snapshot, including installations of other games.
  final ArcadeVenue venue;

  /// Installations matching the requested game only.
  final List<ArcadeInstallation> installations;
  final double? distanceKm;
}

class NearbyArcades {
  NearbyArcades({
    required this.radiusKm,
    required Iterable<ArcadeVenueMatch> matches,
  }) : matches = List.unmodifiable(matches);

  final double radiusKm;
  final List<ArcadeVenueMatch> matches;
}

void _checkRange(double value, double min, double max, String name) {
  if (!value.isFinite || value < min || value > max) {
    throw ArgumentError.value(value, name, 'Must be in [$min, $max]');
  }
}