import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

// Classic uses 100 pixels per unit and a 4.8-unit judgment radius.
const _unit = 100 / 4.8;
const _pixel = _unit / 100;
const _quarter = math.pi / 2;

class PreviewSkin {
  PreviewSkin._();
  final _images = <String, ui.Image>{};
  final _paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final _just =
      (ui.ParagraphBuilder(
              ui.ParagraphStyle(
                fontFamily: 'Roboto',
                textAlign: ui.TextAlign.center,
                fontWeight: ui.FontWeight.w900,
                fontSize: 8,
              ),
            )
            ..pushStyle(
              ui.TextStyle(
                color: const ui.Color(0xffffee55),
                shadows: const [ui.Shadow(blurRadius: 1.5)],
              ),
            )
            ..addText('JUST'))
          .build()
        ..layout(const ui.ParagraphConstraints(width: 32));

  static Future<PreviewSkin> load() async {
    final skin = PreviewSkin._();
    final names = [
      'guide_normal',
      'guide_slide',
      'guide_each',
      'guide_break',
      for (var i = 1; i <= 4; i++) 'guide_eachline$i',
      for (final suffix in ['', '_each', '_break']) 'guide_hold${suffix}_end',
      for (final base in ['tap', 'hold', 'star', 'star_double']) '${base}_ex',
      for (final suffix in ['', '_each', '_break']) ...[
        'tap$suffix',
        'hold$suffix',
        'star$suffix',
        'star_double$suffix',
        'slide$suffix',
        for (var i = 0; i < 11; i++) 'wifi${suffix}_$i',
      ],
      'touch',
      'touch_each',
      'touch_point',
      'touch_point_each',
      'touchhold_border',
      for (var i = 0; i < 4; i++) 'touchhold_$i',
    ];
    try {
      await Future.wait(
        names.map((name) async {
          final folder = name.startsWith('guide_') ? 'preview' : 'classic';
          final buffer = await rootBundle.loadBuffer(
            'assets/$folder/$name.png',
          );
          final codec = await ui.instantiateImageCodecFromBuffer(buffer);
          try {
            skin._images[name] = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
        }),
      );
      return skin;
    } catch (_) {
      skin.dispose();
      rethrow;
    }
  }

  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _just.dispose();
  }

