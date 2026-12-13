typedef Json = Map<String, dynamic>;
typedef Subject = ({String id, String name, String date, int score});
typedef ResourcePage = ({List<Release> items, String? next});
typedef Source = ({String name, ResourceAdapter Function() create});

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

class Release {
  final String title, provider, team, href, createdAt, providerId, episode;
  final int size;
  final String? hash;

  /// Purpose: Construct a normalized release without assuming a wire format.
  /// Inputs: Adapter-provided metadata and optional canonical episode number.
  /// Returns: Release with a validated content identifier.
  /// Side effects: None.
  /// Notes: Provider IDs can be nonnumeric.
  Release.normalized({
    required this.title,
    required this.provider,
    required this.providerId,
    this.team = '-',
    this.href = '',
    this.createdAt = '',
    this.episode = '',
    this.size = 0,
    String? infoHash,
  }) : hash = _hash(infoHash ?? '');

  /// Purpose: Project API and cached rows onto safe resource fields.
  /// Inputs: Decoded JSON object.
  /// Returns: Resource metadata.
  /// Side effects: None.
  /// Notes: Raw magnets and publisher objects are discarded.
  Release(Json row)
    : title = row['title'] as String,
      provider = '${row['provider'] ?? ''}',
      providerId = '${row['providerId'] ?? ''}',
      createdAt = '${row['createdAt'] ?? ''}',
      href = '${row['href'] ?? ''}',
      size = int.tryParse('${row['size']}') ?? 0,
      hash = _hash('${row['hash']}'),
      team = '${row['team'] ?? '-'}',
      episode = '${row['episode'] ?? ''}';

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

  /// Purpose: Map explicit numbers to canonical episode IDs.
  /// Inputs: Inclusive limits, confirmed offset and optional season.
  /// Returns: Episode IDs, zero for extras, -1 for review or empty for promos.
  /// Side effects: None.
  /// Notes: Missing episodes never shift subsequent numbers.
  List<int> mapEpisodes(int start, int? end, {int offset = 0, int? season}) {
    final t = title.toUpperCase();
    if (RegExp(r'\b(?:NCOP|NCED|PV)\d*\b').hasMatch(t)) return [];
    if (RegExp(r'\b(?:OVA|OAD|SP)\d*\b').hasMatch(t)) return [0];
    final s = RegExp(r'\bS(\d{1,2})(?=E|\b)').firstMatch(t);
    if (s != null && int.parse(s[1]!) != season) return [-1];
    final pattern = RegExp(
      r'(?:S\d{1,2}E|\bEP?\s*|第\s*|[\[【]\s*|\s-\s+)(\d{1,4}(?:\.\d+)?)(?:\s*[-~～–]\s*(\d{1,4}(?:\.\d+)?))?(?:V\d+)?(?:END|完)?(?=\s|[\]】話话集]|$)',
    );
    final matches = pattern
        .allMatches(t)
        .where(
          (m) =>
              !{'480', '720', '1080', '2160'}.contains(m[1]) &&
              !RegExp(r'^(19|20)\d\d$').hasMatch(m[1]!),
        )
        .toList();
    if (episode.isEmpty && matches.length != 1) return [-1];
    final a = int.tryParse(episode.isEmpty ? matches.single[1]! : episode);
    final b = episode.isEmpty && matches.single[2] != null
        ? int.tryParse(matches.single[2]!)
        : a;
    if (a == null ||
        b == null ||
        b < a ||
        b - a > 1000 ||
        a + offset < start ||
        (end != null && b + offset > end))
      return [-1];
    return [for (var i = a; i <= b; i++) i + offset];
  }
}
