import 'dart:convert';

import 'package:http/http.dart' as http;

const explorerEtag = 'W/"chart-explorer-fixture"';

// The first two Master charts match both bounds and tags.
const _charts = [
  (id: 'floor', song: 'Aurora', difficulty: 'master', level: 13.0, tags: [1, 2]),
  (id: 'ceiling', song: 'Beacon', difficulty: 'master', level: 13.5, tags: [1, 2]),
  (id: 'below', song: 'Below', difficulty: 'master', level: 12.9, tags: [1, 2]),
  (id: 'above', song: 'Above', difficulty: 'master', level: 13.6, tags: [1, 2]),
  (id: 'single-tag', song: 'Partial', difficulty: 'master', level: 13.2, tags: [1]),
  (id: 'sibling', song: 'Aurora', difficulty: 'remaster', level: 13.4, tags: [1, 2]),
  (id: 'expert', song: 'Expert Song', difficulty: 'expert', level: 10.0, tags: <int>[]),
  (id: 'advanced', song: 'Advanced Song', difficulty: 'advanced', level: 7.0, tags: <int>[]),
  (id: 'basic', song: 'Basic Song', difficulty: 'basic', level: 4.0, tags: <int>[]),
];

http.Response explorerSnapshot({bool includeUnknownChart = false}) => http.Response(
  jsonEncode({
    'schemaVersion': 1,
    'versions': [
      {'version': 'Fixture Release', 'releaseDate': '2024-01-01'},
    ],
    'songs': [
      for (final song in _charts.map((chart) => chart.song).toSet())
        {
          'id': song.toLowerCase(),
          'title': song,
          'artist': 'Fixture Artist',
          if (song == 'Aurora') ...{
            'category': 'Fixture Genre',
            'bpm': 175.0,
            'isLocked': true,
          },
          'sheets': [
            for (final chart in _charts.where((chart) => chart.song == song))
              {
                'id': chart.id,
                'type': 'dx',
                'difficulty': chart.difficulty,
                'level': chart.level.floor().toString(),
                'internalLevelValue': chart.level,
                'serverIds': chart.id == 'floor' ? ['jp', 'intl', 'usa'] : ['intl'],
                'version': 'Fixture Release',
                'noteDesigner': 'Fixture Designer',
                'noteCounts': {'tap': 31, 'hold': 8, 'break': 4, 'total': 43},
              },
          ],
        },
      if (includeUnknownChart)
        {
          'id': 'unknown-song',
          'title': 'Unknown Details Song',
          'artist': 'Fixture Artist',
          'sheets': [
            {
              'id': 'unknown-details',
              'type': 'dx',
              'difficulty': 'master',
              'level': '13',
              'version': 'Fixture Release',
              'noteCounts': <String, int>{},
            },
          ],
        },
    ],
    'aliases': [
      {'song_id': 'aurora', 'name': 'Northern Lights'},
    ],
    'tagGroups': [
      {'id': 1, 'localized_name': {'en': 'Patterns'}},
    ],
    'tags': [
      {
        'id': 1,
        'group_id': 1,
        'localized_name': {'en': 'Burst'},
        'localized_description': {'en': 'Short, dense patterns'},
      },
      {'id': 2, 'group_id': 1, 'localized_name': {'en': 'Stamina'}},
    ],
    'tagSongs': [
      for (final chart in _charts)
        for (final tag in chart.tags)
          {
            'sheet_id': chart.id,
            'song_id': chart.song.toLowerCase(),
            'sheet_type': 'dx',
            'sheet_difficulty': chart.difficulty,
            'tag_id': tag,
          },
    ],
  }),
  200,
  headers: {'content-type': 'application/json', 'etag': explorerEtag},
);