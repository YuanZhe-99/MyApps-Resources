part of 'metadata.dart';

extension AcgsecretsSource on MetadataClient {
  /// Purpose: Register the acgsecrets database adapter.
  /// Inputs: Client configuration.
  /// Returns: Metadata adapter.
  /// Side effects: None.
  /// Notes: The client controls registration order.
  MetadataAdapter get acgsecretsAdapter => MetadataAdapter(
    AnimeSearchSource.acgsecrets,
    _searchAcgsecrets,
    language: QueryLanguage.traditional,
  );
  // ──── acgsecrets.hk ────

  /// How long a downloaded acgsecrets.hk season page is reused. The pages are
  /// large (about 2.6 MB) and slow to generate (6–9 s), and change rarely.
  static const _acgsecretsPageTtl = Duration(minutes: 30);

  /// Per-request timeout for one acgsecrets.hk season page.
  static const _acgsecretsTimeout = Duration(seconds: 15);

  /// Parsed season pages kept in memory for [_acgsecretsPageTtl], keyed by
  /// season code. Holds the in-flight future too, so two searches started
  /// together share one download.
  static final _acgsecretsPages =
      <String, ({DateTime at, Future<List<AnimeSearchResult>?> items})>{};

  static final _acgsecretsLdPattern = RegExp(
    r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>',
    dotAll: true,
  );

