typedef Json = Map<String, dynamic>;
typedef Subject = ({String id, String name, String date, int score});
typedef ResourceMatch = ({
  String binding,
  String name,
  String date,
  int count,
  String sample,
  bool isKeyword,
});
typedef ResourcePage = ({List<Release> items, String? next});
typedef Source = ({String name, ResourceAdapter Function() create});

/// Transport kind exposed by a release for Phase 2 download or playback engines.
enum ResourceTargetKind {
  /// Public web detail page opened externally.
  webPage,

  /// Canonical BitTorrent magnet URI (BEP-9) for download engines such as aria2.
  magnet,

  /// Direct HTTP(S) media stream or file address for future HTTP sources.
  httpMedia,
}

/// Validated non-web transport target resolved by a [ResourceAdapter].
typedef ResourceTarget = ({ResourceTargetKind kind, Uri uri});

typedef ParsedEpisode = ({
  int start,
  int end,
  int? season,
  bool seasonRelative,
});

abstract interface class ResourceAdapter {
  /// Purpose: Translate trusted metadata links to a provider binding.
  /// Inputs: Source URLs.
  /// Returns: Opaque identifier or null.
  /// Side effects: None.
  /// Notes: No network access.
  String? identify(Iterable<String> links);

  /// Purpose: Find candidates in confidence order.
  /// Inputs: Aliases and air date.
  /// Returns: Normalized subjects.
  /// Side effects: Provider lookup.
  /// Notes: Only unique scores of 100 qualify for automatic selection.
  Future<List<Subject>> match(Iterable<String> names, DateTime? air);

  /// Purpose: Search the active resource provider for interactive manual binding.
  /// Inputs: User-entered query text.
  /// Returns: Provider-specific subjects and keyword-search summaries.
  /// Side effects: Provider lookup.
  /// Notes: Searches only this resource adapter, independent of metadata databases.
  Future<List<ResourceMatch>> search(String query);

  /// Purpose: Retrieve a page using provider-defined identifiers.
  /// Inputs: Binding and optional cursor.
  /// Returns: Normalized rows and next public cursor.
  /// Side effects: Provider lookup.
  /// Notes: Null cursor starts a query.
  Future<ResourcePage> fetch(String binding, String? cursor);

  /// Purpose: Validate a normalized resource page.
  /// Inputs: Live or restored row.
  /// Returns: Safe external URI or null.
  /// Side effects: None.
  /// Notes: Revalidate cached links.
  Uri? pageLink(Release row);

  /// Purpose: Resolve the Phase 2 download or direct media target for a release.
  /// Inputs: Live or restored release row.
  /// Returns: Validated magnet or HTTP media target, or null when only web browsing exists.
  /// Side effects: None.
  /// Notes: Separate from `pageLink` so Phase 2 download/playback engines consume magnets or media directly.
  ResourceTarget? downloadTarget(Release row);

  /// Purpose: Release provider resources.
  /// Inputs: None.
  /// Returns: None.
  /// Side effects: Cancels pending transport.
  /// Notes: Called once per session.
  void close();
}

