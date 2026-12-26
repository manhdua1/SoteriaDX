import 'preview_timeline.dart';

export 'preview_timeline.dart';

enum SimaiErrorCode {
  invalidInitialBpm,
  conflictingInitialBpm,
  invalidOffset,
  invalidBpm,
  invalidSubdivision,
  missingSubdivision,
  invalidPosition,
  invalidDuration,
  invalidSlide,
  invalidModifier,
  invalidSeparator,
  missingTerminator,
  trailingInput,
  unsupportedSyntax,
  timeOutOfRange,
}

/// Offset is a zero-based UTF-16 index. No source text is retained in errors.
final class SimaiCompileError implements Exception {
  const SimaiCompileError(this.code, this.sourceOffset);

  final SimaiErrorCode code;
  final int sourceOffset;

  @override
  String toString() => 'SimaiCompileError(${code.name}, offset: $sourceOffset)';
}

/// Compiles an entire chart or throws [SimaiCompileError]; no partial result.
PreviewTimeline compileSimai(
  String simai, {
  required num initialBpm,
  required int offsetMs,
}) => _Compiler(simai, initialBpm.toDouble(), offsetMs).compile();

final class _Compiler {
  _Compiler(this.source, this.initialBpm, this.offsetMs);

  static final _number = RegExp(
    r'\+?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?',
  );
  static final _board = RegExp(r'[1-8]');
  static const _regions = {
    'A': PreviewRegion.a,
    'B': PreviewRegion.b,
    'C': PreviewRegion.c,
    'D': PreviewRegion.d,
    'E': PreviewRegion.e,
  };
  static const _paths = {
    '-': PreviewPath.straight,
    '^': PreviewPath.shortestArc,
    '<': PreviewPath.leftArc,
    '>': PreviewPath.rightArc,
    'v': PreviewPath.centerV,
    'V': PreviewPath.cornerV,
    'p': PreviewPath.loopP,
    'q': PreviewPath.loopQ,
    'pp': PreviewPath.doubleLoopP,
    'qq': PreviewPath.doubleLoopQ,
    's': PreviewPath.zigS,
    'z': PreviewPath.zigZ,
    'w': PreviewPath.wifi,
  };
  static const _modifiers = {
    'x': PreviewModifier.ex,
    'b': PreviewModifier.breakNote,
    'f': PreviewModifier.firework,
  };
  static const _minuteUs = 60000000.0;
  // Keep integer timestamps exact on both native and web Dart.
  static const _maxUs = 9007199254740991;

  final String source;
  final double initialBpm;
  final int offsetMs;
  final notes = <PreviewNote>[];
  final timing = <PreviewTiming>[];
  var i = 0;
  var elapsed = 0.0;
  var remainder = 0.0;
  var bpm = 0.0;
  var subdivision = 0.0;
  var offsetUs = 0;

  String get char => i < source.length ? source[i] : '';
  double get beatUs => _minuteUs / bpm;

  Never fail(SimaiErrorCode code, [int? at]) =>
      throw SimaiCompileError(code, at ?? i);

  void space() {
    while (i < source.length) {
      if (source.startsWith('||', i)) {
        i += 2;
        while (char.isNotEmpty && char != '\r' && char != '\n') {
          i++;
        }
      } else if (' \t\r\n'.contains(char)) {
        i++;
      } else {
        break;
      }
    }
  }

  bool take(String token) {
    if (!source.startsWith(token, i)) return false;
    i += token.length;
    return true;
  }

  void expect(String token, SimaiErrorCode code) {
    if (!take(token)) fail(code);
  }

  double number(SimaiErrorCode code, {bool allowZero = false}) {
    final match = _number.matchAsPrefix(source, i);
    if (match == null) fail(code);
    final value = double.parse(match[0]!);
    if (!value.isFinite || (!allowZero && value == 0)) fail(code);
    i = match.end;
    return value;
  }

  int time(double relative) {
    if (!relative.isFinite || relative > _maxUs) {
      fail(SimaiErrorCode.timeOutOfRange);
    }
    // Round on the signed timeline (ties away from zero) without adding a
    // potentially huge integer offset to a fractional double.
    var whole = relative.floor();
    final fraction = relative - whole;
    whole += offsetUs;
    if (fraction > 0.5 || (fraction == 0.5 && whole >= 0)) whole++;
    if (whole < -_maxUs || whole > _maxUs) fail(SimaiErrorCode.timeOutOfRange);
    return whole;
  }

