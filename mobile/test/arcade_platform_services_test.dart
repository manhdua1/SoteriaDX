import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:soteria_dx/data/services/arcade_directions.dart';
import 'package:soteria_dx/data/services/arcade_location.dart';
import 'package:soteria_dx/domain/models/arcade.dart';
import 'package:url_launcher/url_launcher.dart';

class _LocationPlatform extends GeolocatorPlatform {
  bool enabled = true;
  LocationPermission checked = LocationPermission.denied;
  LocationPermission requested = LocationPermission.whileInUse;
  int permissionRequests = 0;
  int fixRequests = 0;
  LocationSettings? settings;
  Future<Position>? fix;

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<LocationPermission> checkPermission() async => checked;

  @override
  Future<LocationPermission> requestPermission() async {
    permissionRequests++;
    return requested;
  }

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    fixRequests++;
    settings = locationSettings;
    return fix ?? Future.value(Position(
      latitude: 10, longitude: 106, timestamp: DateTime.utc(2026),
      accuracy: 1, altitude: 0, altitudeAccuracy: 0, heading: 0,
      headingAccuracy: 0, speed: 0, speedAccuracy: 0,
    ));
  }
}

Matcher _failure(ArcadeLocationFailure failure) => throwsA(
  isA<ArcadeLocationException>().having((error) => error.failure, 'failure', failure),
);

void main() {
  test('location requests a bounded one-shot fix only when called', () async {
    final platform = _LocationPlatform();
    final service = GeolocatorArcadeLocation(platform: platform);
    expect(platform.permissionRequests, 0);
    expect(platform.fixRequests, 0);
    final point = await service.locate();
    expect(platform.permissionRequests, 1);
    expect(platform.fixRequests, 1);
    expect(platform.settings?.timeLimit, service.fixTimeout);
    expect(point.latitude, 10);
    expect(point.longitude, 106);
  });

  test('disabled, denied and permanently denied do not request a fix', () async {
    final platform = _LocationPlatform()..enabled = false;
    final service = GeolocatorArcadeLocation(platform: platform);
    await expectLater(service.locate(), _failure(ArcadeLocationFailure.disabled));
    expect(platform.permissionRequests, 0);
    platform.enabled = true;
    platform.requested = LocationPermission.denied;
    await expectLater(service.locate(), _failure(ArcadeLocationFailure.denied));
    platform.checked = LocationPermission.deniedForever;
    await expectLater(service.locate(), _failure(ArcadeLocationFailure.deniedForever));
    expect(platform.permissionRequests, 1);
    expect(platform.fixRequests, 0);
  });

  test('a stalled fix reports timeout without requesting permission again', () async {
    final platform = _LocationPlatform()
      ..checked = LocationPermission.whileInUse
      ..fix = Completer<Position>().future;
    final service = GeolocatorArcadeLocation(
      platform: platform, fixTimeout: const Duration(milliseconds: 5),
    );
    await expectLater(service.locate(), _failure(ArcadeLocationFailure.timedOut));
    expect(platform.permissionRequests, 0);
  });

  test('directions retries the Google Maps HTTPS URL with browser allowed', () async {
    final modes = <LaunchMode>[];
    final directions = ArcadeDirections(launch: (uri, mode) async {
      expect(uri.scheme, 'https');
      expect(uri.host, 'www.google.com');
      expect(uri.path, '/maps/dir/');
      expect(uri.queryParameters, {'api': '1', 'destination': '10.0,106.0'});
      modes.add(mode);
      if (mode == LaunchMode.externalNonBrowserApplication) {
        throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
      }
      return true;
    });
    final venue = ArcadeVenue(id: 'a', name: 'A', installations: []);
    expect(await directions.open(venue), ArcadeDirectionsResult.missingCoordinates);
    expect(modes, isEmpty);
    final mapped = ArcadeVenue(id: 'b', name: 'B', installations: [], point: ArcadePoint(10, 106));
    expect(await directions.open(mapped), ArcadeDirectionsResult.opened);
    expect(modes, [LaunchMode.externalNonBrowserApplication, LaunchMode.externalApplication]);
    expect(await ArcadeDirections(launch: (_, _) async => false).open(mapped),
        ArcadeDirectionsResult.unavailable);
  });
}