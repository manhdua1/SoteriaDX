import 'package:flutter_test/flutter_test.dart';
import 'package:soteria_dx/domain/models/achievement_rating.dart';

void main() {
  test('14.1 milestone ratings are floored in descending rank order', () {
    final milestones = achievementRatingMilestones(internalLevel: 14.1)!;
    expect(milestones.map((row) => row.rank), [
      'SSS+', 'SSS', 'SS+', 'SS', 'S+', 'S', 'AAA', 'AA', 'A', 'BBB', 'BB', 'B', 'C',
    ]);
    expect(milestones.map((row) => row.achievementPercent), [
      100.5, 100, 99.5, 99, 98, 97, 94, 90, 80, 75, 70, 60, 50,
    ]);
    expect(milestones.map((row) => row.coefficient), [
      22.4, 21.6, 21.1, 20.8, 20.3, 20, 16.8, 15.2, 13.6, 12, 11.2, 9.6, 8,
    ]);
    expect(milestones.map((row) => row.rating), [
      317, 304, 296, 290, 280, 273, 222, 192, 153, 126, 110, 81, 56,
    ]);
  });

  test('exact boundaries are not rounded down by floating-point error', () {
    final milestones = achievementRatingMilestones(internalLevel: 12.5)!;
    expect(milestones.last.rating, 50);
    final exact = achievementRatingMilestones(internalLevel: 6.25)!;
    expect(exact.firstWhere((row) => row.rank == 'A').rating, 68);
    final justBelow = achievementRatingMilestones(internalLevel: 6.24999)!;
    expect(justBelow.firstWhere((row) => row.rank == 'A').rating, 67);
  });

  test('invalid or missing level has unknown milestones', () {
    for (final level in [null, double.nan, double.infinity, 0.0, -1.0]) {
      expect(achievementRatingMilestones(internalLevel: level), isNull);
    }
  });
}