  PreviewTimeline compile() {
    if (!initialBpm.isFinite || initialBpm <= 0) {
      fail(SimaiErrorCode.invalidInitialBpm);
    }
    if (offsetMs < -(_maxUs ~/ 1000) || offsetMs > _maxUs ~/ 1000) {
      fail(SimaiErrorCode.invalidOffset);
    }
    offsetUs = offsetMs * 1000;
    space();
    final at = i;
    bpm = control('(', ')', SimaiErrorCode.invalidInitialBpm);
    if (bpm != initialBpm) fail(SimaiErrorCode.conflictingInitialBpm, at);
    space();
    if (char != '{') fail(SimaiErrorCode.missingSubdivision);

    var afterComma = false;
    while (true) {
      space();
      if (char.isEmpty) fail(SimaiErrorCode.missingTerminator);
      if (afterComma && char == 'E') {
        final marker = i++;
        space();
        if (char.isEmpty) {
          return PreviewTimeline(
            notes: notes,
            timing: timing,
            offsetUs: offsetUs,
            chartEndUs: time(elapsed),
          );
        }
        final next = char;
        i = marker;
        if (!isDigit(next)) fail(SimaiErrorCode.trailingInput, marker + 1);
      }
      var changed = false;
      while (char == '(' || char == '{') {
        changed = true;
        if (char == '(') {
          bpm = control('(', ')', SimaiErrorCode.invalidBpm);
        } else {
          subdivision = control('{', '}', SimaiErrorCode.invalidSubdivision);
        }
        space();
      }
      if (changed) {
        timing.add((atUs: time(elapsed), bpm: bpm, subdivision: subdivision));
      }
      if (char != ',') group();
      space();
      if (char.isEmpty) fail(SimaiErrorCode.missingTerminator);
      expect(',', SimaiErrorCode.unsupportedSyntax);
      // Accumulate unrounded positions with compensation, not rounded ticks.
      final tick = beatUs * (4 / subdivision) - remainder;
      final next = elapsed + tick;
      remainder = (next - elapsed) - tick;
      elapsed = next;
      time(elapsed);
      afterComma = true;
    }
  }

  double control(String open, String close, SimaiErrorCode code) {
    expect(open, code);
    space();
    final value = number(code);
    space();
    expect(close, code);
    return value;
  }

  bool isBoard(String value) => _board.hasMatch(value);
  bool isDigit(String value) =>
      value.isNotEmpty && '0123456789'.contains(value);
  bool get startsNote => isDigit(char) || _regions.containsKey(char);

  void group() {
    if (char == '/' || char == '`') fail(SimaiErrorCode.invalidSeparator);
    var at = elapsed;
    while (true) {
      note(at);
      space();
      if (take('/')) {
        space();
        if (!startsNote) fail(SimaiErrorCode.invalidSeparator);
      } else if (take('`')) {
        at += beatUs / 48;
        space();
        if (!startsNote) fail(SimaiErrorCode.invalidSeparator);
      } else if (!startsNote) {
        return;
      }
    }
  }

  int button() {
    if (!isBoard(char)) fail(SimaiErrorCode.invalidPosition);
    return int.parse(source[i++]);
  }

  void readModifiers(Set<PreviewModifier> output) {
    while (_modifiers.containsKey(char)) {
      output.add(_modifiers[source[i++]]!);
    }
  }

