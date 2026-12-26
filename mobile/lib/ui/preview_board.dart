import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../engine/preview/preview_timeline.dart';
import 'preview_metrics.dart';
import 'style.dart';

const _gold = Color(0xffffd529);
const _coral = Color(0xffff7626);
const _ice = Color(0xff76d8ff);
const _rose = Color(0xffff288b);
const _ink = Color(0xff1b1a2e);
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
  PreviewBoard(this.metrics, this.time, this.tapSpeed, this.touchSpeed)
    : approachUs = previewTravelUs(tapSpeed),
      touchApproachUs = previewTravelUs(touchSpeed),
      super(repaint: time);

  final PreviewMetrics metrics;
  PreviewTimeline get timeline => metrics.timeline;
  final ValueNotifier<int> time;
  final double tapSpeed, touchSpeed;
  final int approachUs;
  final int touchApproachUs;
  static final _paths = Expando<List<PathMetric>>();
  final _labels = <String, TextPainter>{};

  @override
  bool shouldRepaint(PreviewBoard old) =>
      timeline != old.timeline ||
      time != old.time ||
      approachUs != old.approachUs ||
      touchApproachUs != old.touchApproachUs;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide * .45 / 100;
    canvas.drawRect(Offset.zero & size, Paint()..color = _ink);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.drawCircle(Offset.zero, 100, _stroke(Colors.white, .8));
    for (var i = 0; i < 8; i++) {
      final angle = (i + .5) * math.pi / 4;
      canvas.drawCircle(
        Offset.fromDirection(angle, 100),
        2.2,
        Paint()..color = Colors.white,
      );
    }
    final now = time.value;
    final notes = timeline.window(
      now - 100000,
      now + math.max<int>(approachUs, touchApproachUs) + previewScaleUs,
    );
    for (final note in notes.whereType<PreviewSlide>()) {
      _slide(canvas, note, now);
    }
    PreviewNote? previous;
    for (final note in notes) {
      if (note.position.region != PreviewRegion.button) continue;
      final dt = note.hitUs - now;
      if (dt < 0 || dt > approachUs + previewScaleUs) continue;
      if (previous != null && previous.hitUs == note.hitUs) {
        final from = _point(previous.position).direction;
        final sweep =
            (_point(note.position).direction - from + math.pi) % _tau - math.pi;
        canvas.drawArc(
          Rect.fromCircle(
            center: Offset.zero,
            radius: 100 * previewRadius(dt, approachUs),
          ),
          from,
          sweep,
          false,
          _stroke(_gold.withValues(alpha: _scale(dt, approachUs)), .9),
        );
      }
      previous = note;
    }
    for (var i = notes.length - 1; i >= 0; i--) {
      final n = notes[i];
      final pair =
          (i > 0 && notes[i - 1].hitUs == n.hitUs) ||
          (i + 1 < notes.length && notes[i + 1].hitUs == n.hitUs);
      _head(canvas, n, now, pair);
    }
    final bpm = metrics.bpmAt(now);
    _hud(
      canvas,
      'BPM',
      bpm?.toStringAsFixed(bpm % 1 == 0 ? 0 : 1) ?? '--',
      false,
      false,
    );
    _hud(canvas, 'All', '${metrics.allAt(now)}/${metrics.total}', true, false);
    _hud(
      canvas,
      'BREAK',
      '${metrics.breaksAt(now)}/${metrics.breakTotal}',
      true,
      true,
    );
    canvas.restore();
  }

  void _hud(Canvas canvas, String name, String value, bool right, bool bottom) {
    final painter = _labels.putIfAbsent(
      name,
      () => TextPainter(textDirection: TextDirection.ltr),
    );
    if (painter.text?.toPlainText() != '$name\n$value') {
      painter.textAlign = right ? TextAlign.right : TextAlign.left;
      painter.text = TextSpan(
        style: const TextStyle(
          fontSize: 7,
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
        children: [
          TextSpan(
            text: '$name\n',
            style: TextStyle(color: bottom ? _coral : quiet, fontSize: 6),
          ),
          TextSpan(text: value),
        ],
      );
      painter.layout();
    }
    painter.paint(
      canvas,
      Offset(
        right ? 106 - painter.width : -106,
        bottom ? 106 - painter.height : -106,
      ),
    );
  }

  double _scale(int dt, int travel) =>
      ((travel + previewScaleUs - dt) / previewScaleUs).clamp(0.0, 1.0);

  void _head(Canvas c, PreviewNote n, int now, bool pair) {
    final touch = n.position.region != PreviewRegion.button;
    final hold = n is PreviewHold;
    final end = hold ? n.endUs : n.hitUs;
    final travel = touch ? touchApproachUs : approachUs;
    final dt = n.hitUs - now;
    final scale = _scale(dt, travel);
    if (now > end + 100000 || scale <= 0) return;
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
    Offset radial(int t) => target * previewRadius(t - now, travel);
    final p = touch ? target : radial(n.hitUs);
    if (now > end) {
      final fade = (now - end) / 100000;
      c.drawCircle(
        p,
        7 + fade * 6,
        _stroke(color.withValues(alpha: 1 - fade), 1.6),
      );
      return;
    }
    c.save();
    c.translate(p.dx, p.dy);
    c.scale(scale);
    final ex = mods.contains(PreviewModifier.ex);
    if (hold && !touch) {
      c.rotate(p.direction);
      final tail = -(p - radial(end)).distance;
      final body = Path()
        ..addPolygon([
          const Offset(8, -3),
          const Offset(3, -8),
          Offset(tail - 3, -8),
          Offset(tail - 8, -3),
          Offset(tail - 8, 3),
          Offset(tail - 3, 8),
          const Offset(3, 8),
          const Offset(8, 3),
        ], true);
      _outline(c, body, color, ex);
    } else if (n is PreviewSlide ||
        mods.contains(PreviewModifier.star) ||
        mods.contains(PreviewModifier.rotatingStar)) {
      _star(c, Offset.zero, 11, color);
      if (ex) c.drawCircle(Offset.zero, 13, _stroke(color, 1));
    } else if (touch) {
      final gap = 4 + 12 * (dt / travel).clamp(0.0, 1.0);
      for (var i = 0; i < 4; i++) {
        final petal = Path()
          ..moveTo(gap, 0)
          ..lineTo(gap + 5, -3.5)
          ..lineTo(gap + 5, 3.5)
          ..close();
        c.drawPath(petal, _stroke(Colors.white, ex ? 2 : 1));
        c.drawPath(petal, Paint()..color = color);
        c.rotate(math.pi / 2);
      }
    } else {
      _outline(
        c,
        Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 8)),
        color,
        ex,
      );
    }
    c.drawCircle(Offset.zero, 1.6, Paint()..color = Colors.white);
    c.restore();
    if (hold && (touch || now >= n.hitUs)) {
      final remaining = ((end - now) / math.max(1, end - n.hitUs)).clamp(
        0.0,
        1.0,
      );
      c.drawArc(
        Rect.fromCircle(center: p, radius: 13 * scale),
        -math.pi / 2,
        _tau * remaining,
        false,
        _stroke(color, 2.4),
      );
    }
  }

  void _outline(Canvas c, Path path, Color color, bool ex) {
    c.drawPath(path, _stroke(Colors.white, 6));
    c.drawPath(path, _stroke(color, 4));
    if (ex) c.drawPath(path, _stroke(Colors.white, 1.25));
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
    c.drawPath(path, _stroke(Colors.white, 2));
    c.drawPath(path, Paint()..color = color);
  }
}
