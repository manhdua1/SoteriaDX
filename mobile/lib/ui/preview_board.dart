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
const _ink = Color(0xff080b12);
const _tau = 2 * math.pi;
final _boardFill = Paint()
  ..shader = const RadialGradient(colors: [Color(0xff172638), _ink])
      .createShader(Rect.fromCircle(center: Offset.zero, radius: 102));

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

class _SlideGeometry {
  _SlideGeometry(PreviewSlideSection section) {
    for (final leg in section.legs) {
      final tracks = _tracks(leg);
      // Fan paths run in parallel and finish together. The longest arm sets
      // the distance budget; single-track legs use their exact path length.
      final length = tracks.fold(0.0, (n, t) => math.max(n, t.length));
      legs.add((tracks: tracks, start: lengthSum, length: length));
      lengthSum += length;
    }
  }

  final legs = <({List<PathMetric> tracks, double start, double length})>[];
  double lengthSum = 0;
}

class PreviewBoard extends CustomPainter {
  PreviewBoard(
    this.metrics,
    this.time,
    this.tapSpeed,
    this.touchSpeed, {
    this.appearance = 1,
  }) : approachUs = previewTravelUs(tapSpeed),
       touchApproachUs = previewTravelUs(touchSpeed),
       super(repaint: time);

  final PreviewMetrics metrics;
  PreviewTimeline get timeline => metrics.timeline;
  final ValueNotifier<int> time;
  final double tapSpeed, touchSpeed;
  final double appearance;
  final int approachUs;
  final int touchApproachUs;
  late final scaleUs = previewGrowthUs(approachUs, appearance);
  // TOUCH approximates stationary growth then petal closure at its own speed.
  late final touchScaleUs = previewGrowthUs(touchApproachUs, appearance);
  late final lookAheadUs = math.max(
    approachUs + scaleUs,
    touchApproachUs + touchScaleUs,
  );
  static final _paths = Expando<_SlideGeometry>();
  final _labels = <String, TextPainter>{};