  void note(double at) {
    final region = _regions[char];
    final PreviewPosition position;
    if (region != null) {
      i++;
      if (region == PreviewRegion.c) {
        if (isDigit(char) && char != '1' && char != '2') {
          fail(SimaiErrorCode.invalidPosition);
        }
        final index = isDigit(char) ? button() : 0;
        position = PreviewPosition(region, index);
      } else {
        position = PreviewPosition(region, button());
      }
    } else if (startsNote) {
      position = PreviewPosition(PreviewRegion.button, button());
    } else {
      fail(SimaiErrorCode.unsupportedSyntax);
    }
    final modifiers = <PreviewModifier>{};
    readModifiers(modifiers);
    if (take('h')) {
      readModifiers(modifiers);
      final duration = char == '[' ? readDuration(slide: false).travel : 0.0;
      readModifiers(modifiers);
      notes.add(
        PreviewHold(time(at), time(at + duration), position, modifiers),
      );
      return;
    }
    if (take(r'$')) {
      if (position.region != PreviewRegion.button) {
        fail(SimaiErrorCode.invalidModifier);
      }
      modifiers.add(PreviewModifier.star);
      if (take(r'$')) modifiers.add(PreviewModifier.rotatingStar);
      readModifiers(modifiers);
    }
    if (_paths.containsKey(char)) {
      if (position.region != PreviewRegion.button) {
        fail(SimaiErrorCode.invalidSlide);
      }
      modifiers.add(PreviewModifier.star);
      final branches = <PreviewSlideBranch>[];
      do {
        branches.add(branch(position, at));
      } while (take('*'));
      notes.add(PreviewSlide(time(at), position, modifiers, branches));
    } else {
      notes.add(PreviewTap(time(at), position, modifiers));
    }
  }

  PreviewSlideBranch branch(PreviewPosition start, double at) {
    final sections = <PreviewSlideSection>[];
    var from = start;
    var cursor = at;
    if (!_paths.containsKey(char)) fail(SimaiErrorCode.invalidSlide);
    while (_paths.containsKey(char)) {
      final legs = <PreviewPathLeg>[];
      do {
        var symbol = source[i++];
        if ((symbol == 'p' || symbol == 'q') && take(symbol)) symbol += symbol;
        final corner = symbol == 'V'
            ? PreviewPosition(PreviewRegion.button, button())
            : null;
        final to = PreviewPosition(PreviewRegion.button, button());
        final modifiers = <PreviewModifier>{};
        readModifiers(modifiers);
        // The last leg may also carry modifiers after its duration.
        if (char == '[') {
          final duration = readDuration(slide: true, first: sections.isEmpty);
          readModifiers(modifiers);
          legs.add(
            PreviewPathLeg(
              _paths[symbol]!,
              from,
              to,
              corner: corner,
              modifiers: modifiers,
            ),
          );
          final travelAt = cursor + duration.wait;
          final end = travelAt + duration.travel;
          sections.add(
            PreviewSlideSection(
              waitFromUs: time(cursor),
              travelFromUs: time(travelAt),
              endUs: time(end),
              legs: legs,
            ),
          );
          cursor = end;
          from = to;
          break;
        }
        legs.add(
          PreviewPathLeg(
            _paths[symbol]!,
            from,
            to,
            corner: corner,
            modifiers: modifiers,
          ),
        );
        from = to;
        if (!_paths.containsKey(char)) fail(SimaiErrorCode.invalidDuration);
      } while (true);
    }
    return PreviewSlideBranch(sections);
  }

  ({double wait, double travel}) readDuration({
    required bool slide,
    bool first = false,
  }) {
    const error = SimaiErrorCode.invalidDuration;
    expect('[', error);
    space();
    var wait = slide && first ? beatUs : 0.0;
    final double travel;
    if (take('#')) {
      space();
      travel = number(error, allowZero: true) * 1000000;
    } else {
      final value = number(error, allowZero: true);
      space();
      if (take('##')) {
        if (!slide) fail(error);
        wait = value * 1000000;
        space();
        travel = number(error, allowZero: true) * 1000000;
      } else if (take('#')) {
        if (value <= 0) fail(error);
        final overrideBeatUs = _minuteUs / value;
        if (slide && first) wait = overrideBeatUs;
        space();
        travel = ratio(number(error), overrideBeatUs);
      } else {
        travel = ratio(value, beatUs);
      }
    }
    space();
    expect(']', error);
    return (wait: wait, travel: travel);
  }

  double ratio(double divisor, double beat) {
    const error = SimaiErrorCode.invalidDuration;
    if (divisor <= 0) fail(error);
    space();
    expect(':', error);
    space();
    return beat * (4 * (number(error, allowZero: true) / divisor));
  }
}
