import 'dart:convert';
import 'package:http/http.dart' as http;
import 'relation.dart';
part 'bangumi.dart';
part 'mal.dart';
part 'anilist.dart';
part 'filmarks.dart';
part 'acgsecrets.dart';

const _maxPerSource = 10;

enum QueryLanguage { global, simplified, traditional, japanese }

class MetadataAdapter {
  final String name;
  final QueryLanguage language;
  final Future<List<AnimeSearchResult>> Function(String) search;
  final String? Function(Uri)? identify;
  final Future<AnimeSearchResult?> Function(String)? refresh;

  /// Purpose: Register a database with optional stable URL refresh.
  /// Inputs: Display key, query language and provider callbacks.
  /// Returns: Immutable adapter.
  /// Side effects: None.
  /// Notes: IDs may be textual. Search-only adapters omit both refresh callbacks.
  const MetadataAdapter(
    this.name,
    this.search, {
    this.language = QueryLanguage.global,
    this.identify,
    this.refresh,
  }) : assert((identify == null) == (refresh == null));
}

/// A single search result from an anime database.
class AnimeSearchResult {
  final String source;
  final String? sourceUrl;
  final String? title;
  final String? titleJa;

  /// Romanized Japanese title, when the source reports one.
  final String? titleRomaji;

  /// English title, when the source reports one separately.
  final String? titleEn;

  /// Alternate titles in any language, as reported by the source.
  final List<String> synonyms;

  final int? episodes;
  final DateTime? firstAirDate;
  final int? airDayOfWeek;
  final String? airTime;

  /// Date the final episode aired, when the source reports one.
  final DateTime? endDate;

  /// Release format, e.g. `TV`, `MOVIE`, `OVA`, `ONA`, `SPECIAL`.
  final String? format;

  /// Broadcast status, e.g. `FINISHED`, `RELEASING`, `NOT_YET_RELEASED`.
  final String? status;

  /// Per-episode runtime in minutes.
  final int? durationMinutes;

  /// Genre tags reported by the source.
  final List<String> genres;

  /// Animation studios reported by the source.
  final List<String> studios;

  /// The source's own score, normalized onto [scoreMax].
  final double? score;

  /// Upper bound of [score]; every source is normalized onto a 10-point scale.
  final double scoreMax;

  /// Number of votes behind [score], when reported.
  final int? scoreVotes;

  /// The source's rank for this title, when reported.
  final int? scoreRank;

  final String? coverImageUrl;
  final String? summary;

  /// Related works the source lists; empty when the fetch did not ask for
  /// them (search results never do).
  final List<AnimeExternalRelation> relations;

  /// Purpose: Create a anime search result instance.
  /// Inputs: `source`, `sourceUrl`, `title`, `titleJa`, `titleRomaji`, `titleEn`, `synonyms`, `episodes`, `firstAirDate`, `airDayOfWeek`, `airTime`, `endDate`, `format`, `status`, `durationMinutes`, `genres`, `studios`, `score`, `scoreMax`, `scoreVotes`, `scoreRank`, `coverImageUrl`, `summary`, `relations`.
  /// Returns: A new `AnimeSearchResult` instance.
  /// Side effects: None.
  /// Notes: Only `source` is required — no single source supplies every field.
  const AnimeSearchResult({
    required this.source,
    this.sourceUrl,
    this.title,
    this.titleJa,
    this.titleRomaji,
    this.titleEn,
    this.synonyms = const [],
    this.episodes,
    this.firstAirDate,
    this.airDayOfWeek,
    this.airTime,
    this.endDate,
    this.format,
    this.status,
    this.durationMinutes,
    this.genres = const [],
    this.studios = const [],
    this.score,
    this.scoreMax = 10,
    this.scoreVotes,
    this.scoreRank,
    this.coverImageUrl,
    this.summary,
    this.relations = const [],
  });

  /// Purpose: Collect every title this result knows about, in display order.
  /// Inputs: None.
  /// Returns: `List<String>`.
  /// Side effects: None.
  /// Notes: Deduplicated and blank-filtered; used for relevance scoring, the
  /// long-press detail sheet, and cross-language backfill queries.
  List<String> get allTitles {
    final seen = <String>{};
    final titles = <String>[];
    for (final t in [title, titleJa, titleRomaji, titleEn, ...synonyms]) {
      final trimmed = t?.trim();
      if (trimmed == null || trimmed.isEmpty) continue;
      if (seen.add(trimmed)) titles.add(trimmed);
    }
    return titles;
  }

  /// Purpose: Return a copy carrying `relations`.
  /// Inputs: `relations`.
  /// Returns: `AnimeSearchResult`.
  /// Side effects: None.
  /// Notes: Used by the bangumi.tv by-id fetch, whose relations arrive from a
  /// second request.
  AnimeSearchResult withRelations(List<AnimeExternalRelation> relations) =>
      AnimeSearchResult(
        source: source,
        sourceUrl: sourceUrl,
        title: title,
        titleJa: titleJa,
        titleRomaji: titleRomaji,
        titleEn: titleEn,
        synonyms: synonyms,
        episodes: episodes,
        firstAirDate: firstAirDate,
        airDayOfWeek: airDayOfWeek,
        airTime: airTime,
        endDate: endDate,
        format: format,
        status: status,
        durationMinutes: durationMinutes,
        genres: genres,
        studios: studios,
        score: score,
        scoreMax: scoreMax,
        scoreVotes: scoreVotes,
        scoreRank: scoreRank,
        coverImageUrl: coverImageUrl,
        summary: summary,
        relations: relations,
      );

  /// Purpose: Return the best title to show as the result's headline.
  /// Inputs: None.
  /// Returns: `String`.
  /// Side effects: None.
  /// Notes: Falls back through the known titles before giving up.
  String get displayTitle {
    final titles = allTitles;
    return titles.isEmpty ? '?' : titles.first;
  }

  /// Purpose: Serialize a fetched result so it can be cached on disk.
  /// Inputs: None.
  /// Returns: `Map<String, dynamic>` holding only the non-null fields.
  /// Side effects: None.
  /// Notes: Backs the background update cache, which downloads a candidate once
  /// and then applies it without going back to the network. Null and empty
  /// fields are omitted so the cache file stays small and readable.
  /// `firstAirDate` and `endDate` are calendar days, not instants — they are
  /// written as-is and read back without a UTC conversion, matching
  /// `_parseCalendarDate` in the anime model.
  Map<String, dynamic> toJson() => {
    'source': source,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (title != null) 'title': title,
    if (titleJa != null) 'titleJa': titleJa,
    if (titleRomaji != null) 'titleRomaji': titleRomaji,
    if (titleEn != null) 'titleEn': titleEn,
    if (synonyms.isNotEmpty) 'synonyms': synonyms,
    if (episodes != null) 'episodes': episodes,
    if (firstAirDate != null) 'firstAirDate': firstAirDate!.toIso8601String(),
    if (airDayOfWeek != null) 'airDayOfWeek': airDayOfWeek,
    if (airTime != null) 'airTime': airTime,
    if (endDate != null) 'endDate': endDate!.toIso8601String(),
    if (format != null) 'format': format,
    if (status != null) 'status': status,
    if (durationMinutes != null) 'durationMinutes': durationMinutes,
    if (genres.isNotEmpty) 'genres': genres,
    if (studios.isNotEmpty) 'studios': studios,
    if (score != null) 'score': score,
    'scoreMax': scoreMax,
    if (scoreVotes != null) 'scoreVotes': scoreVotes,
    if (scoreRank != null) 'scoreRank': scoreRank,
    if (coverImageUrl != null) 'coverImageUrl': coverImageUrl,
    if (summary != null) 'summary': summary,
    if (relations.isNotEmpty)
      'relations': [for (final r in relations) r.toJson()],
  };

