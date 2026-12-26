import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../engine/preview/preview_timeline.dart';
import 'style.dart';

const _gold = Color(0xffffda71);
const _coral = Color(0xffff805c);
const _ice = Color(0xff76d8ff);
const _rose = Color(0xffff92bc);
const _ink = Color(0xff101820);
const _tau = 2 * math.pi;

Offset _point(PreviewPosition position) {
  final p = position.point;
  return Offset(p.x * 100, p.y * 100);
}

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..strokeWidth = width;

// Board units keep paths independent of layout and device pixel ratio.
List<PathMetric> _tracks(PreviewPathLeg leg) {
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
      for (var i = 1; i <= 48; i++) {
        lineTo(
          Offset.fromDirection(
            a.direction + sweep * i / 48,
            100 - 9 * math.sin(math.pi * i / 48),
          ),
        );
      }
    case PreviewPath.zigS:
    case PreviewPath.zigZ:
      final bend = Offset.fromDirection(
        a.direction + math.pi / 2,
        leg.path == PreviewPath.zigS ? 32 : -32,
      );
      lineTo(a * .32 + bend);
      lineTo(b * .32 - bend);
      lineTo(b);
    case PreviewPath.loopP:
    case PreviewPath.loopQ:
    case PreviewPath.doubleLoopP:
    case PreviewPath.doubleLoopQ:
      final sign =
          leg.path == PreviewPath.loopP || leg.path == PreviewPath.doubleLoopP
          ? 1
          : -1;
      final wide =
          leg.path == PreviewPath.doubleLoopP ||
          leg.path == PreviewPath.doubleLoopQ;
      final start = a.direction + sign * math.pi / 2;
      final center = Offset.fromDirection(start, wide ? 36 : 0);
      final circle = Rect.fromCircle(center: center, radius: wide ? 46 : 33);
      path.arcTo(circle, start, sign * math.pi, false);
      path.arcTo(circle, start + sign * math.pi, sign * math.pi, false);
      lineTo(b);
  }
  return path.computeMetrics().toList();
}

class PreviewBoard extends CustomPainter {
  PreviewBoard(this.timeline, this.time, this.approachUs)
    : super(repaint: time);

  final PreviewTimeline timeline;
  final ValueNotifier<int> time;
  final int approachUs;
  final _paths = Expando<List<PathMetric>>();

