import 'dart:convert';
import 'package:http/http.dart' as http;
import 'resource.dart';

/// Purpose: Normalize punctuation and spacing across translated titles.
/// Inputs: Raw title.
/// Returns: Comparable Unicode letters and digits.
/// Side effects: None.
/// Notes: Season numbers remain significant.
String _key(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// Purpose: Rank subject candidates against all known names.
/// Inputs: API subjects, aliases and first air date.
/// Returns: Matches ordered by confidence.
/// Side effects: None.
/// Notes: Only exact names with compatible dates reach 100.
List<Subject> matchSubjects(
  List<Json> rows,
  Iterable<String> aliases,
  DateTime? air,
) {
  final keys = aliases.map(_key).where((e) => e.isNotEmpty).toSet();
  final out = <Subject>[];
  for (final row in rows) {
    final id = row['id'];
    final name = row['name'];
    if (id is! int || name is! String) continue;
    final search = row['search'];
    final include = search is Map ? search['include'] : null;
    final names = [
      name,
      if (include is List) ...include.whereType<String>(),
    ].map(_key);
    final date = DateTime.tryParse('${row['activedAt']}');
    final exact = names.any(keys.contains);
    if (!exact &&
        !names.any(
          (n) =>
              n.length >= 3 &&
              keys.any(
                (k) => k.length >= 3 && (n.contains(k) || k.contains(n)),
              ),
        ))
      continue;
    final close =
        air != null && date != null && date.difference(air).inDays.abs() <= 45;
    out.add((
      id: id.toString(),
      name: name,
      date: date?.toIso8601String().substring(0, 10) ?? '',
      score: (exact ? 80 : 30) + (close ? 20 : 0),
    ));
  }
  return out..sort((a, b) => b.score.compareTo(a.score));
}

/// Purpose: Extract known Bangumi page identifiers.
/// Inputs: Optional source URL.
/// Returns: Subject number or null.
/// Side effects: None.
/// Notes: Unrelated domains are ignored.
int? bangumiId(String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || !{'bgm.tv', 'bangumi.tv', 'chii.in'}.contains(uri.host))
    return null;
  return int.tryParse(
    RegExp(r'^/subject/(\d+)(?:/|$)').firstMatch(uri.path)?[1] ?? '',
  );
}

/// Purpose: Derive a readable show title from a fansub release filename when an archived subject is absent from `/subjects`.
/// Inputs: Raw release title.
/// Returns: Trimmed display title without leading subgroup or trailing episode/codec brackets.
/// Side effects: None.
/// Notes: Falls back to the raw title when cleaning would leave an empty string.
String _cleanSampleTitle(String title) {
  var t = title.trim();
  // Strip leading subgroup tag like `[桜都字幕组]` or `【SweetSub】`.
  t = t.replaceFirst(RegExp(r'^(?:\[[^\]]+\]|【[^】]+】)\s*'), '');
  // Strip trailing bracketed episode/resolution/language tags and ` - 14 ...`.
  t = t.replaceFirst(
    RegExp(
      r'(?:\s*-\s*\d{1,4}(?:\.\d+)?\b.*|\s*[\[【]\d{1,4}(?:\.\d+)?[\]】].*)$',
    ),
    '',
  );
  // Strip any remaining trailing bracket groups like `[1080P][WebRip]`.
  t = t.replaceFirst(RegExp(r'(?:\s*(?:\[[^\]]+\]|【[^】]+】))+$'), '').trim();
  return t.isEmpty ? title.trim() : t;
}

class GardenClient implements ResourceAdapter {
  final http.Client client;
  List<Json>? _subjectsCache;

  /// Purpose: Create a dedicated Anime Garden session.
  /// Inputs: Optional test transport.
  /// Returns: Adapter.
  /// Side effects: Allocates an HTTP client.
  /// Notes: The adapter owns injected clients.
  GardenClient([http.Client? transport]) : client = transport ?? http.Client();

  /// Purpose: End this session.
  /// Inputs: None.
  /// Returns: None.
  /// Side effects: Closes HTTP transport.
  /// Notes: Includes injected clients.
  @override
  void close() {
    _subjectsCache = null;
    client.close();
  }

  /// Purpose: Return cached active catalog subjects for this session.
  /// Inputs: None.
  /// Returns: Active subject list.
  /// Side effects: At most one HTTPS GET to `/subjects` per session.
  /// Notes: Reused across repeated interactive searches.
  Future<List<Json>> _cachedSubjects() async =>
      _subjectsCache ??= await subjects();

