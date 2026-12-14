part of 'metadata.dart';

extension FilmarksSource on MetadataClient {
  /// Purpose: Register the filmarks database adapter.
  /// Inputs: Client configuration.
  /// Returns: Metadata adapter.
  /// Side effects: None.
  /// Notes: The client controls registration order.
  MetadataAdapter get filmarksAdapter => MetadataAdapter(
    AnimeSearchSource.filmarks,
    _searchFilmarks,
    language: QueryLanguage.japanese,
  );
  // ──── filmarks.com ────

  /// Purpose: filmarks.com — HTML scraping.
  /// Inputs: `query`.
  /// Returns: `Future<List<AnimeSearchResult>>`.
  /// Side effects: One HTTP GET (10s timeout, `Accept-Language: ja`).
  /// Notes: Internal helper used within this file only. The markup yields only
  /// title, cover, and URL — no episode count, air date, or schedule.
  Future<List<AnimeSearchResult>> _searchFilmarks(String query) async {
    final url = Uri.parse(
      'https://filmarks.com/search/animes'
      '?q=${Uri.encodeComponent(query)}',
    );
    final resp = await http
        .get(url, headers: {'User-Agent': userAgent, 'Accept-Language': 'ja'})
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return [];

    final html = utf8.decode(resp.bodyBytes);
    final results = <AnimeSearchResult>[];
    final seen = <String>{};

    // Each result is a "content cassette" whose detail link is carried in an
    // escaped click handler, with the title in the poster image's alt text:
    //   onClickDetailLink($event, &#39;/animes/3844/5200&#39;) ... <img alt="…" src="…">
    final cassette = RegExp(
      r'onClickDetailLink\([^)]*?&#39;(/animes/\d+/\d+)&#39;\)'
      r'.{0,3000}?<img alt="([^"]*)"[^>]*src="([^"]+)"',
      dotAll: true,
    );
    for (final match in cassette.allMatches(html)) {
      final path = match.group(1)!;
      final title = match.group(2)?.trim();
      if (title == null || title.isEmpty) continue;
      if (!seen.add(path)) continue;
      results.add(
        AnimeSearchResult(
          source: AnimeSearchSource.filmarks,
          sourceUrl: 'https://filmarks.com$path',
          titleJa: decodeHtmlEntities(title),
          coverImageUrl: match.group(3),
        ),
      );
      if (results.length >= _maxPerSource) break;
    }

    // Fallback: a plain season anchor with an adjacent poster alt text.
    if (results.isEmpty) {
      final fallback = RegExp(
        r'<a[^>]*href="(/animes/\d+/\d+)"[^>]*>.{0,1500}?<img alt="([^"]+)"',
        dotAll: true,
      );
      for (final match in fallback.allMatches(html)) {
        final path = match.group(1)!;
        final title = match.group(2)?.trim();
        if (title == null || title.length < 2) continue;
        if (!seen.add(path)) continue;
        results.add(
          AnimeSearchResult(
            source: AnimeSearchSource.filmarks,
            sourceUrl: 'https://filmarks.com$path',
            titleJa: decodeHtmlEntities(title),
          ),
        );
        if (results.length >= _maxPerSource) break;
      }
    }

    return results;
  }
}