  /// Purpose: acgsecrets.hk — fuzzy-match the query against recent season pages.
  /// Inputs: `query`.
  /// Returns: `Future<List<AnimeSearchResult>>` sorted by descending match
  /// score, then by season (current season first); at most `_maxPerSource`.
  /// Side effects: Up to four HTTP GETs to `acgsecrets.hk`, in parallel, 15 s
  /// timeout each; pages are cached in memory for 30 minutes.
  /// Notes: Internal helper used within this file only. The site has no search
  /// endpoint, so whole season pages ([acgsecretsSeasons]) are downloaded and
  /// matched locally. One page failing or timing out only loses that season;
  /// the source counts as failed only when every page failed.
  Future<List<AnimeSearchResult>> _searchAcgsecrets(String query) async {
    final seasons = acgsecretsSeasons(DateTime.now());
    final pages = await Future.wait(seasons.map(_acgsecretsSeason));
    if (pages.every((p) => p == null)) {
      throw Exception('acgsecrets.hk: no season page could be loaded');
    }

    final queries = {query, toTraditional(query), toSimplified(query)};
    final scored = <(AnimeSearchResult, double, int)>[];
    final seenUrls = <String>{};
    for (var i = 0; i < pages.length; i++) {
      for (final r in pages[i] ?? const <AnimeSearchResult>[]) {
        final names = [?r.title, ?r.titleJa, ...r.synonyms];
        var best = 0.0;
        for (final n in names) {
          for (final q in queries) {
            final s = _similarity(n, q);
            if (s > best) best = s;
          }
        }
        if (best < 0.3) continue;
        if (r.sourceUrl != null && !seenUrls.add(r.sourceUrl!)) continue;
        scored.add((r, best, i));
      }
    }
    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
    });
    return scored.take(_maxPerSource).map((e) => e.$1).toList();
  }

  /// Purpose: Get one season page's entries, from the cache or the network.
  /// Inputs: `season` — `YYYYMM`.
  /// Returns: `Future<List<AnimeSearchResult>?>` — null when the page could
  /// not be loaded.
  /// Side effects: May issue one HTTP GET; updates [_acgsecretsPages].
  /// Notes: Internal helper used within this file only. A failed load is
  /// dropped from the cache so the next search tries again.
  Future<List<AnimeSearchResult>?> _acgsecretsSeason(String season) {
    final now = DateTime.now();
    final hit = _acgsecretsPages[season];
    if (hit != null && now.difference(hit.at) < _acgsecretsPageTtl) {
      return hit.items;
    }
    final items = _fetchAcgsecretsSeason(season);
    final entry = (at: now, items: items);
    _acgsecretsPages[season] = entry;
    items.then((list) {
      if (list == null && identical(_acgsecretsPages[season], entry)) {
        _acgsecretsPages.remove(season);
      }
    });
    return items;
  }

  /// Purpose: Download and parse one acgsecrets.hk season page.
  /// Inputs: `season` — `YYYYMM`.
  /// Returns: `Future<List<AnimeSearchResult>?>` — every entry on the page;
  /// null on a non-200 answer, a timeout or a network error.
  /// Side effects: One HTTP GET with a 15 s timeout.
  /// Notes: Internal helper used within this file only. Never throws.
  Future<List<AnimeSearchResult>?> _fetchAcgsecretsSeason(String season) async {
    try {
      final resp = await http
          .get(
            Uri.parse('https://acgsecrets.hk/bangumi/$season/'),
            headers: {'User-Agent': userAgent},
          )
          .timeout(_acgsecretsTimeout);
      if (resp.statusCode != 200) return null;
      return parseAcgsecretsPage(utf8.decode(resp.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  /// Purpose: Read every entry from an acgsecrets.hk season page's JSON-LD.
  /// Inputs: `html` — the page.
  /// Returns: `List<AnimeSearchResult>` — one per `itemListElement` entry that
  /// has a name, in page order.
  /// Side effects: None.
  /// Notes: Each entry is read on its own, so one malformed entry never drops
  /// the rest of the page. Before 1.6.1 a single entry whose
  /// `numberOfEpisodes` was the string `"19"` silently discarded every entry
  /// after it.

  List<AnimeSearchResult> parseAcgsecretsPage(String html) {
    final out = <AnimeSearchResult>[];
    for (final m in _acgsecretsLdPattern.allMatches(html)) {
      Object? data;
      try {
        data = jsonDecode(m.group(1)!);
      } catch (_) {
        continue;
      }
      if (data is! Map) continue;
      final items = data['itemListElement'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map) continue;
        try {
          if (_acgsecretsItem(item) case final r?) out.add(r);
        } catch (_) {
          // Skip just this entry.
        }
      }
    }
    return out;
  }

  /// Purpose: Map one JSON-LD entry to a search result.
  /// Inputs: `item` — one `itemListElement` entry.
  /// Returns: `AnimeSearchResult?` — null when the entry has no name.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Accepts
  /// `alternateName` as a string or a list, and `numberOfEpisodes` as a
  /// number or a numeric string; the Japanese title is the first alternate
  /// name containing kana.
  AnimeSearchResult? _acgsecretsItem(Map item) {
    final rawName = item['name'];
    final name = rawName is String ? rawName.trim() : '';
    final rawAlt = item['alternateName'];
    final altNames = [
      if (rawAlt is String) rawAlt,
      if (rawAlt is List) ...rawAlt.whereType<String>(),
    ].where((n) => n.trim().isNotEmpty).toList();
    if (name.isEmpty && altNames.isEmpty) return null;
    final titleJa = altNames.where(_containsJapanese).firstOrNull;
    final startDate = item['startDate'];
    final image = item['image'];
    final url = item['url'];
    return AnimeSearchResult(
      source: AnimeSearchSource.acgsecrets,
      sourceUrl: url is String ? url : null,
      title: name.isNotEmpty ? name : null,
      titleJa: titleJa,
      synonyms: altNames.where((n) => n != titleJa).toList(),
      episodes: _looseInt(item['numberOfEpisodes']),
      coverImageUrl: image is String ? image : null,
      firstAirDate: startDate is String ? DateTime.tryParse(startDate) : null,
    );
  }

  /// Purpose: Read an integer that may arrive as a number or a numeric string.
  /// Inputs: `value`.
  /// Returns: `int?` — null for anything else.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only.
  int? _looseInt(Object? value) => switch (value) {
    final int n => n,
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()),
    _ => null,
  };

  /// Purpose: List the acgsecrets.hk season pages worth searching.
  /// Inputs: `now` — the local date.
  /// Returns: `List<String>` — `YYYYMM` codes (month 01/04/07/10): the current
  /// season, the next one, then the two before the current one.
  /// Side effects: None.
  /// Notes: The next season covers shows added before they air; the two
  /// earlier seasons cover a show the user catches up on late. The order is
  /// also the tie-break order for equally good matches.

  List<String> acgsecretsSeasons(DateTime now) {
    final start = DateTime(now.year, ((now.month - 1) ~/ 3) * 3 + 1);
    String code(int offsetQuarters) {
      final d = DateTime(start.year, start.month + offsetQuarters * 3);
      return '${d.year}${d.month.toString().padLeft(2, '0')}';
    }

    return [code(0), code(1), code(-1), code(-2)];
  }
}
