import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:soteria_dx/engine/preview/simai_compiler.dart';

PreviewTimeline compile(String source, {num bpm = 120, int offset = 0}) =>
    compileSimai(source, initialBpm: bpm, offsetMs: offset);

void main() {
  test('tempo and decimal grid changes apply at the current comma slot', () {
    final timeline = compile('(120){8}1,,(150.5){2.5}2,3,E', offset: -375);
    expect(timeline.notes.map((note) => note.hitUs), [-375000, 125000, 762874]);
    expect(timeline.timing, [
      (atUs: -375000, bpm: 120.0, subdivision: 8.0),
      (atUs: 125000, bpm: 150.5, subdivision: 2.5),
    ]);
    expect(timeline.startUs, -375000);
    expect(timeline.chartEndUs, 1400748);
    expect(timeline.endUs, timeline.chartEndUs);
  });

  test('fractional ticks accumulate without rounding drift', () {
    final timeline = compile('(123.45){7}${',' * 10000}1,E', bpm: 123.45);
    expect(
      timeline.notes.single.hitUs,
      (10000 * 240000000 / (123.45 * 7)).round(),
    );
  });

  test('signed offset shifts every event and playback includes t=0', () {
    final positive = compile('(120){4},1h[1:2],E', offset: 250);
    expect(positive.timing.single.atUs, 250000);
    expect(positive.notes.single.hitUs, 750000);
    expect(positive.chartEndUs, 1250000);
    expect(positive.startUs, 0);
    expect(positive.endUs, 4750000);
    final empty = compile('(120){4},E', offset: -1000);
    expect(empty.notes, isEmpty);
    expect(empty.chartEndUs, -500000);
    expect(empty.startUs, -1000000);
    expect(empty.endUs, 0);
    expect(empty.seek(0), 0);
    expect(empty.window(-1000000, 0), isEmpty);
  });

  test('fractional microseconds round once on the signed timeline', () {
    final chart = compile('(120){4000000}1,2,E', offset: -1);
    expect(chart.notes.last.hitUs, -1000); // -999.5 us
    expect(chart.chartEndUs, -999);
    expect(compile('(120){4000000}1,2,E').notes.last.hitUs, 1);
  });

  test(
    'compact digits and slash share a slot; backticks advance a grace tick',
    () {
      final timeline = compile('(120){4}12/3`45/6`7,8,E');
      expect(timeline.notes.map((note) => note.position.index), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
      ]);
      expect(timeline.notes.map((note) => note.hitUs), [
        0,
        0,
        0,
        10417,
        10417,
        10417,
        20833,
        500000,
      ]);
    },
  );

  test('touches, holds and modifiers retain type and location', () {
    final timeline = compile(
      r'(120){4}1bx/2xh[8:1]b/A3f/B2h/C1hf[4:1]/C2/D4/E8/5$$,E',
    );
    final n = timeline.notes;
    expect(n, hasLength(9));
    expect(n[0].modifiers, {PreviewModifier.breakNote, PreviewModifier.ex});
    expect(n[1], isA<PreviewHold>());
    expect(n[1].endUs, 250000);
    expect(n[1].modifiers, {PreviewModifier.breakNote, PreviewModifier.ex});
    expect((n[2] as PreviewTap).isTouch, isTrue);
    expect(n[2].position.region, PreviewRegion.a);
    expect(n[2].modifiers, {PreviewModifier.firework});
    expect(n[3].endUs, 0);
    expect((n[4] as PreviewHold).isTouch, isTrue);
    expect(n[4].endUs, 500000);
    expect(n[4].modifiers, {PreviewModifier.firework});
    expect(n[5].position.index, 2);
    expect(n[5].position.point, (x: 0.0, y: 0.0));
    expect(n[6].position.region, PreviewRegion.d);
    expect(n[7].position.region, PreviewRegion.e);
    expect(n[8].modifiers, {
      PreviewModifier.star,
      PreviewModifier.rotatingStar,
    });
  });

  test('branches share a star head; timing and geometry stay separate', () {
    final timeline = compile(
      '(120){4}1x-4>6b[8:2]-7[0.1##0.25]*w5[240#4:2]*V38[#0.75],E',
    );
    final slide = timeline.notes.single as PreviewSlide;
    expect(slide.modifiers, {PreviewModifier.ex, PreviewModifier.star});
    expect(slide.branches, hasLength(3));
    final sections = slide.branches.first.sections;
    expect(sections, hasLength(2));
    expect(sections.first.waitFromUs, 0);
    expect(sections.first.travelFromUs, 500000);
    expect(sections.first.endUs, 1000000);
    expect(
      sections.first.legs.map(
        (leg) => (leg.path, leg.from.index, leg.to.index),
      ),
      [(PreviewPath.straight, 1, 4), (PreviewPath.rightArc, 4, 6)],
    );
    expect(sections.first.legs.last.modifiers, {PreviewModifier.breakNote});
    expect(sections.last.waitFromUs, 1000000);
    expect(sections.last.travelFromUs, 1100000);
    expect(sections.last.endUs, 1350000);
    final wifi = slide.branches[1].sections.single;
    expect(wifi.legs.single.path, PreviewPath.wifi);
    expect(wifi.travelFromUs, 250000);
    expect(wifi.endUs, 750000);
    final corner = slide.branches[2].sections.single;
    expect(corner.legs.single.corner?.index, 3);
    expect(corner.legs.single.to.index, 8);
    expect(corner.endUs, 1250000);
    expect(slide.endUs, 1350000);
  });

  test('path variants remain distinct and ordinary timed continuations do not wait', () {
    final slide =
        compile('(120){4}1^2<3>4v5p6q7pp8qq1s2z3[4:1]-4[4:1],E').notes.single
            as PreviewSlide;
    final sections = slide.branches.single.sections;
    expect(sections.first.legs.map((leg) => leg.path), [
      PreviewPath.shortestArc,
      PreviewPath.leftArc,
      PreviewPath.rightArc,
      PreviewPath.centerV,
      PreviewPath.loopP,
      PreviewPath.loopQ,
      PreviewPath.doubleLoopP,
      PreviewPath.doubleLoopQ,
      PreviewPath.zigS,
      PreviewPath.zigZ,
    ]);
    expect(sections.last.travelFromUs, sections.first.endUs);
    expect(sections.last.endUs, 1500000);
  });

  test('visibility finds old tails and includes endpoints in source order', () {
    final timeline = compile('(120){4}1h[4:6]/2,3-5[4:3],4,,5/6,,E');
    expect(timeline.seek(0), 0);
    expect(timeline.seek(1), 2);
    expect(timeline.seek(2000000), 4);
    expect(timeline.seek(2000001), timeline.notes.length);
    expect(
      timeline.window(2000000, 2000000).map((note) => note.position.index),
      [1, 3, 5, 6],
    );
    expect(timeline.window(3000000, 3000000).single.position.index, 1);
    expect(timeline.window(3000001, 4000000), isEmpty);
    expect(() => timeline.window(1, 0), throwsArgumentError);
    expect(() => timeline.notes.clear(), throwsUnsupportedError);
  });

  test('indexed windows match a linear oracle after arbitrary seeks', () {
    final random = math.Random(19);
    final slots = List.generate(
      512,
      (i) => switch (i % 4) {
        0 => '1h[8:${random.nextInt(160)}]/2',
        1 => '3-5[8:${random.nextInt(128)}]',
        2 => '4`8',
        _ => '',
      },
    );
    final timeline = compile('(120){17}${slots.join(',')},E', offset: -150);
    for (var i = 0; i < 250; i++) {
      final from = random.nextInt(timeline.endUs + 1000000) - 500000;
      final through = from + random.nextInt(3000000);
      expect(
        timeline.window(from, through),
        timeline.notes
            .where((note) => note.hitUs <= through && note.endUs >= from)
            .toList(),
      );
    }
  });

  test('comments and whitespace do not consume comma slots', () {
    final timeline = compile(
      '( 120 ) { 4 } 1 || synthetic comment\r\n, E2, || end\n E\n',
    );
    expect(timeline.notes.map((note) => note.hitUs), [0, 500000]);
    expect(timeline.notes.last.position.region, PreviewRegion.e);
  });

  test('malformed and unknown input fails with typed source offsets', () {
    final cases = <(String, SimaiErrorCode)>[
      ('(121){4}1,E', SimaiErrorCode.conflictingInitialBpm),
      ('(120)1,E', SimaiErrorCode.missingSubdivision),
      ('(120){0}1,E', SimaiErrorCode.invalidSubdivision),
      ('(120){4},(0)1,E', SimaiErrorCode.invalidBpm),
      ('(120){4}9,E', SimaiErrorCode.invalidPosition),
      ('(120){4}C3,E', SimaiErrorCode.invalidPosition),
      ('(120){4}1h[4:-1],E', SimaiErrorCode.invalidDuration),
      ('(120){4}1-2,E', SimaiErrorCode.invalidDuration),
      ('(120){4}1-2[4:1]*,E', SimaiErrorCode.invalidSlide),
      (r'(120){4}C$', SimaiErrorCode.invalidModifier),
      ('(120){4}1/,E', SimaiErrorCode.invalidSeparator),
      ('(120){4}1,', SimaiErrorCode.missingTerminator),
      ('(120){4}1,E junk', SimaiErrorCode.trailingInput),
      ('(120){4}1?,E', SimaiErrorCode.unsupportedSyntax),
      ('(120){.00000000001}1,E', SimaiErrorCode.timeOutOfRange),
    ];
    for (final (source, expected) in cases) {
      expect(
        () => compile(source),
        throwsA(
          isA<SimaiCompileError>()
              .having((e) => e.code, 'code', expected)
              .having(
                (e) => e.sourceOffset,
                'source offset',
                inInclusiveRange(0, source.length),
              ),
        ),
      );
    }
    expect(
      () => compile('(120){4},E', bpm: double.nan),
      throwsA(
        isA<SimaiCompileError>().having(
          (e) => e.code,
          'code',
          SimaiErrorCode.invalidInitialBpm,
        ),
      ),
    );
    expect(
      () => compile('(120){4},E', offset: 9007199254741),
      throwsA(
        isA<SimaiCompileError>().having(
          (e) => e.code,
          'code',
          SimaiErrorCode.invalidOffset,
        ),
      ),
    );
  });
}