  /// Purpose: Rebuild a cached result from its JSON form.
  /// Inputs: `json`.
  /// Returns: A new `AnimeSearchResult`.
  /// Side effects: None.
  /// Notes: Every field is defensive — a cache written by a newer build, or
  /// hand-edited, yields nulls rather than throwing. `source` falls back to an
  /// empty string so a malformed entry is still readable and can be discarded
  /// by the caller.
  factory AnimeSearchResult.fromJson(Map<String, dynamic> json) {
    List<String> stringList(Object? value) =>
        value is List ? value.whereType<String>().toList() : const <String>[];
    DateTime? date(Object? value) =>
        value is String ? DateTime.tryParse(value) : null;
    double? number(Object? value) => value is num ? value.toDouble() : null;

    return AnimeSearchResult(
      source: json['source'] is String ? json['source'] as String : '',
      sourceUrl: json['sourceUrl'] as String?,
      title: json['title'] as String?,
      titleJa: json['titleJa'] as String?,
      titleRomaji: json['titleRomaji'] as String?,
      titleEn: json['titleEn'] as String?,
      synonyms: stringList(json['synonyms']),
      episodes: json['episodes'] is int ? json['episodes'] as int : null,
      firstAirDate: date(json['firstAirDate']),
      airDayOfWeek: json['airDayOfWeek'] is int
          ? json['airDayOfWeek'] as int
          : null,
      airTime: json['airTime'] as String?,
      endDate: date(json['endDate']),
      format: json['format'] as String?,
      status: json['status'] as String?,
      durationMinutes: json['durationMinutes'] is int
          ? json['durationMinutes'] as int
          : null,
      genres: stringList(json['genres']),
      studios: stringList(json['studios']),
      score: number(json['score']),
      scoreMax: number(json['scoreMax']) ?? 10,
      scoreVotes: json['scoreVotes'] is int ? json['scoreVotes'] as int : null,
      scoreRank: json['scoreRank'] is int ? json['scoreRank'] as int : null,
      coverImageUrl: json['coverImageUrl'] as String?,
      summary: json['summary'] as String?,
      relations: [
        if (json['relations'] is List)
          for (final r in json['relations'] as List)
            if (r is Map)
              AnimeExternalRelation.fromJson(Map<String, dynamic>.from(r)),
      ],
    );
  }
}

/// Source display names, also used as the keys of per-source result maps.
class AnimeSearchSource {
  /// Purpose: Prevent direct instantiation and expose only static members.
  /// Inputs: None.
  /// Returns: A new `AnimeSearchSource._` instance.
  /// Side effects: None.
  /// Notes: None.
  const AnimeSearchSource._();

  static const bangumi = 'bangumi.tv';
  static const mal = 'MyAnimeList';
  static const anilist = 'AniList';
  static const acgsecrets = 'acgsecrets.hk';
  static const filmarks = 'filmarks.com';

  /// Every source `searchAll` queries, in display order.
  static const all = [bangumi, mal, anilist, acgsecrets, filmarks];
}

/// High-confidence cluster of metadata results referring to the same anime
/// across different databases (e.g. Bangumi, acgsecrets.hk, AniList, MAL).
class MergedAnimeCandidate {
  /// Member results ordered by descending relevance / source priority.
  final List<AnimeSearchResult> items;

  /// Purpose: Group corroborated metadata results for one anime work.
  /// Inputs: Non-empty `items`.
  /// Returns: Merged candidate.
  /// Side effects: None.
  /// Notes: Callers inspect `items` for consensus or per-source field picking.
  MergedAnimeCandidate(List<AnimeSearchResult> items)
    : assert(items.isNotEmpty),
      items = List.unmodifiable(items);

  /// Representative first result for fallback display.
  AnimeSearchResult get primary => items.first;

  /// Source names contributing to this cluster.
  List<String> get sources => [for (final item in items) item.source];

  /// Preferred display title across merged sources.
  String get displayTitle {
    for (final item in items) {
      if (item.title != null && item.title!.trim().isNotEmpty) {
        return item.title!.trim();
      }
    }
    return primary.displayTitle;
  }

  /// Best available Japanese title across merged sources.
  String? get titleJa {
    for (final item in items) {
      if (item.titleJa != null && item.titleJa!.trim().isNotEmpty) {
        return item.titleJa!.trim();
      }
    }
    return null;
  }

  /// Best available cover URL across merged sources.
  String? get coverImageUrl {
    for (final item in items) {
      if (item.coverImageUrl != null && item.coverImageUrl!.trim().isNotEmpty) {
        return item.coverImageUrl!.trim();
      }
    }
    return null;
  }

  /// First available premiere date across merged sources.
  DateTime? get firstAirDate {
    for (final item in items) {
      if (item.firstAirDate != null) return item.firstAirDate;
    }
    return null;
  }

  /// First positive episode count across merged sources, or fallback.
  int? get episodes {
    for (final item in items) {
      if (item.episodes != null && item.episodes! > 0) return item.episodes;
    }
    return primary.episodes;
  }

  /// All distinct non-empty source URLs across merged sources.
  List<String> get sourceUrls => {
    for (final item in items)
      if (item.sourceUrl != null && item.sourceUrl!.trim().isNotEmpty)
        item.sourceUrl!.trim(),
  }.toList();

  /// All distinct titles across every merged source.
  List<String> get allTitles =>
      {for (final item in items) ...item.allTitles}.toList();
}

/// Live progress of one round of [MetadataClient.searchAll].
///
/// A search is slow for a reason worth showing: each source has its own 10–15
/// second timeout, and sources that come back empty are queried a second time
/// with titles harvested from the first round. Without this a user watches a
/// bare spinner for up to half a minute with no way to tell work from a hang.
///
/// Each round reports **its own denominator** — the second round only re-queries
/// the sources that found nothing — so the bar fills twice rather than jumping
/// backwards when the total grows mid-search.
class AnimeSearchProgress {
  /// 1 for the first pass, 2 for the cross-language backfill pass.
  final int round;