  void draw(
    ui.Canvas c,
    String name, {
    ui.Offset center = ui.Offset.zero,
    double scale = 1,
    double opacity = 1,
  }) {
    final image = _images[name]!;
    // Scale visible edges rather than the transparent source canvases.
    if (name.startsWith('tap')) scale *= .96;
    if (name.startsWith('star')) scale *= .94;
    final rect = ui.Rect.fromCenter(
      center: center,
      width: image.width * _pixel * scale,
      height: image.height * _pixel * scale,
    );
    _paint.color = const ui.Color(0xffffffff).withValues(alpha: opacity);
    c.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect,
      _paint,
    );
  }

  static const _gold = ui.Color(0xffffcf19);
  static const _orange = ui.Color(0xffff8710);

  void guide(
    ui.Canvas c,
    String variant,
    double direction,
    double radius,
    double opacity,
  ) {
    c.save();
    c.rotate(direction + _quarter);
    draw(c, 'guide_$variant', scale: radius / 100, opacity: opacity);
    c.restore();
  }

  void eachLine(
    ui.Canvas c,
    double from,
    double sweep,
    double radius,
    double opacity,
  ) {
    final steps = (sweep.abs() / (math.pi / 4)).round();
    if (steps == 0) return;
    // Each-line sprites start at button 1 and run clockwise.
    guide(
      c,
      'eachline$steps',
      from + math.min(0.0, sweep) - math.pi / 8,
      radius,
      opacity,
    );
  }

  void hold(ui.Canvas c, String suffix, double length, bool active, bool ex) {
    // Scale the canvas so nine-patch caps retain their native pixel size.
    const pixel = _pixel * .87;
    final tail = length / pixel;
    final bounds = ui.Rect.fromLTRB(-61, -61, 61, tail + 61);
    c.save();
    c.scale(pixel);
    if (active) {
      c.drawRRect(
        ui.RRect.fromRectAndRadius(
          bounds.deflate(18),
          const ui.Radius.circular(43),
        ),
        ui.Paint()..color = const ui.Color(0x88fff6aa),
      );
    }
    _paint.color = const ui.Color(0xffffffff);
    for (final key in ['hold$suffix', if (ex) 'hold_ex']) {
      c.drawImageNine(
        _images[key]!,
        const ui.Rect.fromLTRB(0, 61, 122, 139),
        bounds,
        _paint,
      );
    }
    c.restore();
    draw(c, 'guide_hold${suffix}_end', center: ui.Offset(0, length));
  }

  void touch(ui.Canvas c, String suffix, double openness, double? remaining) {
    final each = suffix == '_each' ? '_each' : '';
    for (var i = 0; i < 4; i++) {
      c.save();
      c.rotate((remaining == null ? 0 : -1.5 * _quarter) + i * _quarter);
      draw(
        c,
        remaining == null ? 'touch$each' : 'touchhold_$i',
        center: ui.Offset(0, 3.85 + 4.83 * openness),
        scale: .92,
      );
      c.restore();
    }
    draw(c, 'touch_point$each');
    if (suffix == '_break') {
      c.drawCircle(
        ui.Offset.zero,
        3.8,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = _orange,
      );
    }
    if (remaining != null && openness == 0) {
      // Keep the diamond visible throughout the hold, including both endpoints.
      draw(c, 'touchhold_border');
      c.drawArc(
        ui.Rect.fromCircle(center: ui.Offset.zero, radius: 20),
        -_quarter,
        -2 * math.pi * remaining,
        false,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const ui.Color(0xffffce19),
      );
    }
  }

  void finish(ui.Canvas c, ui.Offset end, ui.Offset forward, double age) {
    final left = forward.dx < 0;
    final direction = left ? -forward : forward;
    // Anchor the arrow tip, keeping the lettering upright on either side.
    // Pull tangential arrivals inward so the ribbon stays inside the rim.
    final tip =
        end * (forward.dx * end.dx + forward.dy * end.dy < 32 ? .78 : .96);
    c.save();
    c.translate(tip.dx, tip.dy);
    c.rotate(direction.direction);
    final opacity = ((1 - age) * 3).clamp(0.0, 1.0);
    if (opacity < 1) {
      c.saveLayer(
        const ui.Rect.fromLTRB(-72, -16, 72, 16),
        ui.Paint()
          ..color = const ui.Color(0xffffffff).withValues(alpha: opacity),
      );
    }
    c.save();
    if (left) c.scale(-1, 1);
    final ribbon = ui.Path()
      ..addPolygon(const [
        ui.Offset.zero,
        ui.Offset(-9, -7),
        ui.Offset(-48, -7),
        ui.Offset(-43, 0),
        ui.Offset(-48, 7),
        ui.Offset(-9, 7),
      ], true);
    c.drawPath(ribbon, ui.Paint()..color = const ui.Color(0xffb74608));
    c.drawPath(
      ribbon,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _gold,
    );
    c.restore();
    c.drawParagraph(
      _just,
      ui.Offset((left ? 25 : -25) - 16, -_just.height / 2),
    );
    if (opacity < 1) c.restore();
    c.restore();
  }

  // Centers in the supplied lane-one fan prefab, converted to y-down coordinates.
  static const _fan = [
    ui.Offset(1.578, -3.894),
    ui.Offset(1.389, -3.392),
    ui.Offset(1.1561913, -2.811),
    ui.Offset(.911, -2.204),
    ui.Offset(.641, -1.597),
    ui.Offset(.329, -.841),
    ui.Offset(.017, -.113),
    ui.Offset(-.28, .61),
    ui.Offset(-.577, 1.321),
    ui.Offset(-.864, 2.05),
    ui.Offset(-1.225, 2.868),
  ];

  void fan(
    ui.Canvas c,
    double direction,
    String suffix,
    double fraction,
    double opacity,
  ) {
    c.save();
    c.rotate(direction + 3 * math.pi / 8);
    for (var i = (fraction * _fan.length).floor(); i < _fan.length; i++) {
      final p = _fan[i] * _unit;
      c.save();
      c.translate(p.dx, p.dy);
      c.scale(-1, 1);
      draw(c, 'wifi${suffix}_$i', opacity: opacity);
      c.restore();
    }
    c.restore();
  }
}
