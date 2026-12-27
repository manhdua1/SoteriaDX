import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/repositories/arcade_repository.dart';
import '../data/services/arcade_api.dart';
import '../data/services/arcade_directions.dart';
import '../data/services/arcade_favorites_store.dart';
import '../data/services/arcade_location.dart';
import '../domain/models/arcade.dart';
import 'arcade_model.dart';
import 'arcade_venues.dart';
import 'style.dart';

class ArcadeMap extends StatefulWidget {
  const ArcadeMap({super.key, this.repository, this.location, this.directions,
      this.tileLayer, this.openLink});

  final ArcadeRepository? repository;
  final ArcadeLocation? location;
  final ArcadeDirections? directions;
  final Widget? tileLayer;
  final Future<bool> Function(Uri)? openLink;

  @override
  State<ArcadeMap> createState() => _ArcadeMapState();
}

class _ArcadeMapState extends State<ArcadeMap> {
  final controller = MapController();
  http.Client? client;
  late final ArcadeModel model;
  late final directions = widget.directions ?? ArcadeDirections();
  bool ready = false;
  bool tilesFailed = false;
  int tileAttempt = 0;
  late Widget tiles = widget.tileLayer ?? osmTiles();

  Widget osmTiles() {
    final attempt = ++tileAttempt;
    return TileLayer(
      key: ValueKey(attempt),
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'net.soteriadx.soteria_dx',
      maxNativeZoom: 19,
      panBuffer: 0,
      errorTileCallback: (_, _, _) {
        if (!mounted || tilesFailed || attempt != tileAttempt) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !tilesFailed && attempt == tileAttempt) {
            setState(() => tilesFailed = true);
          }
        });
      },
    );
  }

  @override
  void initState() {
    super.initState();
    final repository = widget.repository ?? ArcadeRepository(
      api: DxRatingArcadeApi(client: client = http.Client()),
      favorites: SqliteArcadeFavoritesStore(),
    );
    model = ArcadeModel(repository, widget.location ?? GeolocatorArcadeLocation())
      ..loadGames()
      ..loadSaved();
  }

  @override
  void dispose() {
    model.dispose();
    client?.close();
    controller.dispose();
    super.dispose();
  }

  void search([String? game]) {
    final bounds = controller.camera.visibleBounds;
    model.search(ArcadeBounds.fromCenter(
      south: bounds.south,
      north: bounds.north,
      longitudeCenter: bounds.longitudeCenter,
      longitudeWidth: bounds.longitudeWidth,
    ), gameId: game);
  }

  void focusNearby(ArcadePoint point) {
    final camera = controller.camera;
    final center = LatLng(point.latitude, point.longitude);
    // Fit around the fix in projected pixels, using the closest world copy.
    final origin = camera.projectAtZoom(center);
    final world = camera.getWorldWidthAtZoom();
    final size = camera.nonRotatedSize;
    var zoom = 14.0;
    for (final match in model.matches) {
      final delta = camera.projectAtZoom(_position(match)) - origin;
      final dx = math.min(delta.dx.abs(), world - delta.dx.abs());
      final ratio = math.max(dx / math.max(1, size.width / 2 - 28),
          delta.dy.abs() / math.max(1, size.height / 2 - 72));
      if (ratio > 0) zoom = math.min(zoom, camera.zoom - math.log(ratio) / math.ln2);
    }
    controller.move(center, zoom.clamp(1.0, 14.0));
  }

  void details(ArcadeVenue venue, [List<ArcadeInstallation>? items]) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * .9),
      builder: (_) => VenueDetails(venue, items ?? venue.installations, model, directions),
    );
  }

  void openMatch(ArcadeVenueMatch match) => details(match.venue, match.installations);

  void openGroup(List<ArcadeVenueMatch> group) {
    if (group.length == 1) return openMatch(group.first);
    showModalBottomSheet<void>(context: context, showDragHandle: true,
      builder: (sheet) => SafeArea(child: ListView.builder(
        shrinkWrap: true,
        itemCount: group.length,
        itemBuilder: (_, index) {
          final match = group[index];
          return VenueRow(match.venue, () {
            Navigator.pop(sheet);
            openMatch(match);
          }, distance: match.distanceKm);
        },
      )),
    );
  }

  Future<void> attribution() async {
    final uri = Uri.https('www.openstreetmap.org', '/copyright');
    try {
      if (await (widget.openLink ?? launchUrl)(uri)) return;
    } catch (_) {
      // Keep the credit accessible even without a browser.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: SelectableText('$uri')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Arcade Map', style: heading),
      titleSpacing: 0,
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.favorite_border, size: 19),
          label: const Text('Saved'),
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
            builder: (_) => SavedArcades(model, details),
          )),
        ),
      ],
    ),
    body: SafeArea(child: ListenableBuilder(listenable: model, builder: (context, _) {
      return Column(children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(children: [
            Expanded(child: DropdownButtonHideUnderline(child: DropdownButton<String>(
              value: model.game,
              isExpanded: true,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              borderRadius: BorderRadius.circular(12),
              dropdownColor: panel,
              icon: const Icon(Icons.expand_more, color: mint),
              items: [for (final game in model.games)
                DropdownMenuItem(value: game.id, child: Text(game.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis))],
              onChanged: ready ? search : null,
            ))),
            if (model.gamesFailed)
              IconButton(tooltip: 'Retry loading games', onPressed: model.loadGames,
                  icon: const Icon(Icons.refresh, color: mint)),
            TextButton.icon(onPressed: ready ? () => model.nearMe(focusNearby) : null,
                icon: const Icon(Icons.my_location, size: 18), label: const Text('Near me')),
          ]),
        ),
        Expanded(child: LayoutBuilder(builder: (_, box) {
          final wide = box.maxWidth >= 740 || (box.maxHeight < 390 && box.maxWidth >= 500);
          return Flex(direction: wide ? Axis.horizontal : Axis.vertical, children: [
            Expanded(flex: 3, child: map()),
            Expanded(flex: 2, child: results()),
          ]);
        })),
      ]);
    })),
  );

  Widget map() => Stack(fit: StackFit.expand, children: [
    FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: const LatLng(10.7769, 106.7009),
        initialZoom: 12,
        minZoom: 1,
        maxZoom: 19,
        backgroundColor: panel,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onMapReady: () {
          if (!mounted || ready) return;
          ready = true;
          search();
        },
      ),
      children: [
        tiles,
        _VenueMarkers(model.matches, openGroup),
      ],
    ),
    Positioned(top: 8, left: 8, right: 8, child: Center(child: FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: panel, foregroundColor: mint, elevation: 4),
      onPressed: ready ? () => search() : null,
      icon: const Icon(Icons.search, size: 19),
      label: const Text('Search this area'),
    ))),
    Positioned(bottom: 0, right: 0, left: 0, child: Align(alignment: Alignment.bottomRight,
      child: Material(color: panel, child: Semantics(link: true, child: InkWell(
        onTap: attribution,
        child: const Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Text('© OpenStreetMap contributors', style: TextStyle(
              fontSize: 12, decoration: TextDecoration.underline))),
      ))),
    )),
  ]);

  Widget results() {
    final count = model.matches.length;
    final area = model.radius == null ? 'Map area' : 'Within ${model.radius!.round()} km · Straight-line';
    return ListView.builder(
      key: ValueKey((model.matches, model.loading, tilesFailed)),
      itemCount: count + 1,
      itemBuilder: (_, index) {
        if (index == 0) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (model.loading) const LinearProgressIndicator(),
            Padding(padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$area · $count', style: label.copyWith(color: mint)),
                if (tilesFailed)
                  TextButton(onPressed: () => setState(() {
                    tilesFailed = false;
                    tiles = osmTiles();
                  }), child: const Text('Map tiles unavailable. Retry map')),
                if (model.message != null) Text(model.message!),
                if (model.retry != null) TextButton(onPressed: model.retry, child: const Text('Retry')),
                if (!model.loading && count == 0 && model.message == null)
                  const Text('No arcades found. Move the map or change games.'),
              ]),
            ),
          ]);
        }
        final match = model.matches[index - 1];
        return Column(children: [
          const Divider(height: 1),
          VenueRow(match.venue, () => openMatch(match), distance: match.distanceKm,
              saved: model.saved.containsKey(match.venue.id)),
        ]);
      },
    );
  }
}

