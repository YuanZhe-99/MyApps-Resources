/// How a related work relates to the record that lists it, normalised across
/// AniList, MyAnimeList and bangumi.tv.
enum AnimeRelationType {
  /// The work that came before.
  prequel,

  /// The work that comes next.
  sequel,

  /// The main story this work belongs to.
  parent,

  /// A side story, OVA or special of the same story.
  sideStory,

  /// A recap or compilation.
  summary,

  /// A spin-off: a different work in the same world.
  spinOff,

  /// An alternative version or setting.
  alternative,

  /// Anything else (character crossover, adaptation source, …).
  other;

  /// Purpose: Report whether this relation places both works in one series.
  /// Inputs: None.
  /// Returns: `bool` — true for prequel, sequel, parent, side story and
  /// summary.
  /// Side effects: None.
  /// Notes: Spin-offs and alternatives are offered as series suggestions only.
  bool get isSameSeries => switch (this) {
    prequel || sequel || parent || sideStory || summary => true,
    _ => false,
  };
}

const _externalRelationJsonKeys = {
  'source',
  'type',
  'targetUrl',
  'title',
  'format',
};

/// One related work an external database lists for an anime.
///
/// Public metadata: it syncs, is backed up, and stays in share files like the
/// rest of `externalMeta`. Written only through
/// `AnimeStorage.patchExternalMeta`, never bumping `modifiedAt`.
class AnimeExternalRelation {
  /// Display name of the database that reported it, e.g. `AniList`.
  final String source;

  /// The normalised relation.
  final AnimeRelationType type;

  /// The related work's page URL on that database.
  final String? targetUrl;

  /// The related work's title, as the database reports it.
  final String? title;

  /// The related work's release format, e.g. `TV`, `MOVIE`.
  final String? format;

  /// JSON fields this app version does not understand yet; also holds the
  /// source's raw relation name (`rawType`) when it mapped to `other`.
  final Map<String, dynamic> extraJson;

  /// Purpose: Create an external relation.
  /// Inputs: `source`, `type`, `targetUrl`, `title`, `format`, `extraJson`.
  /// Returns: A new `AnimeExternalRelation`.
  /// Side effects: None.
  /// Notes: None.
  const AnimeExternalRelation({
    required this.source,
    required this.type,
    this.targetUrl,
    this.title,
    this.format,
    this.extraJson = const {},
  });

  /// Purpose: Serialize this value into a JSON-compatible map.
  /// Inputs: None.
  /// Returns: `Map<String, dynamic>`.
  /// Side effects: None.
  /// Notes: A `type` this build could not parse stays in `extraJson` and is
  /// written back verbatim instead of `other`.
  Map<String, dynamic> toJson() {
    final json = Map<String, dynamic>.from(extraJson);
    if (!extraJson.containsKey('source')) json['source'] = source;
    if (!extraJson.containsKey('type')) json['type'] = type.name;
    if (targetUrl != null) json['targetUrl'] = targetUrl;
    if (title != null) json['title'] = title;
    if (format != null) json['format'] = format;
    return json;
  }

  /// Purpose: Create an instance from a JSON-compatible map.
  /// Inputs: `json`.
  /// Returns: A new `AnimeExternalRelation`.
  /// Side effects: None.
  /// Notes: An unknown or unparseable `type` reads as `other` and is kept in
  /// `extraJson`; non-string fields are kept there too.
  factory AnimeExternalRelation.fromJson(Map<String, dynamic> json) {
    final extraJson = Map<String, dynamic>.from(json)
      ..removeWhere((k, _) => _externalRelationJsonKeys.contains(k));
    String? readString(String key) {
      final raw = json[key];
      if (raw is String) return raw;
      if (json.containsKey(key)) extraJson[key] = raw;
      return null;
    }

    final rawType = json['type'];
    var type = AnimeRelationType.other;
    final known = rawType is String
        ? AnimeRelationType.values.where((t) => t.name == rawType).firstOrNull
        : null;
    if (known != null) {
      type = known;
    } else if (json.containsKey('type')) {
      extraJson['type'] = rawType;
    }
    return AnimeExternalRelation(
      source: readString('source') ?? '',
      type: type,
      targetUrl: readString('targetUrl'),
      title: readString('title'),
      format: readString('format'),
      extraJson: extraJson,
    );
  }
}