  /// The sources this round actually queries, in display order.
  final List<String> sources;

  /// Result count per source, for the sources that have answered.
  final Map<String, int> counts;

  /// Sources whose request threw or timed out.
  final Set<String> failed;

  /// Purpose: Create an immutable search progress snapshot.
  /// Inputs: `round`, `sources`, `counts`, `failed`.
  /// Returns: A new `AnimeSearchProgress` instance.
  /// Side effects: None.
  /// Notes: None.
  const AnimeSearchProgress({
    required this.round,
    required this.sources,
    this.counts = const {},
    this.failed = const {},
  });

  /// Purpose: Count the sources that have answered.
  /// Inputs: None.
  /// Returns: `int`.
  /// Side effects: None.
  /// Notes: A failed source counts as answered — it is no longer being waited on.
  int get done => counts.length;

  /// Purpose: Count the sources this round is waiting on in total.
  /// Inputs: None.
  /// Returns: `int`.
  /// Side effects: None.
  /// Notes: None.
  int get total => sources.length;

  /// Purpose: Return the completed fraction of this round.
  /// Inputs: None.
  /// Returns: `double?` in 0..1, or `null` when no source is being queried.
  /// Side effects: None.
  /// Notes: Bind this to a `LinearProgressIndicator.value` directly.
  double? get fraction =>
      total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;

  /// Purpose: Report whether one source is still being waited on.
  /// Inputs: `source`.
  /// Returns: `bool`.
  /// Side effects: None.
  /// Notes: None.
  bool isPending(String source) => !counts.containsKey(source);
}

class MetadataClient {
  final String userAgent;
  final String Function(String) toSimplified, toTraditional;
  final List<MetadataAdapter> Function(MetadataClient)? registry;

  /// Purpose: Configure application identity, script conversion and enabled databases.
  /// Inputs: User agent, converters and optional registry factory.
  /// Returns: Independent metadata client.
  /// Side effects: None.
  /// Notes: Registry order also controls result ordering.
  MetadataClient({
    required this.userAgent,
    required this.toSimplified,
    required this.toTraditional,
    this.registry,
  });
  late final List<MetadataAdapter> adapters = List.unmodifiable(
    registry?.call(this) ?? defaults,
  );

  /// Purpose: Provide the built-in source list for composition.
  /// Inputs: None.
  /// Returns: Adapters bound to this client.
  /// Side effects: None.
  /// Notes: Consumers can filter, replace or extend this list.
  List<MetadataAdapter> get defaults => [
    bangumiAdapter,
    malAdapter,
    anilistAdapter,
    acgsecretsAdapter,
    filmarksAdapter,
  ];

