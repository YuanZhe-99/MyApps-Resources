part of 'metadata.dart';

extension MalSource on MetadataClient {
  /// Purpose: Register the mal database adapter.
  /// Inputs: Client configuration.
  /// Returns: Metadata adapter.
  /// Side effects: None.
  /// Notes: The client controls registration order.
  MetadataAdapter get malAdapter => MetadataAdapter(
    AnimeSearchSource.mal,
    _searchMAL,
    language: QueryLanguage.global,
    identify: (uri) =>
        {
          'myanimelist.net',
        }.contains(uri.host.replaceFirst(RegExp(r'^www\.'), ''))
        ? RegExp(r'^/anime/(\d+)(?:/|$)').firstMatch(uri.path)?.group(1)
        : null,
    refresh: (id) => _fetchMalById(int.parse(id)),
  );
  // ──── MyAnimeList (Jikan) ────

  /// Purpose: MyAnimeList — uses Jikan v4 API.
  /// Inputs: `query`.
  /// Returns: `Future<List<AnimeSearchResult>>`.
  /// Side effects: One HTTP GET (10s timeout) to `api.jikan.moe`.
  /// Notes: Internal helper used within this file only.
  Future<List<AnimeSearchResult>> _searchMAL(String query) async {
    final url = Uri.parse(
      'https://api.jikan.moe/v4/anime'
      '?q=${Uri.encodeComponent(query)}&limit=$_maxPerSource',
    );
    final resp = await http
        .get(
          url,
          headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return [];

    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = json['data'] as List<dynamic>?;
    if (data == null) return [];

    return data
        .take(_maxPerSource)
        .map((item) => mapJikanAnime(item as Map<String, dynamic>))
        .toList();
  }

  /// Purpose: Fetch one MyAnimeList entry by its numeric id via Jikan.
  /// Inputs: `id`.
  /// Returns: `Future<AnimeSearchResult?>` — `null` on a non-200 response.
  /// Side effects: One HTTP GET (10s timeout) to `api.jikan.moe`.
  /// Notes: Internal helper used within this file only. The `/full` variant
  /// returns the same object shape as search, plus the relations that
  /// [mapJikanRelations] reads (since 1.6.0).
  Future<AnimeSearchResult?> _fetchMalById(int id) async {
    final url = Uri.parse('https://api.jikan.moe/v4/anime/$id/full');
    final resp = await http
        .get(
          url,
          headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = json['data'];
    if (data is! Map<String, dynamic>) return null;
    return mapJikanAnime(data);
  }

  /// Purpose: Map one Jikan anime object onto an `AnimeSearchResult`.
  /// Inputs: `m`.
  /// Returns: `AnimeSearchResult`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. `broadcast.time` is
  /// only trusted as Japan time when `broadcast.timezone` says `Asia/Tokyo`;
  /// any other timezone is dropped rather than silently mislabelled as JST.

  AnimeSearchResult mapJikanAnime(Map<String, dynamic> m) {
    final images = m['images'] as Map<String, dynamic>?;
    final jpgImages = images?['jpg'] as Map<String, dynamic>?;
    final aired = m['aired'] as Map<String, dynamic>?;

    DateTime? airDate;
    if (aired?['from'] != null) {
      airDate = DateTime.tryParse(aired!['from'] as String);
    }
    DateTime? endDate;
    if (aired?['to'] != null) {
      endDate = DateTime.tryParse(aired!['to'] as String);
    }

    final broadcast = m['broadcast'] as Map<String, dynamic>?;
    int? airDayOfWeek;
    String? airTime;
    if (broadcast != null) {
      final dayStr = broadcast['day'] as String?;
      if (dayStr != null) airDayOfWeek = parseDayOfWeek(dayStr);
      final timezone = broadcast['timezone'] as String?;
      if (timezone == null || timezone == 'Asia/Tokyo') {
        airTime = broadcast['time'] as String?;
      }
      // Jikan reports the wall-clock day and time, so a 01:00 slot arrives as
      // "Thursdays 01:00" and has to be filed back under Wednesday 25:00.
      final hhmm = airTime?.split(':');
      if (airDayOfWeek != null && hhmm != null && hhmm.length == 2) {
        final hour = int.tryParse(hhmm[0]);
        final minute = int.tryParse(hhmm[1]);
        if (hour != null && minute != null) {
          final clockWeekday = airDayOfWeek;
          final slot = _jstBroadcastSlot(clockWeekday, hour, minute);
          airDayOfWeek = slot.weekday;
          airTime = slot.time;
          airDate = _alignFirstAirDateToSlot(airDate, slot, clockWeekday);
        }
      }
    }

    // Jikan's `titles` array carries every alias the entry has, tagged by type.
    String? titleEn;
    String? titleJa;
    String? titleRomaji;
    final synonyms = <String>[];
    final rawTitles = m['titles'];
    if (rawTitles is List) {
      for (final entry in rawTitles) {
        if (entry is! Map) continue;
        final type = entry['type'] as String?;
        final value = (entry['title'] as String?)?.trim();
        if (value == null || value.isEmpty) continue;
        switch (type) {
          case 'Default':
            titleRomaji ??= value;
          case 'English':
            titleEn ??= value;
          case 'Japanese':
            titleJa ??= value;
          default:
            synonyms.add(value);
        }
      }
    }
    titleRomaji ??= m['title'] as String?;
    titleEn ??= m['title_english'] as String?;
    titleJa ??= m['title_japanese'] as String?;

    return AnimeSearchResult(
      source: AnimeSearchSource.mal,
      sourceUrl: m['url'] as String?,
      title: titleEn ?? m['title'] as String?,
      titleJa: titleJa,
      titleRomaji: titleRomaji,
      titleEn: titleEn,
      synonyms: synonyms,
      episodes: m['episodes'] as int?,
      firstAirDate: airDate,
      airDayOfWeek: airDayOfWeek,
      airTime: airTime,
      endDate: endDate,
      format: m['type'] as String?,
      status: m['status'] as String?,
      durationMinutes: parseJikanDuration(m['duration'] as String?),
      genres: _namedList(m['genres']),
      studios: _namedList(m['studios']),
      score: _toDouble(m['score']),
      scoreVotes: m['scored_by'] as int?,
      scoreRank: m['rank'] as int?,
      coverImageUrl:
          jpgImages?['large_image_url'] as String? ??
          jpgImages?['image_url'] as String?,
      summary: m['synopsis'] as String?,
      relations: mapJikanRelations(m),
    );
  }

  /// Purpose: Parse Jikan's human-readable duration string into minutes.
  /// Inputs: `duration` — e.g. `"24 min per ep"` or `"1 hr 35 min"`.
  /// Returns: `int?` — `null` when nothing parseable is present.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Jikan reports duration
  /// as prose, so hours and minutes are extracted independently and summed.

  int? parseJikanDuration(String? duration) {
    if (duration == null || duration.isEmpty) return null;
    final hours = RegExp(r'(\d+)\s*hr').firstMatch(duration);
    final minutes = RegExp(r'(\d+)\s*min').firstMatch(duration);
    if (hours == null && minutes == null) return null;
    final h = hours != null ? int.parse(hours.group(1)!) : 0;
    final m = minutes != null ? int.parse(minutes.group(1)!) : 0;
    final total = h * 60 + m;
    return total > 0 ? total : null;
  }

  /// Purpose: Read a Jikan `[{name: ...}]` array into a plain string list.
  /// Inputs: `value`.
  /// Returns: `List<String>`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only.
  List<String> _namedList(Object? value) {
    if (value is! List) return const [];
    final names = <String>[];
    for (final entry in value) {
      if (entry is Map && entry['name'] is String) {
        names.add(entry['name'] as String);
      }
    }
    return names;
  }
}
