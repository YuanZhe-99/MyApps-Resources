import 'dart:convert';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:myapps_resources/myapps_resources.dart';
import 'package:test/test.dart';

/// Purpose: Check provider boundaries and episode identity.
/// Inputs: Synthetic rows.
/// Returns: None.
/// Side effects: Runs offline tests.
/// Notes: No private media data.
void main() {
  test('numbering, gaps, extras, batches and season boundaries', () {
    for (final entry in {
      '[03]': [3],
      'EP03': [3],
      '第03話': [3],
      '[03v2]': [3],
      '[03-04]': [3, 4],
      '[01-12]': List.generate(12, (i) => i + 1),
      '[12.5]': [-1],
      'SP01': [0],
      'OVA': [0],
      'NCED': <int>[],
      'PV 2': <int>[],
      'S02E03': [3],
      'S01E03': [-1],
      'Show - 04 [1080P]': [4],
      '[03] [05]': [-1],
    }.entries) {
      expect(
        Release({'title': entry.key}).mapEpisodes(1, 12, season: 2),
        entry.value,
        reason: entry.key,
      );
    }
    expect(Release({'title': '[15]'}).mapEpisodes(1, 12, offset: -12), [3]);
  });
  test('only reliable hashes match, no sensitive links in cache', () {
    final a = Release.normalized(
      title: 'a',
      provider: 'moe',
      providerId: 'abc',
      infoHash: 'magnet:?xt=urn:btih:${'A' * 32}&tr=private',
      href: 'https://bangumi.moe/x?token=private',
    );
    expect(a.hash, '0' * 40);
    expect(jsonEncode(a.toJson()), isNot(contains('private')));
    expect(Release({'title': 'b', 'hash': 'bad'}).hash, isNull);
  });
  test('older title searches remain candidates and ANi opens a page', () async {
    final api = GardenClient(
      MockClient(
        (request) async => Response(
          request.url.path == '/subjects'
              ? '{"status":"OK","subjects":[]}'
              : '{"status":"OK","resources":[{"title":"Older show [03]","subjectId":70}]}',
          200,
        ),
      ),
    );
    final result = await api.match(['Older show'], null);
    expect(result.single.id, '70');
    expect(result.single.score, lessThan(100));
    final row = Release.normalized(
      title: 'a',
      provider: 'ani',
      providerId: 'a' * 40,
      href: 'https://tds.ani.rip/file.torrent',
    );
    expect(api.pageLink(row)?.path, '/detail/ani/${'a' * 40}');
    expect(
      api.pageLink(Release({'title': 'b', 'href': 'https://evil.example/a'})),
      isNull,
    );
    api.close();
  });
  test('dates disambiguate alias matches', () {
    expect(bangumiId('https://bgm.tv/subject/123'), 123);
    expect(bangumiId('https://fake.example/subject/123'), isNull);
    final matches = matchSubjects(
      [
        for (final year in [2024, 2026])
          {
            'id': year,
            'name': 'Example',
            'search': {
              'include': ['示例'],
            },
            'activedAt': '$year-01-01',
          },
      ],
      ['示例'],
      DateTime.utc(2026),
    );
    expect(matches.first.id, '2026');
    expect(matches.last.score, lessThan(100));
  });
  test('bounded retry, page parameters and subject filtering', () async {
    var count = 0;
    final api = GardenClient(
      MockClient((request) async {
        expect(request.url.queryParameters['subject'], '42');
        expect(request.url.queryParameters['page'], '2');
        if (count++ == 0)
          return Response('', 429, headers: {'retry-after': '0'});
        return Response(
          '{"status":"OK","pagination":{"page":2,"complete":true},"resources":[{"title":"x","subjectId":42},{"title":"y","subjectId":7}]}',
          200,
        );
      }),
    );
    final result = await api.fetch('42', '2');
    expect(result.items.single.title, 'x');
    expect(result.next, isNull);
    expect(count, 2);
  });
  test('invalid response is not treated as an empty page', () async {
    final api = GardenClient(MockClient((_) async => Response('{}', 200)));
    await expectLater(api.fetch('show', null), throwsFormatException);
  });
}
