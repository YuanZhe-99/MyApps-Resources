import 'dart:convert';
import 'package:myapps_resources/myapps_resources.dart';
import 'package:test/test.dart';

/// Purpose: Exercise adapter replacement and durable scheduling.
/// Inputs: Synthetic records and explicit clocks.
/// Returns: None.
/// Side effects: Runs offline tests.
/// Notes: Reconstruct the planner between calls to simulate reopening.
void main() {
  final now = DateTime.utc(2026, 12, 13);
  const fresh = FetchJob(
    'a',
    FetchKind.refresh,
    gaps: 1,
    interval: Duration(days: 1),
  );
  const gap = FetchJob(
    'b',
    FetchKind.discovery,
    gaps: 5,
    interval: Duration(days: 30),
  );
  const live = {'a', 'b'};
  test(
    'an interrupted discovery retries after one hour instead of one month',
    () {
      final first = FetchPlanner(now, null)..reserve([gap], live);
      final next = FetchPlanner(
        now.add(const Duration(hours: 1)),
        jsonDecode(jsonEncode(first.toJson())),
      );
      expect(next.reserve([gap], live), gap);
    },
  );
  test('gaps win on short visits, older waiting tasks eventually win', () {
    final plan = FetchPlanner(now, null);
    expect(plan.reserve([fresh, gap], live), gap);
    plan.finish(gap, true);
    final state = jsonDecode(jsonEncode(plan.toJson()));
    final later = FetchPlanner(now.add(const Duration(days: 5)), state);
    expect(
      later.reserve(
        [
          const FetchJob(
            'c',
            FetchKind.discovery,
            gaps: 6,
            interval: Duration(days: 30),
          ),
          fresh,
          gap,
        ],
        {...live, 'c'},
      ),
      fresh,
    );
  });
  test(
    'one anime cools across queues but refresh cannot suppress discovery for a month',
    () {
      final plan = FetchPlanner(now, null);
      const discovery = FetchJob(
        'a',
        FetchKind.discovery,
        interval: Duration(days: 30),
      );
      plan.reserve([fresh], live);
      plan.finish(fresh, true);
      final state = jsonEncode(plan.toJson());
      expect(
        FetchPlanner(
          now.add(const Duration(minutes: 29)),
          jsonDecode(state),
        ).reserve([discovery], live),
        isNull,
      );
      expect(
        FetchPlanner(
          now.add(const Duration(minutes: 30)),
          jsonDecode(state),
        ).reserve([discovery], live),
        discovery,
      );
    },
  );
  test('limits persist through reopen, long absence does not burst', () {
    Object? state;
    final ids = {for (int n = 0; n < 70; n++) '$n'};
    final jobs = ids.map(
      (id) =>
          FetchJob(id, FetchKind.refresh, interval: const Duration(days: 1)),
    );
    for (int batch = 0; batch < 4; batch++) {
      for (int n = 0; n <= 12; n++) {
        final plan = FetchPlanner(
          now.add(Duration(minutes: batch * 15)),
          state,
        );
        final picked = plan.reserve(jobs, ids);
        expect(picked, n == 12 ? isNull : isNotNull);
        if (picked != null) plan.finish(picked, true);
        state = jsonDecode(jsonEncode(plan.toJson()));
      }
    }
    expect(
      FetchPlanner(now.add(const Duration(hours: 2)), state).reserve(jobs, ids),
      isNull,
    );
    expect(
      FetchPlanner(now.add(const Duration(days: 3)), state).reserve(jobs, ids),
      isNotNull,
    );
  });
  test('failed jobs retry independently after the backoff', () {
    final plan = FetchPlanner(now, null);
    plan.reserve([gap], live);
    plan.finish(gap, false);
    expect(
      FetchPlanner(
        now.add(const Duration(minutes: 59)),
        plan.toJson(),
      ).reserve([gap], live),
      isNull,
    );
    expect(
      FetchPlanner(
        now.add(const Duration(hours: 1)),
        plan.toJson(),
      ).reserve([gap], live),
      gap,
    );
  });
  test(
    'custom search and opaque refresh replace built-ins without UI changes',
    () async {
      final client = MetadataClient(
        userAgent: 'test',
        toSimplified: (s) => s,
        toTraditional: (s) => s,
        registry: (_) => [
          MetadataAdapter(
            'demo',
            (q) async => [AnimeSearchResult(source: 'demo', title: q)],
            identify: (uri) =>
                uri.host == 'example.org' ? uri.pathSegments.first : null,
            refresh: (id) async => AnimeSearchResult(source: 'demo', title: id),
          ),
          MetadataAdapter('offline', (_) => throw StateError('offline')),
        ],
      );
      expect((await client.searchAll('Example')).single.source, 'demo');
      expect(
        (await client.fetchByUrl('https://example.org/opaque'))?.title,
        'opaque',
      );
      expect(client.resolve('https://bgm.tv/subject/42'), isNull);
    },
  );
  test(
    'high-confidence cross-source merge collapses duplicates without merging distinct seasons',
    () {
      final client = MetadataClient(
        userAgent: 'test',
        toSimplified: (s) => s.replaceAll('牆', '墙'),
        toTraditional: (s) => s,
      );
      final raw = [
        AnimeSearchResult(
          source: AnimeSearchSource.acgsecrets,
          title: '冰之城牆 第二季',
          titleJa: '氷の城壁 第2期',
          firstAirDate: DateTime(2026, 10, 1),
          sourceUrl: 'https://acgsecrets.hk/bangumi/202610/#ice2',
        ),
        AnimeSearchResult(
          source: AnimeSearchSource.bangumi,
          title: '冰之城墙 第二季',
          titleJa: '氷の城壁 第2期',
          episodes: 0,
          firstAirDate: DateTime(2026, 10, 1),
          sourceUrl: 'https://bgm.tv/subject/665390',
        ),
        AnimeSearchResult(
          source: AnimeSearchSource.anilist,
          titleJa: '氷の城壁 第2期',
          titleRomaji: 'Koori no Jouheki 2nd Season',
          episodes: 12,
          firstAirDate: DateTime(2026, 10, 1),
          sourceUrl: 'https://anilist.co/anime/999',
        ),
        AnimeSearchResult(
          source: AnimeSearchSource.bangumi,
          title: '冰之城墙',
          titleJa: '氷の城壁',
          episodes: 14,
          firstAirDate: DateTime(2026, 4, 2),
          sourceUrl: 'https://bgm.tv/subject/535669',
        ),
        AnimeSearchResult(
          source: AnimeSearchSource.acgsecrets,
          title: '冰之城牆',
          titleJa: '氷の城壁',
          firstAirDate: DateTime(2026, 4, 2),
        ),
      ];
      final merged = client.mergeResults(
        raw,
        queryVariants: ['冰之城墙 第二季'],
        preferredLanguage: 'zh',
      );
      expect(merged.length, 2);
      // Season 2 merged across 3 sources and ranked first.
      expect(merged.first.items.length, 3);
      expect(merged.first.sources, [
        AnimeSearchSource.acgsecrets,
        AnimeSearchSource.bangumi,
        AnimeSearchSource.anilist,
      ]);
      expect(merged.first.episodes, 12);
      expect(
        merged.first.sourceUrls,
        contains('https://bgm.tv/subject/665390'),
      );
      // Season 1 kept completely separate and merged across its own 2 sources.
      expect(merged.last.items.length, 2);
      expect(merged.last.displayTitle, '冰之城墙');
      expect(merged.last.episodes, 14);
    },
  );
}
