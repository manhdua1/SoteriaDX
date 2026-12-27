import 'dart:math' as math;

import '../engine/preview/preview_timeline.dart';

// Community MajdataPlay approximation, in chart time, not ticker time.
int previewTravelUs(double speed) =>
    (1000000 * (71.4184491 / 30) * math.pow(speed + .9975, -.985558604))
        .round();

// Kept for the legacy timing regression test; not used by playback.
const previewScaleUs = 90000;
const previewOrigin = 1.225 / 4.8;
const previewMinAppearance = .25;
const previewMaxAppearance = 1.5;

int previewGrowthUs(int travelUs, [double appearance = 1]) =>
    (travelUs * appearance / (.265 * (4.8 - 1.225))).round();

double previewGrowth(int untilHitUs, int travelUs, int growthUs) =>
    ((travelUs + growthUs - untilHitUs) / growthUs).clamp(0.0, 1.0);

final previewPreRollUs =
    previewTravelUs(1) +
    previewGrowthUs(previewTravelUs(1), previewMaxAppearance);

double previewRadius(int untilHitUs, int travelUs) =>
    1 - (1 - previewOrigin) * (untilHitUs / travelUs).clamp(0.0, 1.0);

enum DensityKind { tap, hold, touch, slide, breakNote }

int _through(List<int> times, int now) {
  var lo = 0, hi = times.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (times[mid] <= now) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

class PreviewMetrics {
  PreviewMetrics(this.timeline) {
    for (final timing in timeline.timing) {
      _changes.add(timing.atUs);
    }
    void add(int us, DensityKind kind, bool isBreak) {
      _all.add(us);
      if (isBreak) _breaks.add(us);
      final index = (us - startUs) * bins.length ~/ (timeline.endUs - startUs);
      final bin = bins[index.clamp(0, bins.length - 1)];
      bin[(isBreak ? DensityKind.breakNote : kind).index]++;
    }

    final railStarts = <int>{};
    int? lastHit;
    for (final note in timeline.notes) {
      if (lastHit == note.hitUs) paired.add(note.hitUs);
      lastHit = note.hitUs;
      final kind = note.position.region != PreviewRegion.button
          ? DensityKind.touch
          : note is PreviewHold
          ? DensityKind.hold
          : DensityKind.tap;
      add(note.hitUs, kind, note.modifiers.contains(PreviewModifier.breakNote));
      // A shared star scores once; each complete branch has its own finish.
      if (note is PreviewSlide) {
        for (final branch in note.branches) {
          final start = branch.sections.first.travelFromUs;
          if (!railStarts.add(start)) pairedRails.add(start);
          final isBreak = branch.sections.any(
            (section) => section.legs.any(
              (leg) => leg.modifiers.contains(PreviewModifier.breakNote),
            ),
          );
          add(branch.endUs, DensityKind.slide, isBreak);
        }
      }
    }
    _all.sort();
    _breaks.sort();
  }

  final PreviewTimeline timeline;
  final paired = <int>{};
  final pairedRails = <int>{};
  // Keep seek coordinates stable across speed changes, including at speed 1.
  late final int startUs = timeline.startUs - previewPreRollUs;
  final _changes = <int>[];
  final _all = <int>[];
  final _breaks = <int>[];
  final bins = List.generate(
    112,
    (_) => List.filled(DensityKind.values.length, 0),
  );
  late final peak = bins
      .map((bin) => bin.reduce((a, b) => a + b))
      .reduce(math.max);

  int get total => _all.length;
  int get breakTotal => _breaks.length;
  int allAt(int now) => _through(_all, now);
  int breaksAt(int now) => _through(_breaks, now);
  double? bpmAt(int now) => _changes.isEmpty
      ? null
      : timeline.timing[math.max(0, _through(_changes, now) - 1)].bpm;
}
