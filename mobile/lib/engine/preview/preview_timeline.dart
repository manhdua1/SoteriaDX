import 'dart:math' as math;

enum PreviewRegion { button, a, b, c, d, e }

typedef PreviewPoint = ({double x, double y});

/// Simai positions are one-based; unqualified C uses index 0.
final class PreviewPosition {
  const PreviewPosition(this.region, this.index);

  final PreviewRegion region;
  final int index;

  /// Schematic unit-radius board, with x right and y down from the center.
  PreviewPoint get point {
    if (region == PreviewRegion.c) return (x: 0, y: 0);
    final (radius, phase) = switch (region) {
      PreviewRegion.button => (1.0, 0.5),
      PreviewRegion.a => (0.86, 0.5),
      PreviewRegion.b => (0.49, 0.5),
      PreviewRegion.d => (0.86, 0.0),
      PreviewRegion.e => (0.63, 0.0),
      PreviewRegion.c => (0.0, 0.0),
    };
    final angle = (index - 1 + phase) * math.pi / 4;
    return (x: radius * math.sin(angle), y: -radius * math.cos(angle));
  }
}

enum PreviewModifier { ex, breakNote, firework, star, rotatingStar }

enum PreviewPath {
  straight,
  shortestArc,
  leftArc,
  rightArc,
  centerV,
  cornerV,
  loopP,
  loopQ,
  doubleLoopP,
  doubleLoopQ,
  zigS,
  zigZ,
  wifi,
}

final class PreviewPathLeg {
  PreviewPathLeg(
    this.path,
    this.from,
    this.to, {
    this.corner,
    required Set<PreviewModifier> modifiers,
  }) : modifiers = Set.unmodifiable(modifiers);

  final PreviewPath path;
  final PreviewPosition from;
  final PreviewPosition to;
  final PreviewPosition? corner;
  final Set<PreviewModifier> modifiers;
}

/// Legs in one section share a travel interval; no per-leg timings are implied.
final class PreviewSlideSection {
  PreviewSlideSection({
    required this.waitFromUs,
    required this.travelFromUs,
    required this.endUs,
    required List<PreviewPathLeg> legs,
  }) : legs = List.unmodifiable(legs);

  final int waitFromUs;
  final int travelFromUs;
  final int endUs;
  final List<PreviewPathLeg> legs;
}

final class PreviewSlideBranch {
  PreviewSlideBranch(List<PreviewSlideSection> sections)
    : sections = List.unmodifiable(sections);

  final List<PreviewSlideSection> sections;
  int get endUs => sections.last.endUs;
}

sealed class PreviewNote {
  PreviewNote(
    this.hitUs,
    this.endUs,
    this.position,
    Set<PreviewModifier> modifiers,
  ) : modifiers = Set.unmodifiable(modifiers);

  final int hitUs;
  final int endUs;
  final PreviewPosition position;
  final Set<PreviewModifier> modifiers;
}

final class PreviewTap extends PreviewNote {
  PreviewTap(
    int hitUs,
    PreviewPosition position,
    Set<PreviewModifier> modifiers,
  ) : super(hitUs, hitUs, position, modifiers);

  bool get isTouch => position.region != PreviewRegion.button;
}

final class PreviewHold extends PreviewNote {
  PreviewHold(super.hitUs, super.endUs, super.position, super.modifiers);

  bool get isTouch => position.region != PreviewRegion.button;
}

final class PreviewSlide extends PreviewNote {
  PreviewSlide(
    int hitUs,
    PreviewPosition position,
    Set<PreviewModifier> modifiers,
    List<PreviewSlideBranch> branches,
  ) : branches = List.unmodifiable(branches),
      super(
        hitUs,
        branches.map((branch) => branch.endUs).reduce(math.max),
        position,
        modifiers,
      );

  /// Star branches share this note's head and hit time.
  final List<PreviewSlideBranch> branches;
}

typedef PreviewTiming = ({int atUs, double bpm, double subdivision});

final class PreviewTimeline {
  factory PreviewTimeline({
    required List<PreviewNote> notes,
    required List<PreviewTiming> timing,
    required int offsetUs,
    required int chartEndUs,
  }) {
    final indexed = notes.indexed.toList()
      ..sort((a, b) {
        final time = a.$2.hitUs.compareTo(b.$2.hitUs);
        return time != 0 ? time : a.$1.compareTo(b.$1);
      });
    return PreviewTimeline._(
      List.unmodifiable(indexed.map((item) => item.$2)),
      List.unmodifiable(timing),
      offsetUs,
      chartEndUs,
    );
  }

  PreviewTimeline._(this.notes, this.timing, this.offsetUs, this.chartEndUs) {
    _index = _IntervalIndex.build(notes, 0, notes.length);
    startUs = math.min(
      0,
      notes.isEmpty ? offsetUs : math.min(offsetUs, notes.first.hitUs),
    );
    endUs = math.max(0, math.max(chartEndUs, _index?.maxEndUs ?? chartEndUs));
  }

  /// Sorted by hit time, with source order as the tie-breaker.
  final List<PreviewNote> notes;
  final List<PreviewTiming> timing;
  final int offsetUs;
  final int chartEndUs;

  /// Playback bounds include t=0, leading rests, and tails beyond the end marker.
  late final int startUs;
  late final int endUs;
  late final _IntervalIndex? _index;

  /// First note with hitUs >= timestampUs; returns notes.length at the end.
  int seek(int timestampUs) => _bound(timestampUs, inclusive: false);

  int _bound(int timestampUs, {required bool inclusive}) {
    var low = 0;
    var high = notes.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final hitUs = notes[mid].hitUs;
      if (hitUs < timestampUs || (inclusive && hitUs == timestampUs)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// Closed interval overlap, including holds and slides started before fromUs.
  List<PreviewNote> window(int fromUs, int throughUs) {
    if (throughUs < fromUs) throw ArgumentError('Reversed preview window');
    final result = <PreviewNote>[];
    _index?.collect(notes, fromUs, _bound(throughUs, inclusive: true), result);
    return result;
  }
}

final class _IntervalIndex {
  _IntervalIndex(this.index, this.maxEndUs, this.left, this.right);

  static _IntervalIndex? build(List<PreviewNote> notes, int low, int high) {
    if (low >= high) return null;
    final mid = (low + high) ~/ 2;
    final left = build(notes, low, mid);
    final right = build(notes, mid + 1, high);
    final end = notes[mid].endUs;
    return _IntervalIndex(
      mid,
      math.max(end, math.max(left?.maxEndUs ?? end, right?.maxEndUs ?? end)),
      left,
      right,
    );
  }

  final int index;
  final int maxEndUs;
  final _IntervalIndex? left;
  final _IntervalIndex? right;

  void collect(
    List<PreviewNote> notes,
    int fromUs,
    int limit,
    List<PreviewNote> result,
  ) {
    if (maxEndUs < fromUs) return;
    left?.collect(notes, fromUs, limit, result);
    if (index >= limit) return;
    if (notes[index].endUs >= fromUs) result.add(notes[index]);
    right?.collect(notes, fromUs, limit, result);
  }
}
