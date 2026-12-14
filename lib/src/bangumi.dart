part of 'metadata.dart';

extension BangumiSource on MetadataClient {
  /// Purpose: Register the bangumi database adapter.
  /// Inputs: Client configuration.
  /// Returns: Metadata adapter.
  /// Side effects: None.
  /// Notes: The client controls registration order.
  MetadataAdapter get bangumiAdapter => MetadataAdapter(
    AnimeSearchSource.bangumi,
    _searchBangumi,
    language: QueryLanguage.simplified,
    identify: (uri) =>
        {
          'bgm.tv',
          'bangumi.tv',
          'chii.in',
        }.contains(uri.host.replaceFirst(RegExp(r'^www\.'), ''))
        ? RegExp(r'^/subject/(\d+)(?:/|$)').firstMatch(uri.path)?.group(1)
        : null,
    refresh: (id) => _fetchBangumiById(int.parse(id)),
  );
  // ──── bangumi.tv ────

  /// Purpose: bangumi.tv — uses the v0 search API.
  /// Inputs: `query`.
  /// Returns: `Future<List<AnimeSearchResult>>`.
  /// Side effects: One HTTP POST (15s timeout) to `api.bgm.tv`.
  /// Notes: Internal helper used within this file only. Uses the **v0** search
  /// API. The legacy `/search/subject/` endpoint this used through 1.3.3 now
  /// answers `502 Bad gateway` from Cloudflare, which the old code silently
  /// swallowed as "no results" — bangumi.tv had effectively dropped out of
  /// search. `filter.type: [2]` restricts results to the anime subject type.
  Future<List<AnimeSearchResult>> _searchBangumi(String query) async {
    final url = Uri.parse(
      'https://api.bgm.tv/v0/search/subjects?limit=$_maxPerSource',
    );
    final resp = await http
        .post(
          url,
          headers: {
            'User-Agent': userAgent,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'keyword': query,
            'filter': {
              'type': [2],
            },
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) return [];

    final json =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final list = json['data'] as List<dynamic>?;
    if (list == null) return [];

    return list
        .take(_maxPerSource)
        .whereType<Map<String, dynamic>>()
        .map(mapBangumiSubject)
        .toList();
  }

  /// Purpose: Fetch one bangumi.tv subject by its numeric id.
  /// Inputs: `id`.
  /// Returns: `Future<AnimeSearchResult?>` — `null` on a non-200 response.
  /// Side effects: Two HTTP GETs (10s timeout each) to `api.bgm.tv`: the
  /// subject, then its related subjects.
  /// Notes: Internal helper used within this file only. The v0 subject endpoint
  /// is `/v0/subjects/{id}` — **plural**; the singular path 404s. It returns the
  /// same object shape as v0 search, so one mapper serves both. Since 1.6.0 the
  /// related subjects are fetched too; if that second request fails, the
  /// subject is returned without relations.
  Future<AnimeSearchResult?> _fetchBangumiById(int id) async {
    final url = Uri.parse('https://api.bgm.tv/v0/subjects/$id');
    final resp = await http
        .get(
          url,
          headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    if (json['id'] == null) return null;
    final subject = mapBangumiSubject(json);
    final relations = await _fetchBangumiRelations(id);
    return relations.isEmpty ? subject : subject.withRelations(relations);
  }

  /// Purpose: Fetch the works bangumi.tv lists as related to a subject.
  /// Inputs: `id`.
  /// Returns: `Future<List<AnimeExternalRelation>>` — empty on any failure.
  /// Side effects: One HTTP GET (10s timeout) to `api.bgm.tv`.
  /// Notes: Internal helper used within this file only. Never throws: the
  /// relations are an extra, and a subject without them still refreshes.
  Future<List<AnimeExternalRelation>> _fetchBangumiRelations(int id) async {
    try {
      final resp = await http
          .get(
            Uri.parse('https://api.bgm.tv/v0/subjects/$id/subjects'),
            headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const [];
      final json = jsonDecode(utf8.decode(resp.bodyBytes));
      return json is List ? mapBangumiRelations(json) : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Purpose: Map one bangumi.tv v0 subject object onto an `AnimeSearchResult`.
  /// Inputs: `m` — a v0 subject map, from either search or the by-id endpoint.
  /// Returns: `AnimeSearchResult`.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. bangumi.tv scores are
  /// already on a 10-point scale, so they are stored unscaled. The schedule,
  /// alternate titles, studio, and end date all live in `infobox` rather than
  /// as top-level fields.

  AnimeSearchResult mapBangumiSubject(Map<String, dynamic> m) {
    final images = m['images'] as Map<String, dynamic>?;
    final rating = m['rating'] as Map<String, dynamic>?;
    final infobox = m['infobox'] as List<dynamic>?;

    final nameCn = m['name_cn'] as String?;
    final name = m['name'] as String?;

    // `tags` is [{name, count}, ...], ordered most-used first.
    final genres = <String>[];
    final rawTags = m['tags'];
    if (rawTags is List) {
      for (final tag in rawTags.take(5)) {
        if (tag is Map && tag['name'] is String) {
          genres.add(tag['name'] as String);
        }
      }
    }

    return AnimeSearchResult(
      source: AnimeSearchSource.bangumi,
      sourceUrl: 'https://bgm.tv/subject/${m['id']}',
      title: nameCn?.isNotEmpty == true ? nameCn : null,
      titleJa: name,
      synonyms: _bangumiInfoboxList(infobox, '别名'),
      episodes: m['eps'] as int? ?? m['total_episodes'] as int?,
      firstAirDate: m['date'] is String
          ? DateTime.tryParse(m['date'] as String)
          : _parseCjkDate(_bangumiInfoboxText(infobox, '放送开始')),
      endDate: _parseCjkDate(_bangumiInfoboxText(infobox, '播放结束')),
      airDayOfWeek: parseBangumiWeekday(_bangumiInfoboxText(infobox, '放送星期')),
      studios: _bangumiInfoboxList(infobox, '动画制作'),
      genres: genres,
      coverImageUrl:
          images?['large'] as String? ??
          images?['common'] as String? ??
          m['image'] as String?,
      score: _toDouble(rating?['score']),
      scoreVotes: rating?['total'] as int?,
      scoreRank: rating?['rank'] as int?,
      summary: m['summary'] as String?,
    );
  }

  /// Purpose: Read one `infobox` entry as plain text.
  /// Inputs: `infobox`, `key`.
  /// Returns: `String?` — `null` when the key is absent or not a plain string.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. bangumi's `infobox` is
  /// a list of `{key, value}` where `value` is either a string or a list of
  /// `{v: ...}` maps; this reads only the string form.
  String? _bangumiInfoboxText(List<dynamic>? infobox, String key) {
    if (infobox == null) return null;
    for (final entry in infobox) {
      if (entry is Map && entry['key'] == key) {
        final value = entry['value'];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
    return null;
  }

  /// Purpose: Read one `infobox` entry as a list of strings.
  /// Inputs: `infobox`, `key`.
  /// Returns: `List<String>` — empty when the key is absent.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. Accepts both `infobox`
  /// value shapes: a bare string becomes a one-element list, and a list of
  /// `{v: ...}` maps is flattened to its `v` values.
  List<String> _bangumiInfoboxList(List<dynamic>? infobox, String key) {
    if (infobox == null) return const [];
    for (final entry in infobox) {
      if (entry is! Map || entry['key'] != key) continue;
      final value = entry['value'];
      if (value is String) {
        final trimmed = value.trim();
        return trimmed.isEmpty ? const [] : [trimmed];
      }
      if (value is List) {
        final out = <String>[];
        for (final item in value) {
          if (item is Map && item['v'] is String) {
            final v = (item['v'] as String).trim();
            if (v.isNotEmpty) out.add(v);
          }
        }
        return out;
      }
    }
    return const [];
  }

  /// Purpose: Parse bangumi.tv's `放送星期` text onto Monday=1..Sunday=7.
  /// Inputs: `value` — e.g. `星期五`, `週五`, `金曜日`.
  /// Returns: `int?` — `null` when nothing recognizable matches.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. bangumi's v0 API states
  /// the broadcast day as free text rather than a number, in Simplified,
  /// Traditional, or Japanese form depending on who edited the entry. An
  /// unrecognized value becomes "no data" rather than a guess, because a wrong
  /// weekday silently mis-schedules every episode.

  int? parseBangumiWeekday(String? value) {
    if (value == null) return null;
    const days = [
      ['一', '月'],
      ['二', '火'],
      ['三', '水'],
      ['四', '木'],
      ['五', '金'],
      ['六', '土'],
      ['日', '天'],
    ];
    for (var i = 0; i < days.length; i++) {
      for (final marker in days[i]) {
        if (value.contains('星期$marker') ||
            value.contains('週$marker') ||
            value.contains('周$marker') ||
            value.contains('$marker曜')) {
          return i + 1;
        }
      }
    }
    return null;
  }

  /// Purpose: Parse a CJK-formatted date such as `2023年9月29日`.
  /// Inputs: `value`.
  /// Returns: `DateTime?` — `null` when the text holds no such date.
  /// Side effects: None.
  /// Notes: Internal helper used within this file only. bangumi's `infobox`
  /// dates are prose, unlike the ISO `date` field on the subject itself.
  DateTime? _parseCjkDate(String? value) {
    if (value == null) return null;
    final m = RegExp(
      r'(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日',
    ).firstMatch(value);
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
  }
}
