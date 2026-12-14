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
  test('mixed continuous and explicit season-relative numbering coexist', () {
    const cases = {
      '[桜都字幕组] 冰之城墙 / Koori no Jouheki [14][1080P][简繁内封]': [-1],
      '[桜都字幕组] 冰之城墙 / Koori no Jouheki [24][1080P][繁体内嵌]': [10],
      '[SweetSub&LoliHouse] 冰之城墙 / Koori no Jouheki - 25 [WebRip 1080p HEVC-10bit AAC][简繁日内封字幕]':
          [11],
      '[SweetSub][冰之城墙][Koori no Jouheki][25][WebRip][1080P][AVC 8bit][简日双语]': [
        11,
      ],
      '冰之城牆「氷の城壁」The Ramparts of Ice S02E11 1080p 日英雙語-多國字幕': [11],
      '冰之城牆「氷の城壁」The Ramparts of Ice S01E11 1080p': [-1],
      '冰之城牆「氷の城壁」The Ramparts of Ice S02E11-12 1080p': [11, 12],
      '冰之城牆「氷の城壁」The Ramparts of Ice S02E25 1080p': [-1],
      '[Group] 冰之城墙 S02 [25][1080P]': [11],
      '[沸班亚马制作组] 冰之城墙 第二季 - 01 [NF WebRip 1080p H265]': [1],
      '[ToonsHub] 冰之城墙 第二季 / The Ramparts of Ice Season 2 - 01 [1080P]': [1],
      '[某字幕组] 冰之城墙 第二季 [24][1080P]': [10],
      '[某字幕组] 冰之城墙 第一季 - 01 [1080P]': [-1],
    };
    for (final entry in cases.entries) {
      expect(
        Release({
          'title': entry.key,
        }).mapEpisodes(1, 12, offset: -14, season: 2),
        entry.value,
        reason: entry.key,
      );
    }
    // Open-ended seasons (end == null) also map both [25] and S02E11 to 11.
    expect(
      Release({
        'title': 'The Ramparts of Ice S02E11 1080p',
      }).mapEpisodes(1, null, offset: -14, season: 2),
      [11],
    );
    expect(
      Release({
        'title': 'The Ramparts of Ice S02E11 1080p',
        'episode': '11',
      }).mapEpisodes(1, 12, offset: -14, season: 2),
      [11],
    );
    // Missing local season keeps explicit S02E11 reviewable.
    expect(
      Release({
        'title': 'The Ramparts of Ice S02E11 1080p',
      }).mapEpisodes(1, 12, offset: -14),
      [-1],
    );
    // Raw parse exposes season-relative flag for UI alignment preview.
    expect(
      Release({'title': 'The Ramparts of Ice S02E11 1080p'}).parseEpisode(),
      (start: 11, end: 11, season: 2, seasonRelative: true),
    );
    expect(Release({'title': '[桜都字幕组] 冰之城墙 [25][1080P]'}).parseEpisode(), (
      start: 25,
      end: 25,
      season: null,
      seasonRelative: false,
    ));
    // Automatic per-team inference detects post-premiere 1:1 teams without touching S1 releases.
    final inferred = inferTeamOffsets(
      [
        Release.normalized(
          title: '[桜都字幕组] 冰之城墙 [14][1080P]',
          provider: 'dmhy',
          providerId: '1',
          team: '桜都字幕组',
          createdAt: '2026-07-06T10:00:00Z',
        ),
        Release.normalized(
          title: '[桜都字幕组] 冰之城墙 [24][1080P]',
          provider: 'dmhy',
          providerId: '2',
          team: '桜都字幕组',
          createdAt: '2026-12-05T10:00:00Z',
        ),
        Release.normalized(
          title: '[NewSub] 冰之城墙 [01][1080P]',
          provider: 'dmhy',
          providerId: '3',
          team: 'NewSub',
          createdAt: '2026-10-02T10:00:00Z',
        ),
        Release.normalized(
          title: '[NewSub] 冰之城墙 [02][1080P]',
          provider: 'dmhy',
          providerId: '4',
          team: 'NewSub',
          createdAt: '2026-10-09T10:00:00Z',
        ),
      ],
      start: 1,
      end: 12,
      offset: -14,
      season: 2,
      firstAirDate: DateTime.utc(2026, 10, 1),
    );
    expect(inferred, {'NewSub': 0});
  });
  test('title search returns releases without subjectId', () async {
    final api = GardenClient(
      MockClient((request) async {
        expect(request.url.queryParameters['search'], '冰之城墙');
        expect(request.url.queryParameters['subject'], isNull);
        return Response.bytes(
          utf8.encode(
            '{"status":"OK","pagination":{"page":1,"complete":true},"resources":['
            '{"title":"[SweetSub][冰之城墙][25][1080P]","subjectId":null},'
            '{"title":"冰之城牆 S02E11 1080p","subjectId":null},'
            '{"title":"[桜都字幕组] 冰之城墙 [24][1080P]","subjectId":665390}'
            ']}',
          ),
          200,
        );
      }),
    );
    final page = await api.fetch('冰之城墙', null);
    expect(page.items.length, 3);
    expect(
      page.items
          .map((r) => r.mapEpisodes(1, 12, offset: -14, season: 2))
          .toList(),
      [
        [11],
        [11],
        [10],
      ],
    );
    api.close();
  });
  test(
    'only reliable hashes match, no sensitive links in cache, magnet target derives safely',
    () {
      final a = Release.normalized(
        title: 'a',
        provider: 'moe',
        providerId: 'abc',
        infoHash: 'magnet:?xt=urn:btih:${'A' * 32}&tr=private',
        href: 'https://bangumi.moe/x?token=private',
      );
      expect(a.hash, '0' * 40);
      expect(a.magnetUri?.toString(), 'magnet:?xt=urn:btih:${'0' * 40}');
      expect(jsonEncode(a.toJson()), isNot(contains('private')));
      final restored = Release(a.toJson());
      expect(restored.magnetUri?.toString(), 'magnet:?xt=urn:btih:${'0' * 40}');
      final api = GardenClient(MockClient((_) async => Response('', 200)));
      final target = api.downloadTarget(restored);
      expect(target?.kind, ResourceTargetKind.magnet);
      expect(target?.uri.toString(), 'magnet:?xt=urn:btih:${'0' * 40}');
      final bad = Release({'title': 'b', 'hash': 'bad'});
      expect(bad.hash, isNull);
      expect(bad.magnetUri, isNull);
      expect(api.downloadTarget(bad), isNull);
      api.close();
    },
  );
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
  test(
    'interactive provider search combines active subjects, archived IDs and keyword summary',
    () async {
      var subjectCalls = 0;
      final api = GardenClient(
        MockClient((request) async {
          if (request.url.path == '/subjects') {
            subjectCalls++;
            return Response.bytes(
              utf8.encode(
                '{"status":"OK","subjects":['
                '{"id":665390,"name":"冰之城墙 第二季","activedAt":"2026-09-30T16:00:00Z","search":{"include":["氷の城壁 第2期"]}}'
                ']}',
              ),
              200,
            );
          }
          expect(request.url.queryParameters['search'], '冰之城墙');
          return Response.bytes(
            utf8.encode(
              '{"status":"OK","resources":['
              '{"title":"[SweetSub&LoliHouse] 冰之城墙 / Koori no Jouheki - 25 [1080P]","subjectId":null,"createdAt":"2026-12-11T10:00:00Z"},'
              '{"title":"[桜都字幕组] 冰之城墙 / Koori no Jouheki [24][1080P]","subjectId":665390,"createdAt":"2026-12-05T10:00:00Z"},'
              '{"title":"[桜都字幕组] 冰之城墙 / Koori no Jouheki [23][1080P]","subjectId":665390,"createdAt":"2026-11-28T10:00:00Z"},'
              '{"title":"[桜都字幕组] 冰之城墙 / Koori no Jouheki [14][1080P]","subjectId":535669,"createdAt":"2026-06-28T10:00:00Z"}'
              ']}',
            ),
            200,
          );
        }),
      );
      final results = await api.search('冰之城墙');
      expect(results.length, 3);
      // First entry is keyword search covering untagged releases.
      expect(results[0].isKeyword, isTrue);
      expect(results[0].binding, '冰之城墙');
      expect(results[0].count, 4);
      expect(results[0].sample, contains('- 25'));
      // Second entry is active catalog subject 665390 with 2 hits.
      expect(results[1].isKeyword, isFalse);
      expect(results[1].binding, '665390');
      expect(results[1].name, '冰之城墙 第二季');
      expect(results[1].count, 2);
      expect(results[1].date, '2026-09-30');
      // Third entry is archived subject 535669 with cleaned display name.
      expect(results[2].isKeyword, isFalse);
      expect(results[2].binding, '535669');
      expect(results[2].name, '冰之城墙 / Koori no Jouheki');
      expect(results[2].count, 1);
      // Repeated search in same session reuses cached /subjects.
      await api.search('冰之城墙');
      expect(subjectCalls, 1);
      api.close();
    },
  );
  test(
    'extractFansubTeam recognizes Chinese, fullwidth, lenticular and ASCII brackets on live and cached rows',
    () async {
      expect(
        extractFansubTeam(
          '【TSDM字幕组】[学生会也有洞！][03][MP4][WEB-DL][AVC 8bit 1080p AAC][简日双语内嵌]',
        ),
        'TSDM字幕组',
      );
      expect(extractFansubTeam('[UHA-WINGS][Seitokai][02][1080P]'), 'UHA-WINGS');
      expect(extractFansubTeam('［喵萌奶茶屋］ 学生会也有洞！ ［03］[1080P]'), '喵萌奶茶屋');
      expect(extractFansubTeam('〖澄空学园〗 某某动画 [01]'), '澄空学园');
      expect(extractFansubTeam('〔北宇治字幕组〕 某某动画 [01]'), '北宇治字幕组');
      expect(
        extractFansubTeam('  【10月新番】【 TSDM字幕组 】 [学生会也有洞！][03]'),
        'TSDM字幕组',
      );
      expect(extractFansubTeam('[03]'), isNull);
      expect(extractFansubTeam('【01-12】'), isNull);
      expect(extractFansubTeam('学生会也有洞！ [03]'), isNull);

      // Cached releases that previously persisted `team: '-'` resolve automatically on reload.
      final cachedRow = Release({
        'title': '【TSDM字幕组】[学生会也有洞！][03][MP4][1080P][简日双语内嵌]',
        'team': '-',
      });
      expect(cachedRow.team, 'TSDM字幕组');
      expect(cachedRow.tags.first, 'TSDM字幕组');

      // Fullwidth brackets also parse episodes cleanly.
      final fullwidth = Release({'title': '［喵萌奶茶屋］ 学生会也有洞！ ［03］[1080P]'});
      expect(fullwidth.team, '喵萌奶茶屋');
      expect(fullwidth.mapEpisodes(1, 12), [3]);

      // GardenClient.fetch resolves Chinese-bracket teams even when API omits or blanks `team`.
      final api = GardenClient(
        MockClient((_) async {
          return Response.bytes(
            utf8.encode(
              '{"status":"OK","pagination":{"page":1,"complete":true},"resources":['
              '{"title":"【TSDM字幕组】[学生会也有洞！][03][1080P]","provider":"dmhy","providerId":"1"},'
              '{"title":"［幻樱字幕组］[学生会也有洞！][03][1080P]","team":"","provider":"dmhy","providerId":"2"}'
              ']}',
            ),
            200,
          );
        }),
      );
      final page = await api.fetch('学生会也有洞', null);
      expect(page.items.map((r) => r.team).toList(), ['TSDM字幕组', '幻樱字幕组']);
      api.close();
    },
  );
}