  @override
  bool shouldRepaint(PreviewBoard old) =>
      timeline != old.timeline ||
      time != old.time ||
      appearance != old.appearance ||
      approachUs != old.approachUs ||
      touchApproachUs != old.touchApproachUs;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide * .46 / 100;
    canvas.drawRect(Offset.zero & size, Paint()..color = _ink);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.drawCircle(Offset.zero, 102, _boardFill);
    canvas.drawCircle(Offset.zero, 96, _stroke(const Color(0xff425b70), .6));
    canvas.drawCircle(Offset.zero, 100, _stroke(const Color(0xffe2f4ff), 1.1));
    for (var i = 0; i < 8; i++) {
      final angle = (i + .5) * math.pi / 4;
      canvas.drawCircle(
        Offset.fromDirection(angle, 100),
        2.2,
        Paint()..color = Colors.white,
      );
    }
    final now = time.value;
    final notes = timeline.window(now - 100000, now + lookAheadUs);
    for (final note in notes.whereType<PreviewSlide>()) {
      _slide(canvas, note, now);
    }
    PreviewNote? previous;
    for (final note in notes) {
      if (note.position.region != PreviewRegion.button) continue;
      final dt = note.hitUs - now;
      if (dt < 0 || dt > approachUs + scaleUs) continue;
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
          _stroke(
            _gold.withValues(alpha: previewGrowth(dt, approachUs, scaleUs)),
            1.2,
          ),
        );
      }
      previous = note;
    }
    for (var i = notes.length - 1; i >= 0; i--) {
      final n = notes[i];
      // A shorter partner may already have left the interval index.
      final pair = metrics.paired.contains(n.hitUs);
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

  void _head(Canvas c, PreviewNote n, int now, bool pair) {
    final touch = n.position.region != PreviewRegion.button;
    final hold = n is PreviewHold;
    final end = hold ? n.endUs : n.hitUs;
    final travel = touch ? touchApproachUs : approachUs;
    final dt = n.hitUs - now;
    final scale = previewGrowth(dt, travel, touch ? touchScaleUs : scaleUs);
    if (now > end + 100000 || scale <= 0) return;
    final mods = n.modifiers;
    final edge = pair ? _gold : Colors.white;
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
      _outline(c, body, color, edge, ex);
    } else if (n is PreviewSlide ||
        mods.contains(PreviewModifier.star) ||
        mods.contains(PreviewModifier.rotatingStar)) {
      _star(c, Offset.zero, 11, color, edge: edge);
      if (ex) c.drawCircle(Offset.zero, 13, _stroke(color, 1));
    } else if (touch) {
      final gap = 4 + 12 * (dt / travel).clamp(0.0, 1.0);
      for (var i = 0; i < 4; i++) {
        final petal = Path()
          ..moveTo(gap, 0)
          ..lineTo(gap + 5, -3.5)
          ..lineTo(gap + 5, 3.5)
          ..close();
        c.drawPath(petal, Paint()..color = color);
        c.drawPath(petal, _stroke(edge, ex ? 2 : 1.2));
        c.rotate(math.pi / 2);
      }
    } else {
      _outline(
        c,
        Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 8)),
        color,
        edge,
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

  void _outline(Canvas c, Path path, Color color, Color edge, bool ex) {
    c.drawPath(path, _stroke(const Color(0xff030509), 8));
    c.drawPath(path, _stroke(edge, 6));
    c.drawPath(path, _stroke(color, 3.6));
    if (ex) c.drawPath(path, _stroke(Colors.white, 1.25));
  }

  void _slide(Canvas c, PreviewSlide slide, int now) {
    for (final branch in slide.branches) {
      for (final section in branch.sections) {
        if (now > section.endUs) continue;
        if (now < section.waitFromUs - approachUs) break;
        final geometry = _paths[section] ??= _SlideGeometry(section);
        if (geometry.legs.isEmpty) continue;
        final duration = math.max(1, section.endUs - section.travelFromUs);
        final cursor =
            ((now - section.travelFromUs) / duration).clamp(0.0, 1.0) *
            geometry.lengthSum;
        var active = 0;
        while (active + 1 < geometry.legs.length &&
            cursor >= geometry.legs[active + 1].start) {
          active++;
        }
        final lead = (1 - (section.waitFromUs - now) / approachUs).clamp(
          0.0,
          1.0,
        );
        final wait =
            ((now - section.waitFromUs) /
                    math.max(1, section.travelFromUs - section.waitFromUs))
                .clamp(0.0, 1.0);
        final opacity = now < section.waitFromUs
            ? .5 * lead
            : .5 + .5 * (now >= section.travelFromUs ? 1.0 : wait);
        final starRadius = now >= section.travelFromUs ? 9.0 : 9 * wait;
        for (var i = section.legs.length - 1; i >= active; i--) {
          final leg = section.legs[i];
          final color = leg.modifiers.contains(PreviewModifier.breakNote)
              ? _coral
              : _ice;
          final (:tracks, :start, :length) = geometry.legs[i];
          final fraction = i == active && length > 0
              ? ((cursor - start) / length).clamp(0.0, 1.0)
              : 0.0;
          final edge = leg.modifiers.contains(PreviewModifier.ex)
              ? Colors.white
              : color;
          for (final track in tracks) {
            final distance = track.length * fraction;
            final rest = track.extractPath(distance, track.length);
            c.drawPath(
              rest,
              _stroke(color.withValues(alpha: .22 * opacity), 5),
            );
            c.drawPath(
              rest,
              _stroke(edge.withValues(alpha: .72 * opacity), 1.2),
            );
            final arrows = _stroke(edge.withValues(alpha: opacity), 1.6);
            for (var at = 7.0; at < track.length - 2; at += 12) {
              if (at < distance) continue;
              final tangent = track.getTangentForOffset(at);
              if (tangent == null) continue;
              final p = tangent.position;
              final forward = tangent.vector;
              final wing = Offset(-forward.dy, forward.dx) * 3.5;
              c.drawLine(p - forward * 4 + wing, p, arrows);
              c.drawLine(p - forward * 4 - wing, p, arrows);
            }
            if (starRadius > 0 && i == active) {
              final point =
                  track.getTangentForOffset(distance)?.position ??
                  _point(leg.to);
              _star(c, point, starRadius, color);
            }
          }
          if (tracks.isEmpty && starRadius > 0 && i == active) {
            _star(c, _point(leg.to), starRadius, color);
          }
        }
      }
    }
  }

  void _star(
    Canvas c,
    Offset p,
    double radius,
    Color color, {
    Color edge = Colors.white,
  }) {
    final path = Path()
      ..addPolygon([
        for (var i = 0; i < 10; i++)
          p +
              Offset.fromDirection(
                i * math.pi / 5 - math.pi / 2,
                radius * (i.isEven ? 1 : .48),
              ),
      ], true);
    final edgeWidth = math.min(2.5, radius * .28);
    c.drawPath(path, _stroke(const Color(0xff030509), edgeWidth * 2));
    c.drawPath(path, Paint()..color = color);
    c.drawPath(path, _stroke(edge, edgeWidth));
  }
}