  /// Purpose: Recognize linked Bangumi subjects.
  /// Inputs: Metadata URLs.
  /// Returns: Subject ID or null.
  /// Side effects: None.
  /// Notes: First recognized link wins.
  @override
  String? identify(Iterable<String> links) =>
      links.map(bangumiId).nonNulls.firstOrNull?.toString();

  /// Purpose: Rank recent subjects or discover older IDs through title search.
  /// Inputs: Names and premiere date.
  /// Returns: Candidates in descending confidence.
  /// Side effects: Fetches the active catalog and up to two search pages.
  /// Notes: Search-derived matches always require confirmation.
  @override
  Future<List<Subject>> match(Iterable<String> names, DateTime? air) async {
    final ranked = matchSubjects(await _cachedSubjects(), names, air);
    if (ranked.isNotEmpty) return ranked;
    final found = <String, Subject>{};
    for (final alias
        in names
            .map((n) => n.trim())
            .where((n) => n.isNotEmpty)
            .toSet()
            .take(2)) {
      final body = await _get('/resources', {
        'search': alias,
        'pageSize': '30',
      });
      for (final row in (body['resources'] as List).whereType<Json>()) {
        if (row case {'subjectId': int id, 'title': String title}) {
          found.putIfAbsent(
            '$id',
            () => (id: '$id', name: title, date: '', score: 20),
          );
        }
      }
      if (found.isNotEmpty) break;
    }
    return found.values.toList();
  }

  /// Purpose: Search Anime Garden subjects and live releases for manual matching.
  /// Inputs: User-entered query text.
  /// Returns: Keyword-search summary followed by ranked subject entries from Anime Garden.
  /// Side effects: Reads `/subjects` (cached) and `/resources?search=...`.
  /// Notes: Never queries external metadata databases. Includes archived subjects found in releases.
  @override
  Future<List<ResourceMatch>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final catalogFuture = _cachedSubjects().catchError((_) => <Json>[]);
    final resourcesFuture = _get('/resources', {
      'search': q,
      'page': '1',
      'pageSize': '100',
    });
    final catalog = await catalogFuture;
    final body = await resourcesFuture;
    final rows = (body['resources'] as List? ?? const [])
        .whereType<Json>()
        .where((r) => r['title'] is String)
        .toList();

    final byCatalogId = <int, Json>{};
    for (final row in catalog) {
      if (row['id'] is int) byCatalogId[row['id'] as int] = row;
    }

    final bySubject = <int, List<Json>>{};
    Json? newestUntagged;
    for (final row in rows) {
      final sid = row['subjectId'];
      if (sid is int) {
        (bySubject[sid] ??= []).add(row);
      } else {
        newestUntagged ??= row;
      }
    }

    final qKey = _key(q);
    final matchedIds = <int>{...bySubject.keys};
    for (final row in catalog) {
      final id = row['id'];
      final name = row['name'];
      if (id is! int || name is! String) continue;
      final search = row['search'];
      final include = search is Map ? search['include'] : null;
      final names = [
        name,
        if (include is List) ...include.whereType<String>(),
      ].map(_key);
      if (qKey.isNotEmpty &&
          names.any(
            (n) => n.contains(qKey) || (n.length >= 2 && qKey.contains(n)),
          )) {
        matchedIds.add(id);
      }
    }

    String shortDate(Object? raw) {
      final s = '${raw ?? ''}';
      return s.length >= 10 ? s.substring(0, 10) : '';
    }

    final subjectsOut = <ResourceMatch>[];
    for (final id in matchedIds) {
      final meta = byCatalogId[id];
      final hits = bySubject[id] ?? const [];
      final firstHit = hits.isEmpty ? null : hits.first;
      final sampleTitle = firstHit?['title'] as String? ?? '';
      final name =
          (meta?['name'] as String?) ??
          (sampleTitle.isNotEmpty ? _cleanSampleTitle(sampleTitle) : 'ID $id');
      subjectsOut.add((
        binding: '$id',
        name: name,
        date: shortDate(meta?['activedAt'] ?? firstHit?['createdAt']),
        count: hits.length,
        sample: sampleTitle,
        isKeyword: false,
      ));
    }
    subjectsOut.sort((a, b) {
      final cmp = b.count.compareTo(a.count);
      if (cmp != 0) return cmp;
      return b.date.compareTo(a.date);
    });

