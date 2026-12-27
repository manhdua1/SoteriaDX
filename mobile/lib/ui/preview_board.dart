import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../engine/preview/preview_timeline.dart';
import 'preview_metrics.dart';
import 'preview_skin.dart';
import 'preview_tracks.dart';
import 'style.dart';

const _gold = Color(0xffffd529);
const _coral = Color(0xffff7626);
const _ice = Color(0xff76d8ff);
const _rose = Color(0xffff4799);
const _ink = Color(0xff080b12);
const _keyline = Color(0xff030509);
const _tau = 2 * math.pi;
// Judgment radius is 207 pixels on the 466-pixel reference field.
const _fieldRadius = 100 * 233 / 207;
const _sparkUs = 180000;
const _finishUs = 300000;
final _tapShape = Path()
  ..addRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTRB(-6.5, -12, 6.5, 12),
      const Radius.circular(6.5),
    ),
  );
final _touchHoldCore = Path()
  ..addPolygon(const [
    Offset(0, -3),
    Offset(3, 0),
    Offset(0, 3),
    Offset(-3, 0),
  ], true);
final _boardFill = Paint()..color = const Color(0xff19191b);
final _rimLine = _stroke(Colors.white, 1);
final _targets = Paint()..color = Colors.white;
final _hex = Path()
  ..addPolygon([
    for (var i = 0; i < 6; i++) Offset.fromDirection(i * _tau / 6, 1),
  ], true);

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

class _SlideGeometry {
  _SlideGeometry(PreviewSlideSection section) {
    for (final leg in section.legs) {
      final tracks = previewTracks(leg);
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
    this.skin,
  }) : approachUs = previewTravelUs(tapSpeed),
       touchApproachUs = previewTravelUs(touchSpeed),
       super(repaint: time);

  final PreviewMetrics metrics;
  final PreviewSkin? skin;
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

