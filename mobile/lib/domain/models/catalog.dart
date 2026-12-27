import 'achievement_rating.dart';

enum CatalogServer { intl, jp, cn, all }

enum ChartType { dx, std }

enum ChartDifficulty { basic, advanced, expert, master, remaster }

final class CatalogFilter {
  static const defaultDifficulties = {
    ChartDifficulty.expert,
    ChartDifficulty.master,
    ChartDifficulty.remaster,
  };

  CatalogFilter({
    this.server = CatalogServer.intl,
    this.search = '',
    this.level,
    this.minInternalLevel,
    this.maxInternalLevel,
    Iterable<ChartDifficulty> difficulties = defaultDifficulties,
    this.type,
    this.version,
    Iterable<int> tagIds = const [],
    this.favoritesOnly = false,
    }) : difficulties = Set.unmodifiable(difficulties),
      tagIds = Set.unmodifiable(tagIds);

  final CatalogServer server;
  final String search;
  final String? level;
  final double? minInternalLevel;
  final double? maxInternalLevel;
  /// An empty set leaves chart difficulty unrestricted.
  final Set<ChartDifficulty> difficulties;
  final ChartType? type;
  final String? version;
  final Set<int> tagIds;
  final bool favoritesOnly;
}

final class NoteCounts {
  const NoteCounts({
    this.tap,
    this.hold,
    this.slide,
    this.touch,
    this.breakNotes,
    this.total,
  });

  final int? tap, hold, slide, touch, breakNotes, total;
}

final class SkillTag {
  const SkillTag({
    required this.id,
    required this.name,
    required this.group,
    this.description,
  });

  final int id;
  final String name, group;
  final String? description;
}

final class CatalogChart {
  CatalogChart({
    required this.chartId,
    required this.songId,
    required this.title,
    required this.artist,
    required this.type,
    required this.difficulty,
    required this.level,
    required this.internalLevel,
    required this.version,
    required this.notes,
    required this.isFavorite,
    required Iterable<SkillTag> tags,
    this.imageName,
    this.noteDesigner,
    this.comment,
    this.category,
    this.bpm,
    this.isLocked,
    Iterable<String>? serverIds,
  }) : tags = List.unmodifiable(tags),
       serverIds = serverIds == null ? null : List.unmodifiable(serverIds);

  final String chartId, songId, title, artist;
  final String? imageName;
  final ChartType type;
  final ChartDifficulty difficulty;
  final String level, version;
  /// Effective internal level for the query's server; null when unknown.
  final double? internalLevel;
  final NoteCounts notes;
  final String? noteDesigner, comment;
  final List<SkillTag> tags;
  final bool isFavorite;
  final String? category;
  final double? bpm;

  /// Whether the song requires unlocking; null when unknown.
  final bool? isLocked;

  /// Raw availability across all regions. Null is unknown; empty is unlisted.
  final List<String>? serverIds;

  /// Offline rank targets. Null should be displayed as Unknown.
  List<AchievementRatingMilestone>? get ratingMilestones =>
      achievementRatingMilestones(internalLevel: internalLevel);
}

final class CatalogOptions {
  CatalogOptions({
    required Iterable<String> levels,
    required Iterable<String> versions,
    required Iterable<ChartType> types,
    required Iterable<ChartDifficulty> difficulties,
    required Iterable<SkillTag> tags,
    required this.minInternalLevel,
    required this.maxInternalLevel,
  }) : levels = List.unmodifiable(levels),
       versions = List.unmodifiable(versions),
       types = List.unmodifiable(types),
       difficulties = List.unmodifiable(difficulties),
       tags = List.unmodifiable(tags);

  final List<String> levels, versions;
  final List<ChartType> types;
  final List<ChartDifficulty> difficulties;
  final List<SkillTag> tags;
  final double? minInternalLevel, maxInternalLevel;

  List<CatalogServer> get servers => CatalogServer.values;
}

enum CatalogRefreshStatus { updated, notModified, failed }

final class CatalogRefreshResult {
  const CatalogRefreshResult(this.status, {this.error});

  final CatalogRefreshStatus status;
  final Object? error;
}