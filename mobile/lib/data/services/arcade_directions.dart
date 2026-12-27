import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/models/arcade.dart';

enum ArcadeDirectionsResult { opened, missingCoordinates, unavailable }

class ArcadeDirections {
  ArcadeDirections({Future<bool> Function(Uri uri, LaunchMode mode)? launch})
    : _launch = launch ?? ((uri, mode) => launchUrl(uri, mode: mode));

  final Future<bool> Function(Uri uri, LaunchMode mode) _launch;

  Future<ArcadeDirectionsResult> open(ArcadeVenue venue) async {
    final point = venue.point;
    if (point == null) return ArcadeDirectionsResult.missingCoordinates;
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${point.latitude},${point.longitude}',
    });
    // The same HTTPS link can open in a browser when no app handles it.
    for (final mode in [
      LaunchMode.externalNonBrowserApplication,
      LaunchMode.externalApplication,
    ]) {
      try {
        if (await _launch(uri, mode)) return ArcadeDirectionsResult.opened;
      } on PlatformException {
        // Try the next mode when the platform cannot handle this one.
      } on MissingPluginException {
        return ArcadeDirectionsResult.unavailable;
      }
    }
    return ArcadeDirectionsResult.unavailable;
  }
}