  @override
  bool shouldRepaint(PreviewBoard old) =>
      skin != old.skin ||
      timeline != old.timeline ||
      time != old.time ||
      appearance != old.appearance ||
      approachUs != old.approachUs ||
      touchApproachUs != old.touchApproachUs;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / (2 * _fieldRadius);

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    _field(canvas);
    final now = time.value;
    final notes = timeline.window(now - _finishUs, now + lookAheadUs);
    for (final note in notes.whereType<PreviewSlide>()) {
      _slide(canvas, note, now);
    }
    PreviewNote? previous;
    for (final note in notes) {
      if (note.position.region != PreviewRegion.button) continue;
      final dt = note.hitUs - now;
      if (dt < 0 || dt > approachUs + scaleUs) continue;
      final sprites = skin;
      final radius = 100 * previewRadius(dt, approachUs);
      final growth = previewGrowth(dt, approachUs, scaleUs);
      if (sprites != null) {
        final guide = note.modifiers.contains(PreviewModifier.breakNote)
            ? 'break'
            : metrics.paired.contains(note.hitUs)
            ? 'each'
            : note is PreviewSlide
            ? 'slide'
            : 'normal';
        sprites.guide(
          canvas,
          guide,
          _point(note.position).direction,
          radius,
          growth,
        );
      }
      if (previous != null && previous.hitUs == note.hitUs) {
        final from = _point(previous.position).direction;
        final sweep =
            (_point(note.position).direction - from + math.pi) % _tau - math.pi;
        if (sprites != null) {
          sprites.eachLine(canvas, from, sweep, radius, growth);
        } else {
          canvas.drawArc(
            Rect.fromCircle(center: Offset.zero, radius: radius),
            from,
            sweep,
            false,
            _stroke(_gold.withValues(alpha: growth), 1.2),
          );
        }
      }
      previous = note;
    }
    for (var i = notes.length - 1; i >= 0; i--) {
      final n = notes[i];
      // A shorter partner may already have left the interval index.
      final pair = metrics.paired.contains(n.hitUs);
      _head(canvas, n, now, pair);
    }
    for (final note in notes) {
      final hit = note is PreviewHold ? note.endUs : note.hitUs;
      final elapsed = now - hit;
      if (elapsed > 0 && elapsed < _sparkUs) {
        _spark(canvas, _point(note.position), elapsed / _sparkUs);
      }
      if (note is PreviewSlide && skin != null) {
        for (final branch in note.branches) {
          final age = now - branch.endUs;
          if (age < 0 || age >= _finishUs) continue;
          final section = branch.sections.last;
          final geometry = _paths[section] ??= _SlideGeometry(section);
          if (geometry.legs.isEmpty) continue;
          final tracks = geometry.legs.last.tracks;
          if (tracks.isEmpty) continue;
          final track = tracks[tracks.length ~/ 2];
          final tip = track.getTangentForOffset(track.length);
          if (tip != null) {
            skin!.finish(canvas, tip.position, tip.vector, age / _finishUs);
          }
        }
      }
    }
    canvas.restore();
  }

  void _field(Canvas c) {
    c.drawCircle(Offset.zero, _fieldRadius, _boardFill);
    c.drawCircle(Offset.zero, 100, _rimLine);
    for (var i = 0; i < 8; i++) {
      c.drawCircle(
        Offset.fromDirection((i + .5) * _tau / 8, 100),
        6 * 100 / 207,
        _targets,
      );
    }
  }

  void _spark(Canvas c, Offset p, double t) {
    final line = _stroke(_gold.withValues(alpha: 1 - t), 1);
    final glint = Paint()
      ..color = const Color(0xfffff58a).withValues(alpha: 1 - t);
    c.save();
    c.translate(p.dx, p.dy);
    c.rotate(p.direction + t * .35);
    final radius = 7 + 8 * t;
    c.save();
    c.scale(radius);
    line.strokeWidth = 1 / radius;
    c.drawPath(_hex, line);
    c.restore();
    for (var i = 0; i < 6; i++) {
      c.rotate(_tau / 6);
      c.save();
      c.translate(radius + i % 3 * 2, 0);
      c.scale((1 - t) * (i.isEven ? 2.3 : 1.4));
      c.drawPath(_hex, glint);
      c.restore();
    }
    c.restore();
  }

  void _head(Canvas c, PreviewNote n, int now, bool pair) {
    final touch = n.position.region != PreviewRegion.button;
    final hold = n is PreviewHold;
    final end = hold ? n.endUs : n.hitUs;
    final travel = touch ? touchApproachUs : approachUs;
    final dt = n.hitUs - now;
    final scale = previewGrowth(dt, travel, touch ? touchScaleUs : scaleUs);
    if (now > end || scale <= 0) return;
    final mods = n.modifiers;
    final edge = pair ? _gold : Colors.white;
    final isBreak = mods.contains(PreviewModifier.breakNote);
    final color = isBreak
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

    c.save();
    c.translate(p.dx, p.dy);
    c.scale(scale);
    final ex = mods.contains(PreviewModifier.ex);
    if (skin case final sprites?) {
      final suffix = isBreak
          ? '_break'
          : pair
          ? '_each'
          : '';
      if (touch) {
        final remaining = hold
            ? ((end - now) / math.max(1, end - n.hitUs)).clamp(0.0, 1.0)
            : null;
        final closure = (dt / travel).clamp(0.0, 1.0);
        sprites.touch(c, suffix, closure, remaining);
        if (mods.contains(PreviewModifier.firework)) {
          final spark = Paint()..color = color;
          for (var i = 0; i < 4; i++) {
            c.drawCircle(
              Offset.fromDirection(
                (i + (hold ? 0 : .5)) * math.pi / 2,
                13 + 5 * closure,
              ),
              1.15,
              spark,
            );
          }
        }
      } else {
        c.rotate(p.direction + math.pi / 2);
        if (hold) {
          sprites.hold(c, suffix, (p - radial(end)).distance, dt <= 0, ex);
        } else {
          final star =
              n is PreviewSlide ||
              mods.contains(PreviewModifier.star) ||
              mods.contains(PreviewModifier.rotatingStar);
          final kind = star ? 'star' : 'tap';
          final variant = n is PreviewSlide && n.branches.length > 1
              ? '_double'
              : '';
          if (mods.contains(PreviewModifier.rotatingStar)) {
            c.rotate(-dt * _tau / 1000000);
          }
          sprites.draw(c, '$kind$variant$suffix');
          if (ex) sprites.draw(c, '$kind${variant}_ex');
        }
      }
      c.restore();
      return;
    }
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
      _noteFace(c, body, color, edge, ex);
    } else if (n is PreviewSlide ||
        mods.contains(PreviewModifier.star) ||
        mods.contains(PreviewModifier.rotatingStar)) {
      final rotating = mods.contains(PreviewModifier.rotatingStar);
      _star(c, Offset.zero, 11, color, edge: edge, ex: ex, rotating: rotating);
    } else if (touch) {
      final gap = 4 + 12 * (dt / travel).clamp(0.0, 1.0);
      _touch(
        c,
        gap,
        color,
        edge,
        ex,
        hold,
        mods.contains(PreviewModifier.firework),
      );
    } else {
      c.save();
      c.rotate(target.direction);
      _noteFace(c, _tapShape, color, edge, ex);
      c.restore();
    }
    if (isBreak) {
      // A split center mark keeps BREAK distinct even on a gold pair.
      final mark = _stroke(Colors.white, 1.4);
      c.drawLine(const Offset(-3, -1.35), const Offset(3, -1.35), mark);
      c.drawLine(const Offset(-3, 1.35), const Offset(3, 1.35), mark);
    } else if (!touch) {
      c.drawCircle(Offset.zero, 1.45, Paint()..color = Colors.white);
    }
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

  void _touch(
    Canvas c,
    double gap,
    Color color,
    Color edge,
    bool ex,
    bool hold,
    bool firework,
  ) {
    final petal = Path()
      ..moveTo(gap, 0)
      ..lineTo(gap + 4.5, -3.8)
      ..lineTo(gap + 7, -2.6)
      ..lineTo(gap + 7, 2.6)
      ..lineTo(gap + 4.5, 3.8)
      ..close();
    final outline = _stroke(_keyline, 2.8);
    final fill = Paint()..color = color;
    final trim = _stroke(edge, ex ? 1.5 : .85);
    c.save();
    for (var i = 0; i < 4; i++) {
      c.drawPath(petal, outline);
      c.drawPath(petal, fill);
      c.drawPath(petal, trim);
      if (firework) c.drawCircle(Offset(gap * .72, gap * .72), 1.15, fill);
      c.rotate(math.pi / 2);
    }
    c.restore();
    if (hold) {
      c.drawPath(_touchHoldCore, outline);
      c.drawPath(_touchHoldCore, fill);
      c.drawPath(_touchHoldCore, trim);
    } else {
      c.drawCircle(Offset.zero, 1.45, Paint()..color = edge);
    }
  }

  void _noteFace(Canvas c, Path path, Color color, Color edge, bool ex) {
    c.drawPath(path, _stroke(_keyline, 5.5));
    c.drawPath(path, Paint()..color = Color.lerp(_ink, color, .27)!);
    c.drawPath(path, _stroke(edge, 3.6));
    c.drawPath(path, _stroke(color, 2.15));
    if (ex) c.drawPath(path, _stroke(Colors.white, 1));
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
          final ex = leg.modifiers.contains(PreviewModifier.ex);
          final edge = ex ? Colors.white : color;
          if (skin case final sprites?) {
            final suffix = leg.modifiers.contains(PreviewModifier.breakNote)
                ? '_break'
                : metrics.paired.contains(slide.hitUs)
                ? '_each'
                : '';
            final fan = leg.path == PreviewPath.wifi;
            if (fan) {
              sprites.fan(
                c,
                _point(leg.from).direction,
                suffix,
                fraction,
                opacity,
              );
            }
            for (final track in tracks) {
              final distance = track.length * fraction;
              if (!fan) {
                for (var at = 7.0; at < track.length - 2; at += 9) {
                  if (at < distance) continue;
                  final tangent = track.getTangentForOffset(at);
                  if (tangent == null) continue;
                  c.save();
                  c.translate(tangent.position.dx, tangent.position.dy);
                  c.rotate(tangent.vector.direction + math.pi);
                  sprites.draw(c, 'slide$suffix', opacity: opacity);
                  c.restore();
                }
              }
              if (starRadius > 0 && i == active) {
                final tangent = track.getTangentForOffset(distance);
                final p = tangent?.position ?? _point(leg.to);
                c.save();
                c.translate(p.dx, p.dy);
                c.rotate((tangent?.vector.direction ?? 0) + math.pi / 2);
                sprites.draw(c, 'star$suffix', scale: starRadius / 9);
                if (ex) sprites.draw(c, 'star_ex', scale: starRadius / 9);
                c.restore();
              }
            }
            continue;
          }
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
            for (var at = 7.0; at < track.length - 2; at += 9) {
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
              _star(c, point, starRadius, color, ex: ex);
            }
          }
          if (tracks.isEmpty && starRadius > 0 && i == active) {
            _star(c, _point(leg.to), starRadius, color, ex: ex);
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
    bool ex = false,
    bool rotating = false,
  }) {
    final angle = rotating ? -math.pi / 4 : -math.pi / 2;
    final path = Path()
      ..addPolygon([
        for (var i = 0; i < 8; i++)
          p +
              Offset.fromDirection(
                angle + i * math.pi / 4,
                radius * (i.isEven ? 1 : .50),
              ),
      ], true);
    final edgeWidth = math.min(2.1, radius * .26);
    c.drawPath(path, _stroke(_keyline, edgeWidth * 2.25));
    c.drawPath(path, Paint()..color = color);
    c.drawPath(path, _stroke(edge, edgeWidth));
    if (ex) {
      c.drawCircle(p, radius * .43, _stroke(Colors.white, edgeWidth * .6));
    }
  }
}
