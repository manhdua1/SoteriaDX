import 'dart:convert';
import 'dart:io';

import 'package:soteria_dx/engine/preview/simai_compiler.dart';

Future<void> main(List<String> args) async {
  final strict = args.contains('--strict');
  final acceptedMode = args.contains('--accepted-ids');
  final paths = args
      .where((arg) => arg != '--strict' && arg != '--accepted-ids')
      .toList();
  if (paths.length != 1 ||
      args.length != paths.length + (strict ? 1 : 0) + (acceptedMode ? 1 : 0) ||
      (acceptedMode && (strict || paths.single != '-')) ||
      paths.single.startsWith('--')) {
    stderr.writeln(
      'Usage: dart tool/preview_validate.dart <local-export.json> [--strict] '
      'or --accepted-ids - (read UTF-8 JSON from stdin)',
    );
    exitCode = 64;
    return;
  }

  final Map<dynamic, dynamic> charts;
  try {
    final source = acceptedMode
        ? await utf8.decoder.bind(stdin).join()
        : await File(paths.single).readAsString();
    final envelope = jsonDecode(source);
    if (envelope is! Map ||
        envelope['schemaVersion'] != 1 ||
        envelope['charts'] is! Map ||
        envelope['totalCharts'] != (envelope['charts'] as Map).length) {
      throw const FormatException();
    }
    charts = envelope['charts'] as Map;
  } on FormatException {
    stderr.writeln('Invalid preview export envelope.');
    exitCode = 65;
    return;
  } on FileSystemException {
    stderr.writeln('Unable to read local preview export.');
    exitCode = 66;
    return;
  }

  final errors = <String, int>{};
  final acceptedIds = <String>[];
  final kinds = {'tap': 0, 'hold': 0, 'touch': 0, 'touchHold': 0, 'slide': 0};
  var compiled = 0;
  var slideBranches = 0;
  var slideSections = 0;
  var wifiLegs = 0;
  void reject(String code) =>
      errors.update(code, (count) => count + 1, ifAbsent: () => 1);

  for (final MapEntry(key: id, value: record) in charts.entries) {
    if (record case {
      'simai': final String chart,
      'initialBpm': final num bpm,
      'offsetMs': final int offset,
    }) {
      try {
        final timeline = compileSimai(chart, initialBpm: bpm, offsetMs: offset);
        compiled++;
        if (acceptedMode) {
          acceptedIds.add(id as String);
          continue;
        }
        for (final note in timeline.notes) {
          final kind = switch (note) {
            PreviewTap(:final isTouch) => isTouch ? 'touch' : 'tap',
            PreviewHold(:final isTouch) => isTouch ? 'touchHold' : 'hold',
            PreviewSlide() => 'slide',
          };
          kinds[kind] = kinds[kind]! + 1;
          if (note is PreviewSlide) {
            slideBranches += note.branches.length;
            for (final branch in note.branches) {
              slideSections += branch.sections.length;
              for (final section in branch.sections) {
                wifiLegs += section.legs
                    .where((leg) => leg.path == PreviewPath.wifi)
                    .length;
              }
            }
          }
        }
      } on SimaiCompileError catch (error) {
        reject(error.code.name);
      }
    } else {
      if (acceptedMode) {
        stderr.writeln('Invalid preview record.');
        exitCode = 65;
        return;
      }
      reject('invalidRecord');
    }
  }

  if (acceptedMode) {
    stdout.writeln(
      jsonEncode({
        'records': charts.length,
        'rejected': charts.length - compiled,
        'acceptedIds': acceptedIds,
      }),
    );
    return;
  }

  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'records': charts.length,
      'compiled': compiled,
      'rejected': charts.length - compiled,
      'firstErrorCounts': {
        for (final key in errors.keys.toList()..sort()) key: errors[key],
      },
      'notesInCompiledCharts': kinds,
      'slideBranchesInCompiledCharts': slideBranches,
      'slideSectionsInCompiledCharts': slideSections,
      'wifiLegsInCompiledCharts': wifiLegs,
    }),
  );
  if (strict && errors.isNotEmpty) exitCode = 1;
}
