import 'dart:math' as math;
import 'dart:ui';

import '../engine/preview/preview_timeline.dart';

const _tau = 2 * math.pi;

Offset _point(PreviewPosition position) {
  final p = position.point;
  return Offset(p.x * 100, p.y * 100);
}

// Board units keep paths independent of layout and device pixel ratio.
List<PathMetric> previewTracks(PreviewPathLeg leg) {
  final a = _point(leg.from), b = _point(leg.to);
  final path = Path()..moveTo(a.dx, a.dy);
  void lineTo(Offset p) => path.lineTo(p.dx, p.dy);
  switch (leg.path) {
    case PreviewPath.wifi:
      final fan = Path();
      for (final delta in [-1, 0, 1]) {
        final tip = Offset.fromDirection(
          b.direction + delta * math.pi / 4,
          100,
        );
        fan.moveTo(a.dx, a.dy);
        fan.lineTo(tip.dx, tip.dy);
      }
      return fan.computeMetrics().toList();
    case PreviewPath.straight:
      lineTo(b);
    case PreviewPath.centerV:
    case PreviewPath.cornerV:
      lineTo(leg.corner == null ? Offset.zero : _point(leg.corner!));
      lineTo(b);
    case PreviewPath.shortestArc:
    case PreviewPath.leftArc:
    case PreviewPath.rightArc:
      var sweep = (b.direction - a.direction) % _tau;
      if (sweep == 0) sweep = _tau;
      final left = leg.path == PreviewPath.shortestArc
          ? sweep > math.pi
          : (leg.path == PreviewPath.leftArc) == (a.dy < 0);
      if (left) sweep = sweep == _tau ? -_tau : sweep - _tau;
      _arc(path, Offset.zero, 100, a.direction, sweep);
    case PreviewPath.zigS:
    case PreviewPath.zigZ:
      // The two inner chord intersections are opposite: 7s3 via B5, B1.
      final turn = leg.path == PreviewPath.zigS ? -math.pi / 2 : math.pi / 2;
      final bend = Offset.fromDirection(a.direction + turn, 100 * math.tan(math.pi / 8));
      lineTo(bend);
      lineTo(-bend);
      lineTo(b);
    case PreviewPath.loopP:
    case PreviewPath.loopQ:
    case PreviewPath.doubleLoopP:
    case PreviewPath.doubleLoopQ:
      final wide =
          leg.path == PreviewPath.doubleLoopP ||
          leg.path == PreviewPath.doubleLoopQ;
      final clockwise =
          leg.path == PreviewPath.loopQ || leg.path == PreviewPath.doubleLoopQ;
      final sign = clockwise ? 1 : -1;
      // Side circle D3 for 1pp, reflected for qq, rotated with the start key.
      final center = wide
          ? Offset.fromDirection(
              a.direction - sign * 3 * math.pi / 8,
              100 * 99 / 207,
            )
          : Offset.zero;
      final radius = wide ? 100 * 100 / 207 : 100 * math.sin(math.pi / 8);
      double tangent(Offset point, int direction) {
        final delta = point - center;
        return delta.direction + direction * math.acos(radius / delta.distance);
      }
      final entry = tangent(a, sign);
      final exit = tangent(b, -sign);
      var turn = (sign * (exit - entry)) % _tau;
      // 1q4 is a full turn. 1pp4 and 1pp5 (and their mirrors) add a turn.
      final keys = (sign * (leg.to.index - leg.from.index)) % 8;
      if (!wide && keys == 3) turn = _tau;
      if (wide && (keys == 4 || keys == 5)) turn += _tau;
      _arc(path, center, radius, entry, sign * turn);
      lineTo(b);
  }
  return path.computeMetrics().toList();
}

void _arc(Path path, Offset center, double radius, double start, double sweep) {
  // Path.arcTo reduces sweeps modulo one revolution.
  final circle = Rect.fromCircle(center: center, radius: radius);
  final count = (sweep.abs() / math.pi).ceil();
  for (var i = 0; i < count; i++) {
    path.arcTo(circle, start + i * sweep / count, sweep / count, false);
  }
}
