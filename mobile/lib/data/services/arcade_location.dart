import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../../domain/models/arcade.dart';

enum ArcadeLocationFailure {
  disabled,
  denied,
  deniedForever,
  timedOut,
  unavailable,
}

class ArcadeLocationException implements Exception {
  const ArcadeLocationException(this.failure, [this.cause]);

  final ArcadeLocationFailure failure;
  final Object? cause;

  @override
  String toString() => 'Arcade location failed: ${failure.name}';
}

abstract interface class ArcadeLocation {
  Future<ArcadePoint> locate();
}

class GeolocatorArcadeLocation implements ArcadeLocation {
  GeolocatorArcadeLocation({
    GeolocatorPlatform? platform,
    this.fixTimeout = const Duration(seconds: 15),
  }) : _platform = platform ?? GeolocatorPlatform.instance;

  final GeolocatorPlatform _platform;
  final Duration fixTimeout;

  @override
  Future<ArcadePoint> locate() async {
    try {
      if (!await _platform.isLocationServiceEnabled()) {
        throw const ArcadeLocationException(ArcadeLocationFailure.disabled);
      }
      var permission = await _platform.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await _platform.requestPermission();
      }
      switch (permission) {
        case LocationPermission.denied:
          throw const ArcadeLocationException(ArcadeLocationFailure.denied);
        case LocationPermission.deniedForever:
          throw const ArcadeLocationException(
            ArcadeLocationFailure.deniedForever,
          );
        case LocationPermission.unableToDetermine:
          throw const ArcadeLocationException(
            ArcadeLocationFailure.unavailable,
          );
        case LocationPermission.whileInUse:
        case LocationPermission.always:
          final position = await _platform.getCurrentPosition(
            locationSettings: LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: fixTimeout,
            ),
          ).timeout(fixTimeout);
          return ArcadePoint(position.latitude, position.longitude);
      }
    } on ArcadeLocationException {
      rethrow;
    } on TimeoutException catch (error) {
      throw ArcadeLocationException(ArcadeLocationFailure.timedOut, error);
    } on LocationServiceDisabledException catch (error) {
      throw ArcadeLocationException(ArcadeLocationFailure.disabled, error);
    } on PermissionDeniedException catch (error) {
      throw ArcadeLocationException(ArcadeLocationFailure.denied, error);
    } on Exception catch (error) {
      throw ArcadeLocationException(ArcadeLocationFailure.unavailable, error);
    } on ArgumentError catch (error) {
      throw ArcadeLocationException(ArcadeLocationFailure.unavailable, error);
    }
  }
}