  @override
  bool shouldRepaint(PreviewBoard old) =>
      timeline != old.timeline ||
      time != old.time ||
      approachUs != old.approachUs;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 238;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    const disc = Rect.fromLTRB(-110, -110, 110, 110);
    canvas.drawCircle(
      Offset.zero,
      110,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xff1b3237), _ink, Color(0xff15242c)],
        ).createShader(disc),
    );
    for (final r in [25.0, 62.0, 100.0]) {
      canvas.drawCircle(
        Offset.zero,
        r,
        _stroke(r == 100 ? const Color(0xff57737a) : line, .8),
      );
    }
    for (var i = 0; i < 8; i++) {
      final angle = (i + .5) * math.pi / 4;
      canvas.drawArc(
        disc,
        angle - .32,
        .64,
        false,
        _stroke(const Color(0xff344951), 3),
      );
      canvas.drawCircle(
        Offset.fromDirection(angle, 100),
        2,
        Paint()..color = mint,
      );
    }
    final now = time.value;
    final notes = timeline.window(now - 100000, now + approachUs);
    for (final note in notes.whereType<PreviewSlide>()) {
      _slide(canvas, note, now);
    }
    for (var i = notes.length - 1; i >= 0; i--) {
      final n = notes[i];
      final pair =
          (i > 0 && notes[i - 1].hitUs == n.hitUs) ||
          (i + 1 < notes.length && notes[i + 1].hitUs == n.hitUs);
      _head(canvas, n, now, pair);
    }
    canvas.restore();
  }

  void _head(Canvas c, PreviewNote n, int now, bool pair) {
    final touch = n.position.region != PreviewRegion.button;
    final hold = n is PreviewHold;
    final end = hold ? n.endUs : n.hitUs;
    if (now > end + 100000) return;
    final mods = n.modifiers;
    final color = mods.contains(PreviewModifier.breakNote)
        ? _coral
        : pair
        ? _gold
        : touch
        ? mint
        : n is PreviewSlide
        ? _ice
        : _rose;
    final target = _point(n.position);
    double progress(int t) => (1 - (t - now) / approachUs).clamp(0.0, 1.0);
    Offset radial(int t) => target * (.24 + .76 * progress(t));
    final p = touch ? target : radial(n.hitUs);
    final r = 2 + 5 * progress(n.hitUs);
    if (now > end) {
      final fade = (now - end) / 100000;
      c.drawCircle(
        p,
        7 + fade * 6,
        _stroke(color.withValues(alpha: 1 - fade), 1.6),
      );
      return;
    }
    if (hold && !touch) {
      c.drawLine(p, radial(end), _stroke(color, 10));
      c.drawLine(p, radial(end), _stroke(_ink, 6));
    }
    if (pair) c.drawCircle(p, r + 3, _stroke(_gold, 1));
    if (mods.contains(PreviewModifier.ex)) {
      c.drawCircle(p, r + 1.5, _stroke(Colors.white, 1.6));
    }
    if (n is PreviewSlide ||
        mods.contains(PreviewModifier.star) ||
        mods.contains(PreviewModifier.rotatingStar)) {
      _star(c, p, r * 1.35, color);
    } else if (touch) {
      for (var i = 0; i < 4; i++) {
        final dir = Offset.fromDirection(i * math.pi / 2);
        c.drawLine(
          p + dir * (15 - r),
          p + dir * (15 - 1.8 * r),
          _stroke(color, 3),
        );
      }
      c.drawCircle(p, 2, Paint()..color = color);
    } else {
      c.drawCircle(p, r, Paint()..color = _ink);
      c.drawCircle(p, r, _stroke(color, 2.6));
    }
    if (hold && (touch || now >= n.hitUs)) {
      final remaining = ((end - now) / math.max(1, end - n.hitUs)).clamp(
        0.0,
        1.0,
      );
      c.drawArc(
        Rect.fromCircle(center: p, radius: 12),
        -math.pi / 2,
        _tau * remaining,
        false,
        _stroke(color, 2.4),
      );
    }
  }

  void _slide(Canvas c, PreviewSlide slide, int now) {
    for (final branch in slide.branches) {
      for (final section in branch.sections) {
        if (now > section.endUs) continue;
        if (now < section.waitFromUs - approachUs) break;
        final duration = math.max(1, section.endUs - section.travelFromUs);
        final cursor =
            ((now - section.travelFromUs) / duration).clamp(0.0, 1.0) *
            section.legs.length;
        final active = math.min(cursor.floor(), section.legs.length - 1);
        for (var i = section.legs.length - 1; i >= active; i--) {
          final leg = section.legs[i];
          final color = leg.modifiers.contains(PreviewModifier.breakNote)
              ? _coral
              : _ice;
          final tracks = _paths[leg] ??= _tracks(leg);
          for (final track in tracks) {
            final distance = i == active ? track.length * (cursor - i) : 0.0;
            final rest = track.extractPath(distance, track.length);
            c.drawPath(rest, _stroke(color.withValues(alpha: .26), 5));
            c.drawPath(
              rest,
              _stroke(
                leg.modifiers.contains(PreviewModifier.ex)
                    ? Colors.white
                    : color,
                1,
              ),
            );
            if (now >= section.waitFromUs && i == active) {
              final point =
                  track.getTangentForOffset(distance)?.position ??
                  _point(leg.to);
              _star(c, point, 9, color);
            }
          }
          if (tracks.isEmpty && now >= section.waitFromUs && i == active) {
            _star(c, _point(leg.to), 9, color);
          }
        }
      }
    }
  }

  void _star(Canvas c, Offset p, double radius, Color color) {
    final path = Path()
      ..addPolygon([
        for (var i = 0; i < 10; i++)
          p +
              Offset.fromDirection(
                i * math.pi / 5 - math.pi / 2,
                radius * (i.isEven ? 1 : .48),
              ),
      ], true);
    c.drawPath(path, _stroke(_ink, 3));
    c.drawPath(path, Paint()..color = color);
  }
}
