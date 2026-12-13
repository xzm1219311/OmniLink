import 'package:fl_clash/models/chain.dart';
import 'package:test/test.dart';

Map<String, dynamic> ssNode(
  String name,
  String server,
  int port, {
  String password = 'pw',
}) {
  return {
    'name': name,
    'type': 'ss',
    'server': server,
    'port': port,
    'cipher': 'aes-128-gcm',
    'password': password,
  };
}

List<Map<String, dynamic>> groupsOf(Map<String, dynamic> config) {
  return [
    for (final group in config['proxy-groups'] as List)
      Map<String, dynamic>.from(group as Map),
  ];
}

Map<String, dynamic> groupNamed(Map<String, dynamic> config, String name) {
  return groupsOf(config).singleWhere((group) => group['name'] == name);
}

void main() {
  group('buildChainConfig', () {
    test('builds a two-hop chain with wrapper groups and clones', () {
      final result = buildChainConfig(hopPools: [
        [ssNode('R1', 'r1.example.com', 8388), ssNode('R2', 'r2.example.com', 8388)],
        [ssNode('L1', 'l1.example.com', 443), ssNode('L2', 'l2.example.com', 443)],
      ]);
      final config = result.config;
      final proxies = config['proxies'] as List;
      expect(proxies, hasLength(4));
      final clones = [
        for (final proxy in proxies)
          if ((proxy as Map)['name'].toString().endsWith('⟵链')) proxy,
      ];
      expect(clones, hasLength(2));
      for (final clone in clones) {
        expect(clone['dialer-proxy'], 'HOP1');
      }
      final hop1 = groupNamed(config, 'HOP1');
      expect(hop1['type'], 'select');
      expect(hop1['proxies'], ['HOP1-AUTO', 'R1', 'R2']);
      final hop1Auto = groupNamed(config, 'HOP1-AUTO');
      expect(hop1Auto['type'], 'url-test');
      expect(hop1Auto['proxies'], ['R1', 'R2']);
      expect(hop1Auto['interval'], 180);
      expect(hop1Auto['tolerance'], 100);
      final out = groupNamed(config, 'CHAIN-OUT');
      expect(out['type'], 'select');
      expect(out['proxies'], ['CHAIN-AUTO', 'L1 ⟵链', 'L2 ⟵链']);
      expect(config['rules'], ['MATCH,CHAIN-OUT']);
      final global = groupNamed(config, 'GLOBAL');
      expect(global['type'], 'select');
      expect(global['proxies'], ['CHAIN-OUT', 'DIRECT']);
      expect(result.warnings, isEmpty);
      expect(result.hopMemberNames, [
        ['R1', 'R2'],
        ['L1 ⟵链', 'L2 ⟵链'],
      ]);
    });

    test('chains three hops with escalating test pacing', () {
      final result = buildChainConfig(hopPools: [
        [ssNode('A', 'a.example.com', 1)],
        [ssNode('B', 'b.example.com', 2)],
        [ssNode('C', 'c.example.com', 3)],
      ]);
      final config = result.config;
      final proxies = {
        for (final proxy in config['proxies'] as List)
          (proxy as Map)['name'].toString(): proxy,
      };
      expect(proxies['B ⟵链']!['dialer-proxy'], 'HOP1');
      expect(proxies['C ⟵链']!['dialer-proxy'], 'HOP2');
      expect(groupNamed(config, 'HOP2-AUTO')['interval'], 300);
      expect(groupNamed(config, 'HOP2-AUTO')['tolerance'], 200);
      expect(groupNamed(config, 'CHAIN-AUTO')['interval'], 600);
      expect(groupNamed(config, 'CHAIN-AUTO')['tolerance'], 300);
      expect(groupsOf(config), hasLength(6));
    });

    test('builds a five-hop chain', () {
      final result = buildChainConfig(hopPools: [
        for (var i = 1; i <= 5; i++) [ssNode('N$i', 'n$i.example.com', i)],
      ]);
      expect(groupsOf(result.config), hasLength(10));
      expect(result.hopMemberNames, hasLength(5));
      expect(
        groupNamed(result.config, 'CHAIN-OUT')['proxies'],
        ['CHAIN-AUTO', 'N5 ⟵链'],
      );
    });

    test('rejects hop counts outside 2-5 and empty pools', () {
      expect(
        () => buildChainConfig(hopPools: [
          [ssNode('A', 'a.example.com', 1)],
        ]),
        throwsA(isA<ChainBuildException>()),
      );
      expect(
        () => buildChainConfig(hopPools: [
          for (var i = 0; i < 6; i++) [ssNode('N$i', 'n$i.example.com', i + 1)],
        ]),
        throwsA(isA<ChainBuildException>()),
      );
      expect(
        () => buildChainConfig(hopPools: [
          [ssNode('A', 'a.example.com', 1)],
          const [],
        ]),
        throwsA(isA<ChainBuildException>()),
      );
    });

    test('skips an endpoint that already appeared in an earlier hop', () {
      final shared = ssNode('Shared', 's.example.com', 8388);
      final result = buildChainConfig(hopPools: [
        [shared, ssNode('R', 'r.example.com', 8388)],
        [
          ssNode('SharedClone', 's.example.com', 8388),
          ssNode('L', 'l.example.com', 443),
        ],
      ]);
      expect(result.hopMemberNames[1], ['L ⟵链']);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single, contains('同一端点'));
    });

    test('fails when dedup empties a hop', () {
      final shared = ssNode('Shared', 's.example.com', 8388);
      expect(
        () => buildChainConfig(hopPools: [
          [shared],
          [ssNode('SameEndpoint', 's.example.com', 8388)],
        ]),
        throwsA(isA<ChainBuildException>()),
      );
    });

    test('renames nodes colliding with generated group names', () {
      final result = buildChainConfig(hopPools: [
        [ssNode('CHAIN-OUT', 'x.example.com', 1), ssNode('R', 'r.example.com', 2)],
        [ssNode('L', 'l.example.com', 3)],
      ]);
      expect(result.hopMemberNames[0].first, 'CHAIN-OUT (2)');
      expect(result.warnings.single, contains('已被占用'));
    });

    test('renames duplicate names inside one hop', () {
      final result = buildChainConfig(hopPools: [
        [
          ssNode('Dup', 'a.example.com', 1),
          ssNode('Dup', 'b.example.com', 2),
        ],
        [ssNode('L', 'l.example.com', 3)],
      ]);
      expect(result.hopMemberNames[0], ['Dup', 'Dup (2)']);
    });

    test('strips a dialer-proxy carried by a first-hop node', () {
      final node = ssNode('R', 'r.example.com', 1)..['dialer-proxy'] = 'OTHER';
      final result = buildChainConfig(hopPools: [
        [node],
        [ssNode('L', 'l.example.com', 2)],
      ]);
      final proxies = result.config['proxies'] as List;
      expect((proxies.first as Map).containsKey('dialer-proxy'), isFalse);
      expect(result.warnings.single, contains('dialer-proxy'));
    });
  });

  group('resolveChainHopPool', () {
    final config = <String, dynamic>{
      'proxies': [
        ssNode('JP-1', 'jp1.example.com', 1),
        ssNode('US-1', 'us1.example.com', 2),
        ssNode('US-2', 'us2.example.com', 3),
      ],
      'proxy-groups': [
        {
          'name': 'Manual',
          'type': 'select',
          'proxies': ['US-2', 'JP-1'],
        },
        {
          'name': 'Fed',
          'type': 'select',
          'use': ['some-provider'],
        },
      ],
    };

    test('profileAll returns every proxy', () {
      final pool = resolveChainHopPool(config, const ChainHop(profileId: 1, kind: ChainPoolKind.profileAll));
      expect(pool.map((p) => p['name']), ['JP-1', 'US-1', 'US-2']);
    });

    test('profileGroup follows member order and skips provider groups', () {
      final pool = resolveChainHopPool(
        config,
        const ChainHop(profileId: 1, kind: ChainPoolKind.profileGroup, groupName: 'Manual'),
      );
      expect(pool.map((p) => p['name']), ['US-2', 'JP-1']);
      final fed = resolveChainHopPool(
        config,
        const ChainHop(profileId: 1, kind: ChainPoolKind.profileGroup, groupName: 'Fed'),
      );
      expect(fed, isEmpty);
    });

    test('manual follows the picked order and drops unknown names', () {
      final pool = resolveChainHopPool(
        config,
        const ChainHop(
          profileId: 1,
          kind: ChainPoolKind.manual,
          nodeNames: ['US-1', 'GONE', 'JP-1'],
        ),
      );
      expect(pool.map((p) => p['name']), ['US-1', 'JP-1']);
    });

    test('country filters through the resolver', () {
      final pool = resolveChainHopPool(
        config,
        const ChainHop(profileId: 1, kind: ChainPoolKind.country, countryCode: 'US'),
        countryOf: (proxy) =>
            proxy['name'].toString().startsWith('US') ? 'US' : 'JP',
      );
      expect(pool.map((p) => p['name']), ['US-1', 'US-2']);
    });
  });

  group('resolveChainHopCurrent', () {
    test('resolves the automatic subgroup to its current node', () {
      expect(
        resolveChainHopCurrent(
          hopIndex: 1,
          isLast: false,
          groupNow: const {'HOP1': 'HOP1-AUTO', 'HOP1-AUTO': 'R2'},
          selectedMap: const {},
        ),
        'R2',
      );
    });

    test('a manual pick wins over the automatic choice', () {
      expect(
        resolveChainHopCurrent(
          hopIndex: 1,
          isLast: false,
          groupNow: const {'HOP1': 'HOP1-AUTO', 'HOP1-AUTO': 'R2'},
          selectedMap: const {'HOP1': 'R1'},
        ),
        'R1',
      );
    });

    test('resolves the last hop through CHAIN-OUT', () {
      expect(
        resolveChainHopCurrent(
          hopIndex: 2,
          isLast: true,
          groupNow: const {'CHAIN-OUT': 'CHAIN-AUTO', 'CHAIN-AUTO': 'L1 ⟵链'},
          selectedMap: const {},
        ),
        'L1 ⟵链',
      );
    });

    test('is empty before the core reports the group', () {
      expect(
        resolveChainHopCurrent(
          hopIndex: 1,
          isLast: false,
          groupNow: const {},
          selectedMap: const {},
        ),
        '',
      );
    });
  });

  group('ChainRepository', () {
    test('round-trips definitions through the store', () async {
      final values = <String, String>{};
      final repository = ChainRepository(_MemoryStore(values));
      const chains = [
        ChainDefinition(
          id: 'c1',
          name: '测试链',
          hops: [
            ChainHop(profileId: 7, kind: ChainPoolKind.profileAll),
            ChainHop(
              profileId: 9,
              kind: ChainPoolKind.manual,
              nodeNames: ['L1', 'L2'],
            ),
          ],
          generatedProfileId: 42,
        ),
      ];
      await repository.save(chains);
      final loaded = await repository.load();
      expect(loaded, hasLength(1));
      expect(loaded.single.name, '测试链');
      expect(loaded.single.hops[1].kind, ChainPoolKind.manual);
      expect(loaded.single.hops[1].nodeNames, ['L1', 'L2']);
      expect(loaded.single.generatedProfileId, 42);
    });

    test('loads empty on missing or malformed data', () async {
      final repository = ChainRepository(_MemoryStore({}));
      expect(await repository.load(), isEmpty);
      final broken = ChainRepository(
        _MemoryStore({ChainRepository.storageKey: '{oops'}),
      );
      expect(await broken.load(), isEmpty);
    });
  });
  group('rebuildChainsAfterSourceUpdate', () {
    ChainDefinition chain({
      required String id,
      required List<int> sources,
      int? generatedProfileId,
      bool needsRebuild = false,
    }) {
      return ChainDefinition(
        id: id,
        name: '链$id',
        hops: [
          for (final source in sources)
            ChainHop(profileId: source, kind: ChainPoolKind.profileAll),
        ],
        generatedProfileId: generatedProfileId,
        needsRebuild: needsRebuild,
      );
    }

    test('live chain regenerates, idle chain is flagged, others untouched',
        () async {
      final chains = [
        chain(
          id: 'live',
          sources: [1, 2],
          generatedProfileId: 99,
          needsRebuild: true,
        ),
        chain(id: 'idle', sources: [1, 3], generatedProfileId: 98),
        chain(id: 'other', sources: [4, 5], generatedProfileId: 97),
      ];
      final materialized = <String>[];
      List<ChainDefinition>? saved;
      final report = await rebuildChainsAfterSourceUpdate(
        chains: chains,
        updatedProfileId: 1,
        currentProfileId: 99,
        materialize: (chain) async {
          materialized.add(chain.id);
          return chain;
        },
        save: (next) async => saved = next,
      );
      expect(materialized, ['live']);
      expect(report.rebuilt, ['链live']);
      expect(report.pending, ['链idle']);
      expect(report.failures, isEmpty);
      final byId = {for (final item in saved!) item.id: item};
      expect(byId['live']!.needsRebuild, isFalse);
      expect(byId['idle']!.needsRebuild, isTrue);
      expect(byId['other']!.needsRebuild, isFalse);
    });

    test('failed regeneration keeps the old chain and flags it', () async {
      final chains = [
        chain(id: 'live', sources: [1, 2], generatedProfileId: 99),
      ];
      List<ChainDefinition>? saved;
      final report = await rebuildChainsAfterSourceUpdate(
        chains: chains,
        updatedProfileId: 2,
        currentProfileId: 99,
        materialize: (chain) async =>
            throw ChainBuildException('第 2 跳没有可用节点，无法生成链。'),
        save: (next) async => saved = next,
      );
      expect(report.rebuilt, isEmpty);
      expect(report.failures.single.chainName, '链live');
      expect(report.failures.single.error, contains('没有可用节点'));
      // The generated profile id survives: the old chain keeps running.
      expect(saved!.single.generatedProfileId, 99);
      expect(saved!.single.needsRebuild, isTrue);
    });

    test('no save when nothing references the updated profile', () async {
      var saves = 0;
      final report = await rebuildChainsAfterSourceUpdate(
        chains: [chain(id: 'a', sources: [4, 5], generatedProfileId: 97)],
        updatedProfileId: 1,
        currentProfileId: 97,
        materialize: (chain) async => chain,
        save: (_) async => saves++,
      );
      expect(saves, 0);
      expect(report.rebuilt, isEmpty);
      expect(report.pending, isEmpty);
    });

    test('a never-enabled chain is only flagged, never materialized',
        () async {
      var materialized = false;
      List<ChainDefinition>? saved;
      final report = await rebuildChainsAfterSourceUpdate(
        chains: [chain(id: 'new', sources: [1, 2])],
        updatedProfileId: 1,
        currentProfileId: 12345,
        materialize: (chain) async {
          materialized = true;
          return chain;
        },
        save: (next) async => saved = next,
      );
      expect(materialized, isFalse);
      expect(report.pending, ['链new']);
      expect(saved!.single.needsRebuild, isTrue);
    });
  });
}

class _MemoryStore implements ChainKeyValueStore {
  _MemoryStore(this.values);

  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}