LatLng _position(ArcadeVenueMatch match) {
  final point = match.venue.point!;
  return LatLng(point.latitude, point.longitude);
}

class _VenueMarkers extends StatelessWidget {
  const _VenueMarkers(this.matches, this.open);
  final List<ArcadeVenueMatch> matches;
  final ValueChanged<List<ArcadeVenueMatch>> open;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final center = camera.projectAtZoom(camera.center);
    final world = camera.getWorldWidthAtZoom();
    final size = camera.nonRotatedSize;
    final cells = <(int, int), List<ArcadeVenueMatch>>{};
    for (final match in matches) {
      final delta = camera.projectAtZoom(_position(match)) - center;
      final x = (delta.dx + world / 2) % world - world / 2;
      if (x.abs() > size.width / 2 + 24 || delta.dy.abs() > size.height / 2 + 24) continue;
      final cell = ((x / 52).round(), (delta.dy / 52).round());
      (cells[cell] ??= []).add(match);
    }
    return MarkerLayer(markers: [
      for (final group in cells.values)
        Marker(point: _position(group.first), width: 48, height: 48,
          child: Semantics(button: true, label: group.length == 1
              ? group.first.venue.name : '${group.length} arcades',
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => open(group),
              child: Center(child: Material(color: panel, elevation: 4, shape: const CircleBorder(),
                child: SizedBox.square(dimension: 36, child: Center(child: group.length == 1
                    ? const Icon(Icons.sports_esports, color: mint, size: 21)
                    : FittedBox(child: Text('${group.length}', style: label.copyWith(color: mint))))),
              )),
            ),
          ),
        ),
    ]);
  }
}