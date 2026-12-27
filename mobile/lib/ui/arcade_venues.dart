import 'package:material_ui/material_ui.dart';

import '../data/services/arcade_directions.dart';
import '../domain/models/arcade.dart';
import 'arcade_model.dart';
import 'style.dart';

String _address(ArcadeVenue venue) {
  final parts = {venue.address, venue.city, venue.region, venue.countryCode}.nonNulls;
  return parts.isEmpty ? 'Address unknown' : parts.join(', ');
}

String _observed(DateTime? time) => time == null
    ? 'Unknown'
    : '${time.toLocal().toString().split('.').first} (local)';

class VenueRow extends StatelessWidget {
  const VenueRow(this.venue, this.open, {super.key, this.distance, this.saved = false});

  final ArcadeVenue venue;
  final VoidCallback open;
  final double? distance;
  final bool saved;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: open,
    title: Text(venue.name, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(_address(venue), maxLines: 2, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: quiet)),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      if (distance != null)
        Text('${distance!.toStringAsFixed(1)} km', style: label.copyWith(color: mint)),
      Icon(saved ? Icons.favorite : Icons.chevron_right,
          color: saved ? mint : quiet, size: 20),
    ]),
  );
}

class SavedArcades extends StatelessWidget {
  const SavedArcades(this.model, this.open, {super.key});

  final ArcadeModel model;
  final ValueChanged<ArcadeVenue> open;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Saved')),
    body: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: ListenableBuilder(listenable: model, builder: (context, _) {
        if (model.reading) return const CircularProgressIndicator();
        if (model.readFailed) {
          return TextButton(onPressed: model.loadSaved, child: const Text('Cannot read saved venues. Retry'));
        }
        final venues = model.saved.values.toList();
        if (venues.isEmpty) return const Text('Tap a heart to save an arcade offline.');
        return ListView.builder(
          itemCount: venues.length + 1,
          itemBuilder: (_, index) {
            if (index == 0) {
              return const Padding(padding: EdgeInsets.all(16),
                  child: Text('All regions · All games · Offline copies', style: TextStyle(color: quiet)));
            }
            final venue = venues[index - 1];
            return VenueRow(venue, () => open(venue), saved: true);
          },
        );
      }),
    ))),
  );
}

class VenueDetails extends StatefulWidget {
  const VenueDetails(this.venue, this.installations, this.model, this.directions, {super.key});

  final ArcadeVenue venue;
  final List<ArcadeInstallation> installations;
  final ArcadeModel model;
  final ArcadeDirections directions;

  @override
  State<VenueDetails> createState() => _VenueDetailsState();
}

class _VenueDetailsState extends State<VenueDetails> {
  String? error;
  bool launching = false;

  Future<void> toggle() async {
    setState(() => error = null);
    try {
      await widget.model.toggle(widget.venue);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not update Saved. Try again.');
    }
  }

  Future<void> directions() async {
    setState(() {
      launching = true;
      error = null;
    });
    var result = ArcadeDirectionsResult.unavailable;
    try {
      result = await widget.directions.open(widget.venue);
    } catch (_) {
      result = ArcadeDirectionsResult.unavailable;
    }
    if (!mounted) return;
    setState(() {
      launching = false;
      error = switch (result) {
        ArcadeDirectionsResult.opened => null,
        ArcadeDirectionsResult.missingCoordinates => 'Coordinates unavailable.',
        ArcadeDirectionsResult.unavailable => 'Cannot open Google Maps. Try the address instead.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return SafeArea(child: ListenableBuilder(listenable: model, builder: (context, _) {
      final saved = model.saved.containsKey(widget.venue.id);
      final names = {for (final g in model.games) g.id: g.name};
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(children: [
            Expanded(child: Text(widget.venue.name, style: heading)),
            if (model.readFailed)
              TextButton(onPressed: model.loadSaved, child: const Text('Retry Saved'))
            else
              IconButton(
                tooltip: saved ? 'Remove from Saved' : 'Save arcade',
                onPressed: model.reading || model.writing ? null : toggle,
                icon: Icon(saved ? Icons.favorite : Icons.favorite_border, color: mint),
              ),
          ]),
          SelectableText(_address(widget.venue), style: const TextStyle(color: quiet)),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: launching ? null : directions,
              icon: const Icon(Icons.directions), label: const Text('Google Maps directions')),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 16),
          const Text('Reports are not live.', style: TextStyle(color: quiet)),
          if (widget.installations.isEmpty) const Text('Installations unknown'),
          for (final item in widget.installations) ...[
            const Divider(height: 28),
            Text(item.gameName ?? names[item.gameId] ?? item.gameId, style: label.copyWith(color: mint)),
            const SizedBox(height: 6),
            Text('Network: ${item.network ?? 'Unknown'} · Region: ${item.region ?? 'Unknown'}'),
            if (item.machineCount != null) Text('Machines: ${item.machineCount}'),
            Text('Reported status: ${item.status ?? 'Unknown'}'),
            Text('Last observed: ${_observed(item.observedAt)}'),
          ],
        ],
      );
    }));
  }
}