  /// Purpose: Resolve a URL to the first adapter claiming it.
  /// Inputs: External page URL.
  /// Returns: Matching source and opaque identifier.
  /// Side effects: None.
  /// Notes: Only HTTP(S) pages can be refreshed.
  (MetadataAdapter, String)? resolve(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) return null;
    for (final adapter in adapters) {
      final id = adapter.identify?.call(uri);
      if (id != null) return (adapter, id);
    }
    return null;
  }

  /// Purpose: Dispatch a direct refresh to its owner.
  /// Inputs: Page URL.
  /// Returns: Normalized metadata or null.
  /// Side effects: Provider requests.
  /// Notes: Search-only providers never receive refresh work.
  Future<AnimeSearchResult?> fetchByUrl(String url) async {
    final target = resolve(url);
    if (target == null) return null;
    return target.$1.refresh!(target.$2);
  }

  /// Minimum relevance a phase-one hit needs before its titles are trusted as
  /// cross-language backfill queries.
  static const _backfillMinRelevance = 0.45;

  /// Maximum number of harvested titles carried into the phase-two round.
  static const _maxBackfillTitles = 3;

  /// Relevance bonus for a result that carries a title in the UI's language.
  /// Kept far below the spread between a good and a bad fuzzy match so it only
  /// ever settles near-ties.
  static const _languageBonus = 0.05;

  // ──── Public API ────

  /// Purpose: Search all sources in parallel and return combined results.
  /// Inputs: `query`; `preferredLanguage` — the UI language tag (e.g. `zh_TW`,
  /// `ja`); results carrying a title in that language win a near-tie;
  /// `onProgress` — optional, receives an [AnimeSearchProgress] when each round
  /// starts and again as each source answers.
  /// Returns: `Future<List<AnimeSearchResult>>`.
  /// Side effects: Issues HTTP requests to five external services concurrently,
  /// and to a subset of them a second time when cross-language backfill runs.
  /// Notes: Runs two rounds. Round one sends every source the query variant it
  /// indexes best (Simplified for bangumi.tv, Traditional for acgsecrets.hk,
  /// the Japanese-preferred variant for filmarks.com). Round two re-queries
  /// only the sources that came back empty, using titles harvested from round
  /// one, so a Chinese query can still reach a Japanese-only source. Results
  /// are deduplicated by `sourceUrl` and sorted by descending relevance.
  ///
  /// `onResults`, when given, receives the combined, sorted list so far each
  /// time a source answers with results, so a caller can show them without
  /// waiting for the slowest source. The returned list equals the last list
  /// passed to `onResults` (or is empty when nothing was found).
  Future<List<AnimeSearchResult>> searchAll(
    String query, {
    String? preferredLanguage,
    void Function(AnimeSearchProgress)? onProgress,
    void Function(List<AnimeSearchResult> soFar)? onResults,
  }) async {
    final variants = queryVariants(query);
    final combined = <String, List<AnimeSearchResult>>{};

    void sourceDone(String source, List<AnimeSearchResult> results) {
      if (results.isEmpty) return;
      combined[source] = [...?combined[source], ...results];
      onResults?.call(_combine(combined, variants, preferredLanguage));
    }

    final firstRound = await _runRound(
      queries: {
        for (final a in adapters)
          a.name: switch (a.language) {
            QueryLanguage.simplified => toSimplified(query),
            QueryLanguage.traditional => toTraditional(query),
            _ => query,
          },
      },
      onProgress: onProgress,
      onSourceDone: sourceDone,
    );
    final backfill = _harvestBackfillTitles(firstRound, variants);
    if (backfill.hasAny) {
      final queries = {
        for (final a in adapters)
          if (firstRound[a.name]?.isEmpty ?? true)
            a.name: switch (a.language) {
              QueryLanguage.simplified => backfill.chinese,
              QueryLanguage.traditional => backfill.chineseTraditional,
              QueryLanguage.japanese => backfill.japanese,
              QueryLanguage.global => backfill.latin ?? backfill.japanese,
            },
      };
      if (queries.isNotEmpty)
        await _runRound(
          queries: queries,
          round: 2,
          onProgress: onProgress,
          onSourceDone: sourceDone,
        );
    }
    return _combine(combined, variants, preferredLanguage);
  }

  /// Inputs: `bySource` — results keyed by source name; `variants` — from
  /// [queryVariants]; `preferredLanguage`.
  /// Returns: `List<AnimeSearchResult>` — deduplicated by `sourceUrl` (falling
  /// back to a title), sorted by descending [relevance], ties by source name.
  /// Side effects: None.
  /// Notes: Called after every source answers, so the order depends only on
  /// the results, never on which source happened to answer first.
  List<AnimeSearchResult> _combine(
    Map<String, List<AnimeSearchResult>> bySource,
    List<String> variants,
    String? preferredLanguage,
  ) {
    // Deduplicate by sourceUrl, preserving source order.
    final seen = <String>{};
    final deduped = <AnimeSearchResult>[];
    for (final source in adapters.map((a) => a.name)) {
      for (final r in bySource[source] ?? const <AnimeSearchResult>[]) {
        final key = r.sourceUrl ?? r.title ?? r.titleJa ?? '';
        if (seen.add(key)) deduped.add(r);
      }
    }

    deduped.sort((a, b) {
      final cmp = relevance(
        b,
        variants,
        preferredLanguage: preferredLanguage,
      ).compareTo(relevance(a, variants, preferredLanguage: preferredLanguage));
      if (cmp != 0) return cmp;
      return a.source.compareTo(b.source);
    });
    return deduped;
  }

  /// Purpose: Build the Simplified/Traditional query variants used everywhere.
  /// Inputs: `query`.
  /// Returns: `List<String>` — the raw query first, then any distinct variants.
  /// Side effects: None.
  /// Notes: Public so the search dialog can score results with the same variant
  /// set the service searched with, instead of re-deriving it.
  List<String> queryVariants(String query) {
    final trimmed = query.trim();
    return <String>{
      trimmed,
      toSimplified(trimmed),
      toTraditional(trimmed),
    }.where((v) => v.isNotEmpty).toList();
  }

  /// Purpose: Score how well a result matches a set of query variants.
  /// Inputs: `result`, `queries`; `preferredLanguage` — the UI language tag
  /// (e.g. `zh_TW`, `ja`) whose titles should win a near-tie.
  /// Returns: `double` in `0.0..1.05`.
  /// Side effects: None.
  /// Notes: Scores every known title of the result and keeps the best, so a hit
  /// whose Japanese title matches a Japanese query ranks as highly as one whose
  /// Chinese title matches a Chinese query. When `preferredLanguage` is given,
  /// a result that carries a title in that language gets `_languageBonus` added
  /// — small enough that it only reorders results that already match about
  /// equally well, never enough to lift a worse match above a better one.
  double relevance(
    AnimeSearchResult result,
    List<String> queries, {
    String? preferredLanguage,
  }) {
    double best = 0;
    for (final title in result.allTitles) {
      final s = bestSimilarity(title, queries);
      if (s > best) best = s;
    }
    return best + _languageBonus * _languageAffinity(result, preferredLanguage);
  }

  static final _mergeSeasonCjk = RegExp(r'第\s*([一二三四五六七八九十\d]+)\s*[季期部]');
  static final _mergeSeasonLatin = [
    RegExp(r'season\s*(\d+)', caseSensitive: false),
    RegExp(r'(\d+)(?:st|nd|rd|th)\s+season', caseSensitive: false),
    RegExp(r'\bS(\d+)\b'),
    RegExp(r'part\s*(\d+)', caseSensitive: false),
  ];
  static final _mergeBareKi = RegExp(r'(?<![\d第])(\d+)\s*期');
  static final _mergeTrailingRoman = RegExp(r'\s+(II|III|IV)\s*$');

  /// Purpose: Parse a season ordinal from a result's titles to prevent cross-season merging.
  /// Inputs: Search result.
  /// Returns: Season integer (2+) or null when unmarked/season 1.
  /// Side effects: None.
  /// Notes: Treats explicit season 1 and unmarked titles consistently when comparing.
  int? _resultSeason(AnimeSearchResult r) {
    int? parse(String text) {
      final cjk = _mergeSeasonCjk.firstMatch(text);
      if (cjk != null) {
        final raw = cjk.group(1)!;
        final n = int.tryParse(raw);
        if (n != null) return n;
        const digits = '一二三四五六七八九';
        if (raw == '十') return 10;
        if (raw.length == 1) {
          final i = digits.indexOf(raw);
          if (i >= 0) return i + 1;
        }
      }
      for (final p in _mergeSeasonLatin) {
        final m = p.firstMatch(text);
        if (m != null) return int.tryParse(m.group(1)!);
      }
      final ki = _mergeBareKi.firstMatch(text);
      if (ki != null) return int.tryParse(ki.group(1)!);
      final rom = _mergeTrailingRoman.firstMatch(text);
      if (rom != null) {
        return const {'II': 2, 'III': 3, 'IV': 4}[rom.group(1)!];
      }
      return null;
    }

    for (final title in r.allTitles) {
      final n = parse(title);
      if (n != null && n > 1) return n;
    }
    return null;
  }

  /// Purpose: Report whether two search results from distinct sources confidently refer to the same anime.
  /// Inputs: Two search results.
  /// Returns: True only when titles match strongly and season, date and format guards agree.
  /// Side effects: None.
  /// Notes: Conservative by design; uncertain pairs remain separate for manual inspection.
  bool _isSameAnime(AnimeSearchResult a, AnimeSearchResult b) {
    if (a.source == b.source) {
      return a.sourceUrl != null &&
          a.sourceUrl!.isNotEmpty &&
          a.sourceUrl == b.sourceUrl;
    }
    final fmtA = a.format?.toUpperCase();
    final fmtB = b.format?.toUpperCase();
    if (fmtA != null && fmtB != null) {
      final movieA = fmtA == 'MOVIE';
      final movieB = fmtB == 'MOVIE';
      if (movieA != movieB) return false;
    }
    if (a.firstAirDate != null && b.firstAirDate != null) {
      if (a.firstAirDate!.difference(b.firstAirDate!).inDays.abs() > 45) {
        return false;
      }
    }
    if (_resultSeason(a) != _resultSeason(b)) return false;

    final keysA = {for (final t in a.allTitles) foldTitle(t)}
      ..removeWhere((k) => k.isEmpty);
    final keysB = {for (final t in b.allTitles) foldTitle(t)}
      ..removeWhere((k) => k.isEmpty);
    if (keysA.intersection(keysB).isNotEmpty) return true;

    final closeDates =
        a.firstAirDate != null &&
        b.firstAirDate != null &&
        a.firstAirDate!.difference(b.firstAirDate!).inDays.abs() <= 14;
    if (closeDates) {
      for (final ka in keysA) {
        for (final kb in keysB) {
          if (ka.length >= 3 &&
              kb.length >= 3 &&
              orderedSimilarity(ka, kb) >= 0.88) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Purpose: Cluster high-confidence cross-source hits referring to the same anime.
  /// Inputs: Raw search results, optional query variants and UI language tag for ordering.
  /// Returns: Ranked list of `MergedAnimeCandidate` entries.
  /// Side effects: None.
  /// Notes: Never merges distinct items from the same source or conflicting seasons/dates.
  List<MergedAnimeCandidate> mergeResults(
    List<AnimeSearchResult> results, {
    List<String> queryVariants = const [],
    String? preferredLanguage,
  }) {
    final clusters = <List<AnimeSearchResult>>[];
    for (final item in results) {
      List<AnimeSearchResult>? target;
      for (final cluster in clusters) {
        if (cluster.any((existing) => existing.source == item.source)) continue;
        if (cluster.any((existing) => _isSameAnime(existing, item))) {
          target = cluster;
          break;
        }
      }
      if (target != null) {
        target.add(item);
      } else {
        clusters.add([item]);
      }
    }
    final merged = [for (final c in clusters) MergedAnimeCandidate(c)];
    if (queryVariants.isNotEmpty) {
      double clusterScore(MergedAnimeCandidate c) {
        var best = 0.0;
        for (final item in c.items) {
          final s = relevance(
            item,
            queryVariants,
            preferredLanguage: preferredLanguage,
          );
          if (s > best) best = s;
        }
        // Small corroboration tie-break favoring multi-source confirmed matches.
        return best + (c.items.length - 1) * 0.01;
      }

      merged.sort((a, b) => clusterScore(b).compareTo(clusterScore(a)));
    }
    return merged;
  }

  /// Purpose: Report whether a result carries a title in the user's UI language.
  /// Inputs: `result`, `languageTag`.
  /// Returns: `double` — `1` when it does, `0` otherwise.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. A `zh` UI wants the
  /// Chinese-titled hit first, a `ja` UI the Japanese-titled one, and any other
  /// (Latin-script) UI one that actually has an English or romanized title.
  double _languageAffinity(AnimeSearchResult result, String? languageTag) {
    if (languageTag == null || languageTag.isEmpty) return 0;
    final lang = languageTag.toLowerCase();
    if (lang.startsWith('ja')) {
      final ja = result.titleJa;
      return ja != null && _containsJapanese(ja) ? 1 : 0;
    }
    if (lang.startsWith('zh')) {
      final cn = result.title;
      return cn != null && _isLikelyChinese(cn) ? 1 : 0;
    }
    return result.titleEn != null || result.titleRomaji != null ? 1 : 0;
  }

  /// Inputs: `urls`.
  /// Returns: `Future<List<AnimeSearchResult>>` — only the fetches that
  /// succeeded, in completion-independent input order.
  /// Side effects: One HTTP request per recognized URL, issued in parallel.
  /// Notes: A failing or unrecognized URL is skipped rather than failing the
  /// whole refresh, matching how `searchAll` tolerates a dead source.
  Future<List<AnimeSearchResult>> refreshAll(Iterable<String> urls) async {
    final distinct = urls.where((u) => u.trim().isNotEmpty).toSet().toList();
    if (distinct.isEmpty) return [];
    final fetched = await Future.wait(
      distinct.map((u) => fetchByUrl(u).catchError((_) => null)),
    );
    return fetched.whereType<AnimeSearchResult>().toList();
  }

  // ──── Round orchestration ────

  /// Test-only replacements for the per-source fetchers, keyed by source name.
  /// Lets the round logic be exercised without the network; always null in
  /// the app.

  Map<String, Future<List<AnimeSearchResult>> Function(String query)>?
  debugSourceOverrides;

  /// Purpose: Query the requested sources once, in parallel, tolerating failures.
  /// Inputs: `queries` keyed by adapter name. `round` labels the progress and
  /// `onProgress` receives one snapshot when the round starts and one more as
  /// each source answers; `onSourceDone` receives each source's results as
  /// soon as that source answers successfully.
  /// Returns: `Future<Map<String, List<AnimeSearchResult>>>` keyed by source name.
  /// Side effects: One HTTP request per non-null, non-blank query, unless
  /// [debugSourceOverrides] replaces the fetcher.
  /// Notes: Missing queries skip that source in this round.
  Future<Map<String, List<AnimeSearchResult>>> _runRound({
    required Map<String, String?> queries,

    int round = 1,
    void Function(AnimeSearchProgress)? onProgress,
    void Function(String source, List<AnimeSearchResult> results)? onSourceDone,
  }) async {
    final active = <String>[];
    final counts = <String, int>{};
    final failed = <String>{};

    void emit() {
      onProgress?.call(
        AnimeSearchProgress(
          round: round,
          sources: List.unmodifiable(active),
          counts: Map.unmodifiable(counts),
          failed: Set.unmodifiable(failed),
        ),
      );
    }

    Future<List<AnimeSearchResult>> run(
      String source,
      String? query,
      Future<List<AnimeSearchResult>> Function(String) fetch,
    ) {
      if (query == null || query.trim().isEmpty) {
        return Future.value(const <AnimeSearchResult>[]);
      }
      active.add(source);
      final fetcher = debugSourceOverrides?[source] ?? fetch;
      return Future.sync(() => fetcher(query.trim()))
          .then((results) {
            counts[source] = results.length;
            // Results first, then progress: a listener reacting to the
            // progress snapshot already sees this source's results.
            onSourceDone?.call(source, results);
            emit();
            return results;
          })
          .catchError((Object _) {
            // A source that threw and a source that found nothing are very
            // different things to a user staring at a slow dialog, so the
            // failure is recorded rather than flattened into "0 results".
            counts[source] = 0;
            failed.add(source);
            emit();
            return <AnimeSearchResult>[];
          });
    }

    final futures = {
      for (final a in adapters) a.name: run(a.name, queries[a.name], a.search),
    };

    // `active` is complete only once every `run` call above has returned, so
    // the "everything pending" snapshot is published here rather than inside
    // `run`. The fetch callbacks cannot have fired yet — they are async.
    emit();

    final resolved = await Future.wait(futures.values);
    final keys = futures.keys.toList();
    return {for (int i = 0; i < keys.length; i++) keys[i]: resolved[i]};
  }

  /// Purpose: Pick cross-language titles from round one to search with in round two.
  /// Inputs: `round`, `queryVariants`.
  /// Returns: `_BackfillTitles`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Only titles from hits
  /// scoring at least `_backfillMinRelevance` are trusted, so a stray unrelated
  /// hit cannot hijack the second round.
  _BackfillTitles _harvestBackfillTitles(
    Map<String, List<AnimeSearchResult>> round,
    List<String> queryVariants,
  ) {
    final confident = <AnimeSearchResult>[];
    for (final results in round.values) {
      for (final r in results) {
        if (relevance(r, queryVariants) >= _backfillMinRelevance) {
          confident.add(r);
        }
        if (confident.length >= _maxBackfillTitles * 2) break;
      }
    }

    String? japanese;
    String? latin;
    String? chinese;
    for (final r in confident) {
      japanese ??= [
        r.titleJa,
        ...r.synonyms,
      ].whereType<String>().where(_containsJapanese).firstOrNull;
      latin ??= [
        r.titleRomaji,
        r.titleEn,
        // bangumi.tv has no romaji/English field — it files both under 别名.
        ...r.synonyms,
      ].whereType<String>().where(_isLatinScript).firstOrNull;
      chinese ??= [
        r.title,
        ...r.synonyms,
      ].whereType<String>().where(_isLikelyChinese).firstOrNull;
      if (japanese != null && latin != null && chinese != null) break;
    }

    return _BackfillTitles(
      japanese: japanese,
      latin: latin,
      chinese: chinese == null ? null : toSimplified(chinese),
      chineseTraditional: chinese == null ? null : toTraditional(chinese),
    );
  }

  /// Purpose: Check if a string contains Japanese kana characters.
  /// Inputs: `s`.
  /// Returns: `bool`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Kanji-only strings do
  /// not count, because Kanji alone cannot separate Japanese from Chinese.
  bool _containsJapanese(String s) {
    for (final c in s.runes) {
      // Hiragana: 3040-309F, Katakana: 30A0-30FF
      if ((c >= 0x3040 && c <= 0x309F) || (c >= 0x30A0 && c <= 0x30FF)) {
        return true;
      }
    }
    return false;
  }

  /// Purpose: Check whether a string is written in Latin script.
  /// Inputs: `s`.
  /// Returns: `bool`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. True when the string
  /// holds at least one ASCII letter and no CJK ideograph or Kana, which is
  /// what makes a harvested title safe to send to a romaji/English index.
  bool _isLatinScript(String s) {
    if (s.trim().isEmpty) return false;
    var hasLatin = false;
    for (final c in s.runes) {
      if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        hasLatin = true;
      } else if ((c >= 0x3040 && c <= 0x30FF) || (c >= 0x4E00 && c <= 0x9FFF)) {
        return false;
      }
    }
    return hasLatin;
  }

  /// Purpose: Check whether a string reads as Chinese rather than Japanese.
  /// Inputs: `s`.
  /// Returns: `bool`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. True when the string
  /// contains CJK ideographs but no Kana — the practical test for "this title
  /// is safe to send to a Chinese-language source".
  bool _isLikelyChinese(String s) {
    if (_containsJapanese(s)) return false;
    for (final c in s.runes) {
      // CJK Unified Ideographs.
      if (c >= 0x4E00 && c <= 0x9FFF) return true;
    }
    return false;
  }

  // ──── Relations ────

  /// AniList `relationType(version: 2)` values, normalised.
  static const _aniListRelationTypes = {
    'PREQUEL': AnimeRelationType.prequel,
    'SEQUEL': AnimeRelationType.sequel,
    'PARENT': AnimeRelationType.parent,
    'SIDE_STORY': AnimeRelationType.sideStory,
    'SUMMARY': AnimeRelationType.summary,
    'COMPILATION': AnimeRelationType.summary,
    'SPIN_OFF': AnimeRelationType.spinOff,
    'ALTERNATIVE': AnimeRelationType.alternative,
  };

  /// Jikan (MyAnimeList) relation names, normalised.
  static const _jikanRelationTypes = {
    'Prequel': AnimeRelationType.prequel,
    'Sequel': AnimeRelationType.sequel,
    'Parent Story': AnimeRelationType.parent,
    'Full Story': AnimeRelationType.parent,
    'Side Story': AnimeRelationType.sideStory,
    'Summary': AnimeRelationType.summary,
    'Spin-Off': AnimeRelationType.spinOff,
    'Alternative Setting': AnimeRelationType.alternative,
    'Alternative Version': AnimeRelationType.alternative,
  };

  /// bangumi.tv relation names, normalised. Checked against the live
  /// `/v0/subjects/{id}/subjects` endpoint on 2026-09-24.
  static const _bangumiRelationTypes = {
    '前传': AnimeRelationType.prequel,
    '续集': AnimeRelationType.sequel,
    '主线故事': AnimeRelationType.parent,
    '番外篇': AnimeRelationType.sideStory,
    '总集篇': AnimeRelationType.summary,
    '衍生': AnimeRelationType.spinOff,
    '不同演绎': AnimeRelationType.alternative,
    '不同世界观': AnimeRelationType.alternative,
  };

  /// Purpose: Build one relation from a source's raw relation name.
  /// Inputs: `source`, `raw` — the source's own name; `table`; `targetUrl`,
  /// `title`, `format`.
  /// Returns: `AnimeExternalRelation`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. A name the table does
  /// not know becomes `other`, with the raw name kept as `rawType`.
  AnimeExternalRelation _relation(
    String source,
    String raw,
    Map<String, AnimeRelationType> table, {
    String? targetUrl,
    String? title,
    String? format,
  }) {
    final type = table[raw];
    return AnimeExternalRelation(
      source: source,
      type: type ?? AnimeRelationType.other,
      targetUrl: targetUrl,
      title: title,
      format: format,
      extraJson: type == null ? {'rawType': raw} : const {},
    );
  }

  /// Purpose: Map AniList relation edges onto relations.
  /// Inputs: `m` — a media object from the by-id query.
  /// Returns: `List<AnimeExternalRelation>` — anime targets only; empty when
  /// the object carries no `relations` (search results).
  /// Side effects: None.
  /// Notes: The title is the native one where known, else romaji, else English.

  List<AnimeExternalRelation> mapAniListRelations(Map<String, dynamic> m) {
    final edges = (m['relations'] as Map?)?['edges'];
    if (edges is! List) return const [];
    final out = <AnimeExternalRelation>[];
    for (final edge in edges) {
      if (edge is! Map) continue;
      final node = edge['node'];
      final raw = edge['relationType'];
      if (node is! Map || raw is! String || node['type'] != 'ANIME') continue;
      final titles = node['title'] is Map ? node['title'] as Map : const {};
      final id = node['id'];
      out.add(
        _relation(
          AnimeSearchSource.anilist,
          raw,
          _aniListRelationTypes,
          targetUrl:
              node['siteUrl'] as String? ??
              (id is int ? 'https://anilist.co/anime/$id' : null),
          title:
              titles['native'] as String? ??
              titles['romaji'] as String? ??
              titles['english'] as String?,
          format: node['format'] as String?,
        ),
      );
    }
    return out;
  }

  /// Purpose: Map Jikan's `/full` relations onto relations.
  /// Inputs: `m` — an anime object from `/anime/{id}/full`.
  /// Returns: `List<AnimeExternalRelation>` — entries whose `type` is `anime`.
  /// Side effects: None.
  /// Notes: Search results carry no `relations`, so they map to an empty list.

  List<AnimeExternalRelation> mapJikanRelations(Map<String, dynamic> m) {
    final groups = m['relations'];
    if (groups is! List) return const [];
    final out = <AnimeExternalRelation>[];
    for (final group in groups) {
      if (group is! Map || group['relation'] is! String) continue;
      final entries = group['entry'];
      if (entries is! List) continue;
      for (final e in entries) {
        if (e is! Map || e['type'] != 'anime') continue;
        final id = e['mal_id'];
        out.add(
          _relation(
            AnimeSearchSource.mal,
            group['relation'] as String,
            _jikanRelationTypes,
            targetUrl: id is int ? 'https://myanimelist.net/anime/$id' : null,
            title: e['name'] as String?,
          ),
        );
      }
    }
    return out;
  }

  /// Purpose: Map bangumi.tv's related-subjects list onto relations.
  /// Inputs: `list` — the body of `GET /v0/subjects/{id}/subjects`.
  /// Returns: `List<AnimeExternalRelation>` — anime targets (`type == 2`) only.
  /// Side effects: None.
  /// Notes: The title is `name_cn` when present, else `name`.

  List<AnimeExternalRelation> mapBangumiRelations(List<dynamic> list) {
    final out = <AnimeExternalRelation>[];
    for (final s in list) {
      if (s is! Map || s['type'] != 2 || s['relation'] is! String) continue;
      final id = s['id'];
      final cn = s['name_cn'];
      out.add(
        _relation(
          AnimeSearchSource.bangumi,
          s['relation'] as String,
          _bangumiRelationTypes,
          targetUrl: id is int ? 'https://bgm.tv/subject/$id' : null,
          title: cn is String && cn.isNotEmpty ? cn : s['name'] as String?,
        ),
      );
    }
    return out;
  }

  /// Purpose: Build a `DateTime` from an AniList `{year, month, day}` object.
  /// Inputs: `value`.
  /// Returns: `DateTime?` — `null` unless all three parts are present.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. AniList leaves parts
  /// null for unannounced dates, and a partial date cannot be scheduled.
  DateTime? _aniListDate(Object? value) {
    if (value is! Map) return null;
    final year = value['year'];
    final month = value['month'];
    final day = value['day'];
    if (year is! int || month is! int || day is! int) return null;
    return DateTime(year, month, day);
  }

  /// Purpose: Pick the airing timestamp that best describes the broadcast slot.
  /// Inputs: `m` — an AniList media object.
  /// Returns: `int?` — a Unix timestamp in seconds, or `null` when unscheduled.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Prefers
  /// `nextAiringEpisode` for a currently-airing show, and falls back to the
  /// first `airingSchedule` node so finished shows still yield a real slot.
  int? _aniListFirstAiringAt(Map<String, dynamic> m) {
    final next = m['nextAiringEpisode'];
    if (next is Map && next['airingAt'] is int) return next['airingAt'] as int;
    final schedule = m['airingSchedule'];
    if (schedule is Map) {
      final nodes = schedule['nodes'];
      if (nodes is List) {
        for (final node in nodes) {
          if (node is Map && node['airingAt'] is int) {
            return node['airingAt'] as int;
          }
        }
      }
    }
    return null;
  }

  // ──── Shared helpers ────

  /// Hour before which a Japan-time airing still belongs to the previous day's
  /// late-night block. 04:00 is the broadcast industry's programming-day
  /// boundary, and the one the `25:00`-style `airTime` convention assumes.
  static const _lateNightBoundaryHour = 4;

  /// Purpose: Map a Japan-time airing moment onto the broadcast slot it is filed under.
  /// Inputs: `weekday` (1..7), `hour`, `minute` — all in Japan time.
  /// Returns: A record of the slot's `weekday`, its `time` (`HH:mm`, hour ≥ 24
  /// for late-night), and `dayShift` — how many days earlier the slot's calendar
  /// date sits than the wall-clock date.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Japanese scheduling
  /// files everything before 04:00 under the *previous* evening: a show at
  /// 01:00 Thursday is "Wednesday 25:00" and belongs on Wednesday's calendar
  /// row. `Anime.getEpisodeCalendarDate` ignores `airTime` entirely and places
  /// an episode purely from `firstAirDate` + `airDayOfWeek`, so reporting the
  /// raw wall-clock weekday would put every late-night episode one day late.
  /// Callers must apply `dayShift` to the first-air date as well, or the two
  /// fields disagree and the forward-snap pushes episode 1 a week out.
  ({int weekday, String time, int dayShift}) _jstBroadcastSlot(
    int weekday,
    int hour,
    int minute,
  ) {
    final mm = minute.toString().padLeft(2, '0');
    if (hour < _lateNightBoundaryHour) {
      // 1 (Mon) .. 7 (Sun): stepping back from Monday wraps to Sunday.
      final previous = weekday == DateTime.monday
          ? DateTime.sunday
          : weekday - 1;
      return (weekday: previous, time: '${hour + 24}:$mm', dayShift: 1);
    }
    return (
      weekday: weekday,
      time: '${hour.toString().padLeft(2, '0')}:$mm',
      dayShift: 0,
    );
  }

  /// Purpose: Move a first-air date back onto the late-night slot's calendar day.
  /// Inputs: `airDate`, `slot`, `clockWeekday` — the un-shifted wall-clock weekday.
  /// Returns: `DateTime?`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Only shifts when the
  /// source's own first-air date sits on the wall-clock day, which is how both
  /// AniList and MyAnimeList record it. If a source already reports the
  /// programming day, its weekday matches the shifted slot and the date is left
  /// alone — so this cannot double-shift.
  DateTime? _alignFirstAirDateToSlot(
    DateTime? airDate,
    ({int weekday, String time, int dayShift}) slot,
    int clockWeekday,
  ) {
    if (airDate == null || slot.dayShift == 0) return airDate;
    if (airDate.weekday != clockWeekday) return airDate;
    return airDate.subtract(Duration(days: slot.dayShift));
  }

  /// Purpose: Coerce a JSON number into a `double`.
  /// Inputs: `value`.
  /// Returns: `double?`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Sources report scores
  /// as either integers or decimals depending on the endpoint.
  double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    return null;
  }

  /// Purpose: Provide the internal parse day of week helper for this file.
  /// Inputs: `day`.
  /// Returns: `int?`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Matches by 3-letter
  /// prefix, so both `"Monday"` and `"Mondays"` parse.

  int? parseDayOfWeek(String day) {
    final d = day.toLowerCase();
    if (d.startsWith('mon')) return 1;
    if (d.startsWith('tue')) return 2;
    if (d.startsWith('wed')) return 3;
    if (d.startsWith('thu')) return 4;
    if (d.startsWith('fri')) return 5;
    if (d.startsWith('sat')) return 6;
    if (d.startsWith('sun')) return 7;
    return null;
  }

  /// Purpose: Compute the best similarity score of [title] against any of [queries].
  /// Inputs: `title`, `queries`.
  /// Returns: `double` in `0.0..1.0`.
  /// Side effects: None.
  /// Notes: Scores against each query with [_similarity]; callers with
  /// pre-folded strings can score directly through [similarityRaw].
  double bestSimilarity(String title, List<String> queries) {
    double best = 0;
    for (final q in queries) {
      final s = _similarity(title, q);
      if (s > best) best = s;
    }
    return best;
  }

  /// Purpose: Fuzzy similarity of two titles, script- and punctuation-insensitive.
  /// Inputs: `a`, `b`.
  /// Returns: `double` in `0.0..1.0`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Takes the better of
  /// [similarityRaw] on the strings as given and on their [foldTitle] forms,
  /// so a Simplified query scores fully against a Traditional title and
  /// `【推しの子】` against `我推的孩子`-style punctuation variants. Through
  /// 1.5.6 the second pass normalized to Traditional, which is one-to-many
  /// (干 → 幹 or 乾) and therefore missed exactly the pairs it was meant to
  /// catch; Simplified is the many-to-one direction.
  double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    var best = similarityRaw(a, b);
    final fa = foldTitle(a);
    final fb = foldTitle(b);
    if (fa.isNotEmpty && fb.isNotEmpty) {
      final s = similarityRaw(fa, fb);
      if (s > best) best = s;
    }
    return best;
  }

  /// Purpose: The three-measure similarity core on strings exactly as given.
  /// Inputs: `a`, `b`.
  /// Returns: `double` in `0.0..1.0` — the best of LCS-Dice, character-set
  /// Dice, and containment (`0.7 + 0.3 · shorter/longer`).
  /// Side effects: None.
  /// Notes: Public so callers can score pre-folded strings without folding
  /// again per pair; most callers want [_similarity].
  double similarityRaw(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    double best = 0;
    // LCS-based Dice coefficient.
    final lcs = 2.0 * _lcsLength(a, b) / (a.length + b.length);
    if (lcs > best) best = lcs;
    // Character-set Dice coefficient (order-independent).
    final set1 = a.runes.toSet();
    final set2 = b.runes.toSet();
    final shared = set1.intersection(set2).length;
    final dice = 2.0 * shared / (set1.length + set2.length);
    if (dice > best) best = dice;
    // Containment: if one contains the other, high score.
    if (a.contains(b) || b.contains(a)) {
      final shorter = a.length < b.length ? a.length : b.length;
      final longer = a.length > b.length ? a.length : b.length;
      final cont = shorter / longer;
      // Guarantee at least 0.7 for containment.
      final score = 0.7 + 0.3 * cont;
      if (score > best) best = score;
    }
    return best;
  }

  /// Purpose: Order-aware similarity only — LCS-Dice or containment.
  /// Inputs: `a`, `b`.
  /// Returns: `double` in `0.0..1.0`.
  /// Side effects: None.
  /// Notes: The character-set Dice term in [similarityRaw] is blind to
  /// order, which on short Latin strings lets `bocchitherock` and `tomjerry`
  /// share half their letters. This helper keeps only order-aware terms.
  double orderedSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    var best = 2.0 * _lcsLength(a, b) / (a.length + b.length);
    if (a.contains(b) || b.contains(a)) {
      final shorter = a.length < b.length ? a.length : b.length;
      final longer = a.length > b.length ? a.length : b.length;
      final score = 0.7 + 0.3 * shorter / longer;
      if (score > best) best = score;
    }
    return best;
  }

  static final _foldStrip = RegExp(r'[\s\p{P}\p{S}]+', unicode: true);

  /// Purpose: Normalize a title for matching — never for display.
  /// Inputs: `s`.
  /// Returns: `String` — fullwidth ASCII made halfwidth, lowercased,
  /// whitespace and Unicode punctuation/symbols removed, then converted to
  /// Simplified Chinese.
  /// Side effects: None.
  /// Notes: Simplified is the canonical side because Traditional→Simplified
  /// is many-to-one (乾/幹 → 干, 髮/發 → 发). The conversion also folds
  /// Japanese kanji (滅 → 灭), so `鬼滅の刃` reaches `鬼滅之刃`. Symbols such
  /// as `×` in `SPY×FAMILY` are stripped on both sides, so they never decide
  /// a match.
  String foldTitle(String s) {
    if (s.isEmpty) return s;
    final buf = StringBuffer();
    for (final c in s.runes) {
      if (c >= 0xFF01 && c <= 0xFF5E) {
        buf.writeCharCode(c - 0xFEE0);
      } else if (c == 0x3000) {
        buf.write(' ');
      } else {
        buf.writeCharCode(c);
      }
    }
    final stripped = buf.toString().toLowerCase().replaceAll(_foldStrip, '');
    return toSimplified(stripped);
  }

  /// Purpose: Longest common subsequence length (O(n*m) but strings are short titles).
  /// Inputs: `a`, `b`.
  /// Returns: `int`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Longest common subsequence length (O(n*m) but strings are short titles).
  int _lcsLength(String a, String b) {
    final n = a.length, m = b.length;
    // Use two rows to save memory.
    var prev = List.filled(m + 1, 0);
    var curr = List.filled(m + 1, 0);
    for (int i = 1; i <= n; i++) {
      for (int j = 1; j <= m; j++) {
        if (a[i - 1] == b[j - 1]) {
          curr[j] = prev[j - 1] + 1;
        } else {
          curr[j] = prev[j] > curr[j - 1] ? prev[j] : curr[j - 1];
        }
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
      curr.fillRange(0, m + 1, 0);
    }
    return prev[m];
  }

  /// Purpose: Provide the internal decode html entities helper for this file.
  /// Inputs: `text`.
  /// Returns: `String`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only.
  String decodeHtmlEntities(String text) {
    return text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");
  }
}

/// Titles harvested from the first search round, one per language family, used
/// to re-query the sources that came back empty.
class _BackfillTitles {
  final String? japanese;
  final String? latin;
  final String? chinese;
  final String? chineseTraditional;

  /// Purpose: Create a backfill titles instance.
  /// Inputs: `japanese`, `latin`, `chinese`, `chineseTraditional`.
  /// Returns: A new `_BackfillTitles` instance.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only.
  const _BackfillTitles({
    this.japanese,
    this.latin,
    this.chinese,
    this.chineseTraditional,
  });

  /// Purpose: Report whether any usable title was harvested.
  /// Inputs: None.
  /// Returns: `bool`.
  /// Side effects: None.
  /// Notes: When false the caller skips the second round entirely.
  bool get hasAny =>
      japanese != null ||
      latin != null ||
      chinese != null ||
      chineseTraditional != null;
}
