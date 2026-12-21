final class AchievementRatingMilestone {
  const AchievementRatingMilestone._(this.rank, this._threshold, this._factor, this.rating);

  final String rank;
  final int _threshold, _factor;
  final int rating;

  double get achievementPercent => _threshold / 10;
  double get coefficient => _factor / 10;
}

// Thresholds and coefficients are both stored in tenths.
const _milestones = [
  ('SSS+', 1005, 224),
  ('SSS', 1000, 216),
  ('SS+', 995, 211),
  ('SS', 990, 208),
  ('S+', 980, 203),
  ('S', 970, 200),
  ('AAA', 940, 168),
  ('AA', 900, 152),
  ('A', 800, 136),
  ('BBB', 750, 120),
  ('BB', 700, 112),
  ('B', 600, 96),
  ('C', 500, 80),
];

/// Returns descending rank milestones, or null for an unknown internal level.
List<AchievementRatingMilestone>? achievementRatingMilestones({
  required double? internalLevel,
}) {
  if (internalLevel == null || !internalLevel.isFinite || internalLevel <= 0) {
    return null;
  }

  // Interpret the level as a decimal before multiplying, so flooring is exact.
  final [mantissa, ...exponent] = internalLevel.toString().split('e');
  final parts = mantissa.split('.');
  final scale = (parts.length == 2 ? parts.last.length : 0) -
      (exponent.isEmpty ? 0 : int.parse(exponent.single));
  var level = BigInt.parse(parts.join());
  var divisor = BigInt.from(10000); // Two tenths scales and percent-to-ratio.
  final ten = BigInt.from(10);
  if (scale < 0) {
    level *= ten.pow(-scale);
  } else {
    divisor *= ten.pow(scale);
  }

  return List.unmodifiable([
    for (final (rank, threshold, factor) in _milestones)
      AchievementRatingMilestone._(
        rank,
        threshold,
        factor,
        (level * BigInt.from(threshold * factor) ~/ divisor).toInt(),
      ),
  ]);
}