    final out = <ResourceMatch>[];
    if (rows.isNotEmpty) {
      final newest = newestUntagged ?? rows.first;
      out.add((
        binding: q,
        name: q,
        date: shortDate(newest['createdAt']),
        count: rows.length,
        sample: newest['title'] as String? ?? '',
        isKeyword: true,
      ));
    }
    out.addAll(subjectsOut);
    return out;
  }

  /// Purpose: Restrict navigation to recognized release pages.
  /// Inputs: Normalized release.
  /// Returns: Public HTTPS page or null.
  /// Side effects: None.
  /// Notes: ANi links use the index detail page instead of a torrent file.
  @override
  Uri? pageLink(Release row) {
    final provider = row.provider, providerId = row.providerId;
    if (provider == 'ani' &&
        RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(providerId)) {
      return Uri.https('animes.garden', '/detail/ani/$providerId');
    }
    final u = row.link;
    if (u == null) return null;
    return {
          'share.dmhy.org',
          'mikanani.me',
          'mikanime.tv',
          'bangumi.moe',
          'ani.rip',
          'animes.garden',
        }.contains(u.host)
        ? u
        : null;
  }

  /// Purpose: Resolve the canonical magnet URI for Phase 2 download engines.
  /// Inputs: Normalized live or cached release.
  /// Returns: Magnet target when a validated BTIH infoHash exists, else null.
  /// Side effects: None.
  /// Notes: Never embeds private tracker query strings.
  @override
  ResourceTarget? downloadTarget(Release row) {
    final uri = row.magnetUri;
    return uri == null ? null : (kind: ResourceTargetKind.magnet, uri: uri);
  }

  /// Purpose: Read and validate one API response.
  /// Inputs: Path and parameters.
  /// Returns: Successful envelope.
  /// Side effects: HTTPS GET with one bounded rate-limit retry.
  /// Notes: No credentials are sent.
  Future<Json> _get(String path, Json query) async {
    for (var attempt = 0; ; attempt++) {
      final r = await client
          .get(Uri.https('api.animes.garden', path, query))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 429 && attempt == 0) {
        final seconds = int.tryParse(r.headers['retry-after'] ?? '') ?? 2;
        if (seconds >= 0 && seconds <= 10) {
          await Future<void>.delayed(Duration(seconds: seconds));
          continue;
        }
      }
      if (r.statusCode != 200)
        throw http.ClientException('HTTP ${r.statusCode}');
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (body is! Json || body['status'] != 'OK')
        throw const FormatException('Invalid response');
      return body;
    }
  }

  /// Purpose: Retrieve current subject aliases.
  /// Inputs: None.
  /// Returns: Subject rows.
  /// Side effects: HTTPS GET.
  /// Notes: Older series can be bound manually.
  Future<List<Json>> subjects() async =>
      ((await _get('/subjects', {}))['subjects'] as List)
          .whereType<Json>()
          .toList();

  /// Purpose: Fetch one page by subject or user-supplied search.
  /// Inputs: Numeric ID or title and page number.
  /// Returns: Items and completion marker.
  /// Side effects: HTTPS GET.
  /// Notes: Reject mismatched subjects and malformed pages.
  @override
  Future<ResourcePage> fetch(String query, String? cursor) async {
    final page = int.parse(cursor ?? '1');
    final id = int.tryParse(query);
    final body = await _get('/resources', {
      id == null ? 'search' : 'subject': query,
      'page': '$page',
      'pageSize': '100',
    });
    final rows = body['resources'];
    final meta = body['pagination'];
    if (rows is! List ||
        meta is! Map ||
        meta['page'] != page ||
        meta['complete'] is! bool)
      throw const FormatException('Invalid page');
    return (
      items: [
        for (final row in rows.whereType<Json>())
          if (row['title'] is String && (id == null || row['subjectId'] == id))
            Release.normalized(
              title: row['title'] as String,
              provider: '${row['provider'] ?? ''}',
              providerId: '${row['providerId'] ?? ''}',
              href: '${row['href'] ?? ''}',
              createdAt: '${row['createdAt'] ?? ''}',
              size: int.tryParse('${row['size']}') ?? 0,
              infoHash:
                  '${row['magnet'] ?? row['infoHash'] ?? (row['provider'] == 'ani' ? row['providerId'] : '')}',
              team: switch (row['team']) {
                {'name': String name} => name,
                String name => name,
                _ =>
                  RegExp(
                        r'^\[([^\]]+)\]',
                      ).firstMatch(row['title'] as String)?[1] ??
                      '-',
              },
              episode: switch (row['metadata']) {
                {'anipar': {'episode': final Object e}} => '$e',
                _ => '',
              },
            ),
      ],
      next: (meta['complete'] as bool || rows.isEmpty) ? null : '${page + 1}',
    );
  }
}