/// Purpose: Canonicalize hex and base32 BTIH identifiers.
/// Inputs: Magnet or stored key.
/// Returns: Lowercase hex or null.
/// Side effects: None.
/// Notes: Incomplete identifiers never deduplicate.
String? _hash(String input) {
  final value =
      (RegExp(
                r'urn:btih:([^&]+)',
                caseSensitive: false,
              ).firstMatch(input)?[1] ??
              input)
          .toUpperCase();
  if (RegExp(r'^[0-9A-F]{40}$').hasMatch(value)) return value.toLowerCase();
  if (!RegExp(r'^[A-Z2-7]{32}$').hasMatch(value)) return null;
  var n = BigInt.zero;
  for (final c in value.split('')) {
    n = (n << 5) + BigInt.from('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c));
  }
  return n.toRadixString(16).padLeft(40, '0');
}

final _leadingBracketGroup = RegExp(
  r'^\s*[\[【［〖〔]\s*([^\[\]【】［］〖〗〔〕]+?)\s*[\]】］〗〕]',
);
final _seasonPrefixOnly = RegExp(r'^(?:\d{4}年?)?\d{1,2}月新番$');
final _nonTeamToken = RegExp(
  r'^(?:\d+(?:\.\d+)?(?:\s*[-~～–]\s*\d+(?:\.\d+)?)?(?:v\d+)?|(?:480|720|1080|2160)p|4k)$',
  caseSensitive: false,
);

/// Purpose: Extract a leading fansub group name from ASCII or CJK brackets in a release title.
/// Inputs: Raw release title.
/// Returns: Trimmed fansub team name, or null when no valid leading team tag is present.
/// Side effects: None.
/// Notes: Recognizes `[...]`, `【...】`, `［...］`, `〖...〗`, and `〔...〕`; skips pure episode/resolution tags and leading seasonal prefixes such as `【10月新番】`.
String? extractFansubTeam(String title) {
  var remaining = title;
  while (true) {
    final match = _leadingBracketGroup.firstMatch(remaining);
    if (match == null) return null;
    final candidate = match[1]!.trim();
    if (candidate.isEmpty) return null;
    if (_seasonPrefixOnly.hasMatch(candidate)) {
      remaining = remaining.substring(match.end);
      continue;
    }
    if (_nonTeamToken.hasMatch(candidate)) return null;
    return candidate;
  }
}

/// Purpose: Resolve a release's effective fansub team, falling back to leading title brackets when unpopulated.
/// Inputs: Optional raw team string and release title.
/// Returns: Non-empty team name, or `'-'` when unknown.
/// Side effects: None.
/// Notes: Allows both live fetches and legacy cached rows with `team: '-'` to resolve Chinese-bracket fansub groups immediately.
String _resolveTeam(String? rawTeam, String title) {
  final cleaned = rawTeam?.trim() ?? '';
  if (cleaned.isNotEmpty && cleaned != '-') return cleaned;
  return extractFansubTeam(title) ?? '-';
}

class Release {
  final String title, provider, team, href, createdAt, providerId, episode;
  final String sourceBinding;
  final int size;
  final String? hash;

  /// Purpose: Construct a normalized release without assuming a wire format.
  /// Inputs: Adapter-provided metadata and optional canonical episode number.
  /// Returns: Release with a validated content identifier.
  /// Side effects: None.
  /// Notes: Provider IDs can be nonnumeric. Falls back to `extractFansubTeam(title)` when `team` is empty or `'-'`.
  Release.normalized({
    required this.title,
    required this.provider,
    required this.providerId,
    String team = '-',
    this.href = '',
    this.createdAt = '',
    this.episode = '',
    this.sourceBinding = '',
    this.size = 0,
    String? infoHash,
  }) : team = _resolveTeam(team, title),
       hash = _hash(infoHash ?? '');

  /// Purpose: Project API and cached rows onto safe resource fields.
  /// Inputs: Decoded JSON object.
  /// Returns: Resource metadata.
  /// Side effects: None.
  /// Notes: Raw magnets and publisher objects are discarded; resolves Chinese/ASCII bracket fansub groups when cached `team` is `'-'`.
  Release(Json row)
    : title = row['title'] as String,
      provider = '${row['provider'] ?? ''}',
      providerId = '${row['providerId'] ?? ''}',
      createdAt = '${row['createdAt'] ?? ''}',
      href = '${row['href'] ?? ''}',
      size = int.tryParse('${row['size']}') ?? 0,
      hash = _hash('${row['hash']}'),
      team = _resolveTeam(row['team']?.toString(), row['title'] as String),
      episode = '${row['episode'] ?? ''}',
      sourceBinding = '${row['sourceBinding'] ?? ''}';

  /// Purpose: Return a copy tagged with the binding that produced this release.
  /// Inputs: Opaque provider binding ID.
  /// Returns: Tagged `Release`.
  /// Side effects: None.
  /// Notes: Used when merging multiple bindings with independent offsets.
  Release withSourceBinding(String binding) => Release.normalized(
    title: title,
    provider: provider,
    providerId: providerId,
    team: team,
    href: href,
    createdAt: createdAt,
    episode: episode,
    sourceBinding: binding,
    size: size,
    infoHash: hash,
  );

  /// Purpose: Validate external navigation targets.
  /// Inputs: Resource URL.
  /// Returns: Public HTTPS provider page or null.
  /// Side effects: None.
  /// Notes: Never open signed query strings or user information.
  Uri? get link {
    final u = Uri.tryParse(href);
    if (u == null ||
        u.scheme != 'https' ||
        u.userInfo.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        u.port != 443)
      return null;
    return u;
  }

  /// Purpose: Construct a canonical tracker-free magnet URI from the validated infoHash.
  /// Inputs: None.
  /// Returns: BEP-9 magnet URI or null when no valid 40-char hex infoHash exists.
  /// Side effects: None.
  /// Notes: Works identically on live and cached rows without persisting raw tracker tokens.
  Uri? get magnetUri =>
      hash == null ? null : Uri.parse('magnet:?xt=urn:btih:$hash');

  /// Purpose: Serialize the cache allowlist.
  /// Inputs: None.
  /// Returns: JSON metadata.
  /// Side effects: None.
  /// Notes: Invalid links are omitted.
  Json toJson() => {
    'title': title,
    'provider': provider,
    'providerId': providerId,
    'team': team,
    'createdAt': createdAt,
    'episode': episode,
    'size': size,
    'hash': hash,
    if (sourceBinding.isNotEmpty) 'sourceBinding': sourceBinding,
    if (link != null) 'href': href,
  };

  /// Purpose: Extract sortable subtitle, resolution and codec labels.
  /// Inputs: Raw title.
  /// Returns: Team, language, quality and codec in stable order.
  /// Side effects: None.
  /// Notes: Unknown values remain selectable.
  List<String> get tags {
    final t = title.toUpperCase();
    final langs = [
      if (RegExp('简|簡|CHS|GB|SCZH').hasMatch(t)) '简',
      if (RegExp('繁|CHT|BIG5|TCZH').hasMatch(t)) '繁',
      if (RegExp('ENG|英文').hasMatch(t)) 'EN',
    ];
    return [
      team,
      langs.isEmpty ? '-' : langs.join('/'),
      RegExp(r'(?:2160|1080|720|480)P|4K').firstMatch(t)?[0] ?? '-',
      RegExp(r'HEVC|AVC|AV1|[HX]\.?26[45]').firstMatch(t)?[0] ?? '-',
    ];
  }

  static final _promoPattern = RegExp(r'\b(?:NCOP|NCED|PV)\d*\b');
  static final _extraPattern = RegExp(r'\b(?:OVA|OAD|SP)\d*\b');
  static final _seasonPattern = RegExp(r'\bS(\d{1,2})(?=E|\b)');
  static final _seasonEpisodePattern = RegExp(r'\bS(\d{1,2})E\d');
  static final _cjkSeasonPattern = RegExp(r'第\s*([一二三四五六七八九十\d]+)\s*[季期部]');
  static final _englishSeasonPatterns = [
    RegExp(r'\bSEASON\s*(\d{1,2})\b'),
    RegExp(r'\b(\d{1,2})(?:ST|ND|RD|TH)\s+SEASON\b'),
  ];
  static final _wordSeasonPattern = RegExp(
    r'\b(SECOND|THIRD|FOURTH|FIFTH|SIXTH)\s+SEASON\b',
  );
  static const _wordSeasonOrdinals = {
    'SECOND': 2,
    'THIRD': 3,
    'FOURTH': 4,
    'FIFTH': 5,
    'SIXTH': 6,
  };
  static final _episodePattern = RegExp(
    r'(?:S\d{1,2}E|\bEP?\s*|第\s*|[\[【［]\s*|\s-\s+)(\d{1,4}(?:\.\d+)?)(?:\s*[-~～–]\s*(\d{1,4}(?:\.\d+)?))?(?:V\d+)?(?:END|完)?(?=\s|[\]】］話话集]|$)',
  );

  /// Purpose: Parse an explicit season marker from an uppercased release title.
  /// Inputs: Uppercased title string.
  /// Returns: Season ordinal (`1..99`) or null when unmarked.
  /// Side effects: None.
  /// Notes: Understands `S02`, `S02E..`, `第二季`, `第2期`, `Season 2`, `2nd Season` and `Second Season`.
  static int? _extractSeason(String t) {
    final s = _seasonPattern.firstMatch(t);
    if (s != null) return int.tryParse(s[1]!);
    final cjk = _cjkSeasonPattern.firstMatch(t);
    if (cjk != null) {
      final raw = cjk[1]!;
      final arabic = int.tryParse(raw);
      if (arabic != null) return arabic;
      const digits = '一二三四五六七八九';
      if (raw == '十') return 10;
      if (raw.length == 1) {
        final idx = digits.indexOf(raw);
        if (idx >= 0) return idx + 1;
      }
    }
    for (final p in _englishSeasonPatterns) {
      final m = p.firstMatch(t);
      if (m != null) return int.tryParse(m[1]!);
    }
    final word = _wordSeasonPattern.firstMatch(t);
    if (word != null) return _wordSeasonOrdinals[word[1]!];
    return null;
  }

  /// Purpose: Extract raw episode bounds and season hints without applying an offset.
  /// Inputs: None.
  /// Returns: Parsed range and season flags, or null for promos, extras or ambiguous titles.
  /// Side effects: None.
  /// Notes: Recognizes both `SxxExx` and explicit CJK/English season phrases in the release title.
  ParsedEpisode? parseEpisode() {
    final t = title.toUpperCase();
    if (_promoPattern.hasMatch(t) || _extraPattern.hasMatch(t)) return null;
    final parsedSeason = _extractSeason(t);
    final seasonRelative = _seasonEpisodePattern.hasMatch(t);
    final matches = _episodePattern
        .allMatches(t)
        .where(
          (m) =>
              !{'480', '720', '1080', '2160'}.contains(m[1]) &&
              !RegExp(r'^(19|20)\d\d$').hasMatch(m[1]!),
        )
        .toList();
    if (episode.isEmpty && matches.length != 1) return null;
    final a = int.tryParse(episode.isEmpty ? matches.single[1]! : episode);
    final b = episode.isEmpty && matches.single[2] != null
        ? int.tryParse(matches.single[2]!)
        : a;
    if (a == null || b == null || b < a || b - a > 1000) return null;
    return (
      start: a,
      end: b,
      season: parsedSeason,
      seasonRelative: seasonRelative,
    );
  }

  /// Purpose: Map explicit numbers to canonical episode IDs.
  /// Inputs: Inclusive limits, confirmed offset and optional season.
  /// Returns: Episode IDs, zero for extras, -1 for review or empty for promos.
  /// Side effects: None.
  /// Notes: Missing episodes never shift subsequent numbers. Explicit `SxxExx` releases always stay season-relative; titles carrying matching `第二季`/`Season 2` phrases fall back to 1:1 only when applying the continuous offset would fall out of range.
  List<int> mapEpisodes(int start, int? end, {int offset = 0, int? season}) {
    final t = title.toUpperCase();
    if (_promoPattern.hasMatch(t)) return [];
    if (_extraPattern.hasMatch(t)) return [0];
    final parsed = parseEpisode();
    if (parsed == null) return [-1];
    if (parsed.season != null && parsed.season != season) return [-1];

    bool inRange(int low, int high) =>
        low >= start && (end == null || high <= end);

    if (parsed.seasonRelative) {
      return inRange(parsed.start, parsed.end)
          ? [for (var i = parsed.start; i <= parsed.end; i++) i]
          : [-1];
    }

    final shiftedLow = parsed.start + offset;
    final shiftedHigh = parsed.end + offset;
    if (inRange(shiftedLow, shiftedHigh)) {
      return [for (var i = shiftedLow; i <= shiftedHigh; i++) i];
    }
    // A title explicitly declaring the matching season (e.g. `第二季 - 01`, `Season 2 - 01`)
    // that falls below `start` under a negative continuous offset is unambiguously 1:1.
    if (parsed.season != null &&
        parsed.season == season &&
        offset < 0 &&
        shiftedLow < start &&
        inRange(parsed.start, parsed.end)) {
      return [for (var i = parsed.start; i <= parsed.end; i++) i];
    }
    return [-1];
  }
}

/// Purpose: Automatically infer `0` (1:1) offsets for teams whose post-premiere releases use season-relative numbering without a season tag.
/// Inputs: Release list, local bounds, default binding offset, season ordinal and optional season premiere date.
/// Returns: Map of `team -> inferredOffset` containing only high-confidence automatic adjustments.
/// Side effects: None.
/// Notes: Requires `firstAirDate` and `offset < 0`, ignoring older releases dated more than 7 days before `firstAirDate` so prior-season torrents never pollute a sequel.
Map<String, int> inferTeamOffsets(
  Iterable<Release> rows, {
  required int start,
  required int? end,
  required int offset,
  required int? season,
  DateTime? firstAirDate,
}) {
  if (offset >= 0 || firstAirDate == null) return const {};
  final cutoff = firstAirDate.toUtc().subtract(const Duration(days: 7));
  final byTeam = <String, List<ParsedEpisode>>{};
  for (final r in rows) {
    final team = r.team.trim();
    if (team.isEmpty || team == '-') continue;
    final published = DateTime.tryParse(r.createdAt)?.toUtc();
    if (published == null || published.isBefore(cutoff)) continue;
    final parsed = r.parseEpisode();
    if (parsed == null || parsed.seasonRelative) continue;
    if (parsed.season != null && parsed.season != season) continue;
    (byTeam[team] ??= []).add(parsed);
  }
  final inferred = <String, int>{};
  bool inRange(int low, int high) =>
      low >= start && (end == null || high <= end);
  for (final entry in byTeam.entries) {
    final items = entry.value;
    var shiftedHits = 0;
    var directHits = 0;
    for (final p in items) {
      if (inRange(p.start + offset, p.end + offset)) shiftedHits++;
      if (inRange(p.start, p.end)) directHits++;
    }
    // Only infer 1:1 when the team has post-premiere episodes that completely fail
    // under the negative offset yet all land cleanly in the local season at 0.
    if (shiftedHits == 0 && directHits > 0 && directHits == items.length) {
      inferred[entry.key] = 0;
    }
  }
  return inferred;
}
