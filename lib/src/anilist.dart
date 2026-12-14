part of 'metadata.dart';

extension AnilistSource on MetadataClient {
  /// Purpose: Register the anilist database adapter.
  /// Inputs: Client configuration.
  /// Returns: Metadata adapter.
  /// Side effects: None.
  /// Notes: The client controls registration order.
  MetadataAdapter get anilistAdapter => MetadataAdapter(
    AnimeSearchSource.anilist,
    _searchAniList,
    language: QueryLanguage.global,
    identify: (uri) =>
        {'anilist.co'}.contains(uri.host.replaceFirst(RegExp(r'^www\.'), ''))
        ? RegExp(r'^/anime/(\d+)(?:/|$)').firstMatch(uri.path)?.group(1)
        : null,
    refresh: (id) => _fetchAniListById(int.parse(id)),
  );
  // ──── AniList ────

  /// The field selection shared by the search query and the by-id refresh.
  static const _aniListMediaFields = r'''
      id
      title { romaji native english }
      synonyms
      episodes
      duration
      format
      status
      genres
      startDate { year month day }
      endDate { year month day }
      studios(isMain: true) { nodes { name } }
      nextAiringEpisode { airingAt episode }
      airingSchedule(perPage: 1) { nodes { airingAt episode } }
      averageScore
      popularity
      coverImage { large }
      description(asHtml: false)
      siteUrl
''';

  /// Relation edges, asked for only by the by-id refresh: search results
  /// never need them, and they would multiply the search payload.
  static const _aniListRelationFields = r'''
      relations { edges { relationType(version: 2) node { id type format siteUrl title { romaji english native } } } }
''';

  /// Purpose: AniList — GraphQL API.
  /// Inputs: `query`.
  /// Returns: `Future<List<AnimeSearchResult>>`.
  /// Side effects: One HTTP POST (10s timeout) to `graphql.anilist.co`.
  /// Notes: Internal helper used within this file only.
  Future<List<AnimeSearchResult>> _searchAniList(String query) async {
    final graphqlQuery =
        '''
query (\$search: String) {
  Page(perPage: $_maxPerSource) {
    media(search: \$search, type: ANIME, sort: SEARCH_MATCH) {
$_aniListMediaFields    }
  }
}
''';
    final json = await _postAniList(graphqlQuery, {'search': query});
    if (json == null) return [];
    final page = json['Page'] as Map<String, dynamic>?;
    final media = page?['media'] as List<dynamic>?;
    if (media == null) return [];
    return media
        .map((item) => mapAniListMedia(item as Map<String, dynamic>))
        .toList();
  }

  /// Purpose: Fetch one AniList media entry by its numeric id.
  /// Inputs: `id`.
  /// Returns: `Future<AnimeSearchResult?>` — `null` when the id is unknown.
  /// Side effects: One HTTP POST (10s timeout) to `graphql.anilist.co`.
  /// Notes: Internal helper used within this file only.
  Future<AnimeSearchResult?> _fetchAniListById(int id) async {
    final graphqlQuery =
        '''
query (\$id: Int) {
  Media(id: \$id, type: ANIME) {
$_aniListMediaFields$_aniListRelationFields  }
}
''';
    final json = await _postAniList(graphqlQuery, {'id': id});
    final media = json?['Media'];
    if (media is! Map<String, dynamic>) return null;
    return mapAniListMedia(media);
  }

  /// Purpose: POST a GraphQL document to AniList and return its `data` object.
  /// Inputs: `document`, `variables`.
  /// Returns: `Future<Map<String, dynamic>?>` — `null` on a non-200 response.
  /// Side effects: One HTTP POST (10s timeout) to `graphql.anilist.co`.
  /// Notes: Internal helper used within this file only.
  Future<Map<String, dynamic>?> _postAniList(
    String document,
    Map<String, dynamic> variables,
  ) async {
    final resp = await http
        .post(
          Uri.parse('https://graphql.anilist.co'),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': userAgent,
          },
          body: jsonEncode({'query': document, 'variables': variables}),
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    return json['data'] as Map<String, dynamic>?;
  }

  /// Purpose: Map one AniList media object onto an `AnimeSearchResult`.
  /// Inputs: `m`.
  /// Returns: `AnimeSearchResult`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. The broadcast weekday
  /// and time come from the real airing schedule when AniList has one, and only
  /// fall back to `startDate.weekday` when it does not. Times are reported on
  /// the actual Japan-time calendar day (a 01:00 slot stays `01:00` on that day
  /// rather than being rewritten to the `25:00` convention), which keeps the
  /// weekday consistent with `firstAirDate`.

  AnimeSearchResult mapAniListMedia(Map<String, dynamic> m) {
    final titles = m['title'] as Map<String, dynamic>?;
    final coverImg = m['coverImage'] as Map<String, dynamic>?;

    var airDate = _aniListDate(m['startDate']);
    final endDate = _aniListDate(m['endDate']);

    int? airDayOfWeek;
    String? airTime;
    final airingAt = _aniListFirstAiringAt(m);
    if (airingAt != null) {
      final jst = DateTime.fromMillisecondsSinceEpoch(
        airingAt * 1000,
        isUtc: true,
      ).add(const Duration(hours: 9));
      final slot = _jstBroadcastSlot(jst.weekday, jst.hour, jst.minute);
      airDayOfWeek = slot.weekday;
      airTime = slot.time;
      airDate = _alignFirstAirDateToSlot(airDate, slot, jst.weekday);
    } else if (airDate != null) {
      airDayOfWeek = airDate.weekday;
    }

    // Clean HTML tags from description
    String? summary = m['description'] as String?;
    if (summary != null) {
      summary = summary
          .replaceAll(RegExp(r'<br\s*/?>'), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .trim();
    }

    final studios = <String>[];
    final studioNodes =
        (m['studios'] as Map<String, dynamic>?)?['nodes'] as List<dynamic>?;
    if (studioNodes != null) {
      for (final node in studioNodes) {
        if (node is Map && node['name'] is String) {
          studios.add(node['name'] as String);
        }
      }
    }

    // AniList reports averageScore on a 0-100 scale.
    final rawScore = _toDouble(m['averageScore']);

    return AnimeSearchResult(
      source: AnimeSearchSource.anilist,
      sourceUrl: m['siteUrl'] as String?,
      title: titles?['english'] as String? ?? titles?['romaji'] as String?,
      titleJa: titles?['native'] as String?,
      titleRomaji: titles?['romaji'] as String?,
      titleEn: titles?['english'] as String?,
      synonyms:
          (m['synonyms'] as List?)?.whereType<String>().toList() ?? const [],
      episodes: m['episodes'] as int?,
      firstAirDate: airDate,
      airDayOfWeek: airDayOfWeek,
      airTime: airTime,
      endDate: endDate,
      format: m['format'] as String?,
      status: m['status'] as String?,
      durationMinutes: m['duration'] as int?,
      genres: (m['genres'] as List?)?.whereType<String>().toList() ?? const [],
      studios: studios,
      score: rawScore != null ? rawScore / 10 : null,
      scoreVotes: m['popularity'] as int?,
      coverImageUrl: coverImg?['large'] as String?,
      summary: summary,
      relations: mapAniListRelations(m),
    );
  }
}
