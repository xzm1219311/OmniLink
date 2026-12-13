import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'profile.dart';

/// LinkChain stage 3: true multi-hop chains built only from mihomo-native
/// pieces. A chain is a list of hops; each hop is a candidate pool resolved
/// from some profile's nodes. [buildChainConfig] turns the resolved pools
/// into a standalone config: hop 1 nodes dial directly, every later hop is
/// cloned with a `dialer-proxy` pointing at the previous hop's select
/// wrapper group, and the last hop's clones form the CHAIN-OUT group.
/// Every hop wrapper is a `select` group whose first member is an
/// `自动选择` url-test subgroup, so automatic best-node selection is the
/// default and a manual pick always takes effect immediately.

/// The exit group a generated chain config routes everything to.
const chainOutGroupName = 'CHAIN-OUT';

/// The url-test subgroup holding the last hop's clones.
const chainAutoGroupName = 'CHAIN-AUTO';

/// The health-check URL every generated url-test group uses.
const chainTestUrl = 'https://www.gstatic.com/generate_204';

/// Suffix marking a proxy definition as a chain clone of the node whose
/// name it carries.
const chainCloneSuffix = ' ⟵链';

/// The select wrapper group of hop [hopIndex] (1-based).
String chainHopGroupName(int hopIndex) => 'HOP$hopIndex';

/// The url-test subgroup of hop [hopIndex] (1-based).
String chainHopAutoGroupName(int hopIndex) => 'HOP$hopIndex-AUTO';

/// Anti-flap health-check pacing of hop [hopIndex] (1-based): later hops
/// check less often and tolerate more drift, so a relay change does not
/// cascade through the whole chain at once.
({int interval, int tolerance}) chainHopTestParams(int hopIndex) {
  return switch (hopIndex) {
    1 => (interval: 180, tolerance: 100),
    2 => (interval: 300, tolerance: 200),
    _ => (interval: 600, tolerance: 300),
  };
}

/// Why a chain config cannot be generated. The message is user-facing.
class ChainBuildException implements Exception {
  ChainBuildException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where one hop's candidate pool comes from.
enum ChainPoolKind { profileAll, profileGroup, manual, country }

/// One hop of a chain: a candidate pool inside one source profile.
class ChainHop {
  const ChainHop({
    required this.profileId,
    required this.kind,
    this.groupName = '',
    this.nodeNames = const [],
    this.countryCode = '',
  });

  factory ChainHop.fromJson(Map<String, dynamic> json) {
    return ChainHop(
      profileId: (json['profileId'] as num?)?.toInt() ?? 0,
      kind: ChainPoolKind.values.asNameMap()[json['kind']] ??
          ChainPoolKind.profileAll,
      groupName: json['groupName']?.toString() ?? '',
      nodeNames: [
        for (final name in json['nodeNames'] as List? ?? const [])
          name.toString(),
      ],
      countryCode: json['countryCode']?.toString() ?? '',
    );
  }

  /// The profile whose nodes the pool is drawn from.
  final int profileId;

  final ChainPoolKind kind;

  /// The source group name for [ChainPoolKind.profileGroup].
  final String groupName;

  /// The picked node names for [ChainPoolKind.manual], in pick order.
  final List<String> nodeNames;

  /// The ISO country code for [ChainPoolKind.country].
  final String countryCode;

  Map<String, dynamic> toJson() {
    return {
      'profileId': profileId,
      'kind': kind.name,
      'groupName': groupName,
      'nodeNames': nodeNames,
      'countryCode': countryCode,
    };
  }
}

/// A saved chain: a name and 2–5 hops, plus the profile the generator
/// materialized for it once enabled.
class ChainDefinition {
  const ChainDefinition({
    required this.id,
    required this.name,
    required this.hops,
    this.generatedProfileId,
    this.needsRebuild = false,
  });

  factory ChainDefinition.fromJson(Map<String, dynamic> json) {
    return ChainDefinition(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      hops: [
        for (final hop in json['hops'] as List? ?? const [])
          if (hop is Map)
            ChainHop.fromJson(Map<String, dynamic>.from(hop)),
      ],
      generatedProfileId: (json['generatedProfileId'] as num?)?.toInt(),
      needsRebuild: json['needsRebuild'] == true,
    );
  }

  final String id;
  final String name;
  final List<ChainHop> hops;
  final int? generatedProfileId;

  /// A source subscription changed (or an automatic rebuild failed) since
  /// the generated profile was last built. The stale generated profile
  /// keeps working; the chain is regenerated on next enable.
  final bool needsRebuild;

  bool usesProfile(int profileId) =>
      hops.any((hop) => hop.profileId == profileId);

  ChainDefinition copyWith({
    String? name,
    List<ChainHop>? hops,
    int? generatedProfileId,
    bool clearGeneratedProfileId = false,
    bool? needsRebuild,
  }) {
    return ChainDefinition(
      id: id,
      name: name ?? this.name,
      hops: hops ?? this.hops,
      generatedProfileId: clearGeneratedProfileId
          ? null
          : generatedProfileId ?? this.generatedProfileId,
      needsRebuild: needsRebuild ?? this.needsRebuild,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'hops': [for (final hop in hops) hop.toJson()],
      'generatedProfileId': generatedProfileId,
      'needsRebuild': needsRebuild,
    };
  }
}

/// Minimal key-value backend [ChainRepository] persists through, so the
/// repository can be tested without platform channels.
abstract interface class ChainKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class SharedPreferencesChainKeyValueStore implements ChainKeyValueStore {
  @override
  Future<String?> read(String key) async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(key, value);
  }
}

/// Persists the user's chain definitions as one JSON document.
class ChainRepository {
  ChainRepository([ChainKeyValueStore? store])
      : _store = store ?? SharedPreferencesChainKeyValueStore();

  static const storageKey = 'linkchain.chains.v1';

  final ChainKeyValueStore _store;

  Future<List<ChainDefinition>> load() async {
    final raw = await _store.read(storageKey);
    if (raw == null || raw.isEmpty) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (item is Map) ChainDefinition.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<void> save(List<ChainDefinition> chains) async {
    await _store.write(
      storageKey,
      jsonEncode([for (final chain in chains) chain.toJson()]),
    );
  }
}

/// The leaf proxy definitions of a profile [config], as mutable maps.
List<Map<String, dynamic>> chainConfigProxies(Map<String, dynamic> config) {
  final proxies = config['proxies'];
  if (proxies is! List) return const [];
  return [
    for (final proxy in proxies)
      if (proxy is Map) Map<String, dynamic>.from(proxy),
  ];
}

/// Resolves one hop's candidate pool out of a source profile [config].
/// [countryOf] maps a proxy definition to its ISO country code for
/// [ChainPoolKind.country] pools; without it such pools resolve empty.
/// A group fed by a proxy provider cannot be enumerated from the config
/// and resolves empty as well.
List<Map<String, dynamic>> resolveChainHopPool(
  Map<String, dynamic> config,
  ChainHop hop, {
  String? Function(Map<String, dynamic> proxy)? countryOf,
}) {
  final proxies = chainConfigProxies(config);
  switch (hop.kind) {
    case ChainPoolKind.profileAll:
      return proxies;
    case ChainPoolKind.profileGroup:
      final groups = config['proxy-groups'];
      if (groups is! List) return const [];
      for (final group in groups) {
        if (group is! Map || group['name']?.toString() != hop.groupName) {
          continue;
        }
        final use = group['use'];
        if (use is List && use.isNotEmpty) return const [];
        final members = group['proxies'];
        if (members is! List) return const [];
        final byName = {for (final proxy in proxies) proxy['name']?.toString(): proxy};
        return [
          for (final member in members)
            if (byName[member?.toString()] case final proxy?) proxy,
        ];
      }
      return const [];
    case ChainPoolKind.manual:
      final byName = {for (final proxy in proxies) proxy['name']?.toString(): proxy};
      return [
        for (final name in hop.nodeNames)
          if (byName[name] case final proxy?) proxy,
      ];
    case ChainPoolKind.country:
      if (countryOf == null || hop.countryCode.isEmpty) return const [];
      return [
        for (final proxy in proxies)
          if (countryOf(proxy) == hop.countryCode) proxy,
      ];
  }
}

/// The outcome of [buildChainConfig]: the generated config document, the
/// warnings collected while generating (every skipped node is named),
/// and the final member names of each hop in hop order.
typedef ChainBuildResult = ({
  Map<String, dynamic> config,
  List<String> warnings,
  List<List<String>> hopMemberNames,
});

/// Generates the mihomo config for one chain from its resolved per-hop
/// pools. Throws [ChainBuildException] when no usable chain exists;
/// individual unusable nodes are skipped with a warning instead, so one
/// bad node never fails the whole generation.
ChainBuildResult buildChainConfig({
  required List<List<Map<String, dynamic>>> hopPools,
}) {
  final hopCount = hopPools.length;
  if (hopCount < 2 || hopCount > 5) {
    throw ChainBuildException('链的跳数必须在 2–5 跳之间，当前 $hopCount 跳。');
  }
  final reservedNames = <String>{
    'GLOBAL',
    chainOutGroupName,
    chainAutoGroupName,
    for (var i = 1; i < hopCount; i++) ...[
      chainHopGroupName(i),
      chainHopAutoGroupName(i),
    ],
  };
  final usedNames = {...reservedNames};
  final seenEndpoints = <String, ({int hop, String name})>{};
  final warnings = <String>[];
  final proxies = <Map<String, dynamic>>[];
  final groups = <Map<String, dynamic>>[];
  final hopMemberNames = <List<String>>[];
  String? previousWrapper;
  for (var hopIndex = 1; hopIndex <= hopCount; hopIndex++) {
    final pool = hopPools[hopIndex - 1];
    if (pool.isEmpty) {
      throw ChainBuildException('第 $hopIndex 跳没有可用节点，无法生成链。');
    }
    final members = <String>[];
    for (final definition in pool) {
      final sourceName = definition['name']?.toString() ?? '';
      if (sourceName.isEmpty) {
        warnings.add('第 $hopIndex 跳跳过一个没有名称的节点。');
        continue;
      }
      final identity = proxyEndpointIdentity(definition);
      final seen = identity == null ? null : seenEndpoints[identity];
      if (seen != null) {
        warnings.add(
          '节点「$sourceName」与第 ${seen.hop} 跳的「${seen.name}」是同一端点，'
          '已从第 $hopIndex 跳跳过（同一节点不能在一条链中出现两次）。',
        );
        continue;
      }
      var name = hopIndex == 1 ? sourceName : '$sourceName$chainCloneSuffix';
      if (usedNames.contains(name)) {
        var suffix = 2;
        while (usedNames.contains('$name ($suffix)')) {
          suffix++;
        }
        final renamed = '$name ($suffix)';
        warnings.add('节点名「$name」已被占用，改名为「$renamed」。');
        name = renamed;
      }
      final clone = Map<String, dynamic>.from(definition);
      clone['name'] = name;
      if (hopIndex == 1) {
        if (clone.remove('dialer-proxy') != null) {
          warnings.add('节点「$sourceName」原有的 dialer-proxy 已移除：第 1 跳直连拨出。');
        }
      } else {
        if (clone.containsKey('dialer-proxy')) {
          warnings.add('节点「$sourceName」原有的 dialer-proxy 已被链的上一跳覆盖。');
        }
        clone['dialer-proxy'] = previousWrapper;
      }
      usedNames.add(name);
      if (identity != null) {
        seenEndpoints[identity] = (hop: hopIndex, name: name);
      }
      proxies.add(clone);
      members.add(name);
    }
    if (members.isEmpty) {
      throw ChainBuildException('第 $hopIndex 跳的候选节点全部被跳过，无法生成链。');
    }
    hopMemberNames.add(members);
    final params = chainHopTestParams(hopIndex);
    final isLast = hopIndex == hopCount;
    final autoName = isLast ? chainAutoGroupName : chainHopAutoGroupName(hopIndex);
    groups.add({
      'name': autoName,
      'type': 'url-test',
      'proxies': members,
      'url': chainTestUrl,
      'interval': params.interval,
      'tolerance': params.tolerance,
    });
    groups.add({
      'name': isLast ? chainOutGroupName : chainHopGroupName(hopIndex),
      'type': 'select',
      'proxies': [autoName, ...members],
    });
    previousWrapper = chainHopGroupName(hopIndex);
  }
  // Global mode routes through GLOBAL, which the core otherwise
  // auto-creates with DIRECT first: an unpicked GLOBAL would bypass
  // the chain entirely. Pin it to the chain exit.
  groups.add({
    'name': 'GLOBAL',
    'type': 'select',
    'proxies': [chainOutGroupName, 'DIRECT'],
  });
  return (
    config: {
      'proxies': proxies,
      'proxy-groups': groups,
      'rules': ['MATCH,$chainOutGroupName'],
    },
    warnings: warnings,
    hopMemberNames: hopMemberNames,
  );
}

/// The node hop [hopIndex] (1-based) of a generated chain currently exits
/// through, resolved from the core-reported group states ([groupNow]) and
/// the persisted picks ([selectedMap]). A wrapper left on its first
/// member (the url-test subgroup) resolves to that subgroup's current
/// node. Empty when the core has not reported the group yet.
String resolveChainHopCurrent({
  required int hopIndex,
  required bool isLast,
  required Map<String, String> groupNow,
  required Map<String, String> selectedMap,
}) {
  final wrapper = isLast ? chainOutGroupName : chainHopGroupName(hopIndex);
  final auto = isLast ? chainAutoGroupName : chainHopAutoGroupName(hopIndex);
  final picked = selectedMap[wrapper] ?? '';
  final effective = picked.isNotEmpty ? picked : groupNow[wrapper] ?? '';
  if (effective == auto) {
    return groupNow[auto] ?? '';
  }
  return effective;
}

/// What a source-profile update means for one chain.
enum ChainRebuildAction {
  /// The chain is live (its generated profile is current): regenerate and
  /// hot-switch now.
  rebuildNow,

  /// The chain is not live: only flag it; it regenerates on next enable.
  markPending,

  /// The updated profile feeds no hop of this chain.
  none,
}

ChainRebuildAction chainRebuildAction({
  required ChainDefinition chain,
  required int updatedProfileId,
  required int? currentProfileId,
}) {
  if (!chain.usesProfile(updatedProfileId)) return ChainRebuildAction.none;
  if (chain.generatedProfileId != null &&
      chain.generatedProfileId == currentProfileId) {
    return ChainRebuildAction.rebuildNow;
  }
  return ChainRebuildAction.markPending;
}

/// The outcome of [rebuildChainsAfterSourceUpdate], by chain name.
typedef ChainRebuildReport = ({
  List<String> rebuilt,
  List<String> pending,
  List<({String chainName, String error})> failures,
});

/// Reacts to one source profile having been updated: live chains are
/// regenerated through [materialize] (which returns the chain as updated,
/// e.g. with its generated profile id), idle chains are flagged
/// [ChainDefinition.needsRebuild], and the composed list is persisted
/// through [save] once, only when something changed.
///
/// A failed regeneration never breaks the running chain: the old
/// generated profile is left untouched, the chain is flagged for rebuild
/// on next enable, and the failure is reported for the caller to surface
/// or log. [materialize] must therefore build and validate the new config
/// before replacing the old profile file.
Future<ChainRebuildReport> rebuildChainsAfterSourceUpdate({
  required List<ChainDefinition> chains,
  required int updatedProfileId,
  required int? currentProfileId,
  required Future<ChainDefinition> Function(ChainDefinition chain) materialize,
  required Future<void> Function(List<ChainDefinition> chains) save,
}) async {
  final rebuilt = <String>[];
  final pending = <String>[];
  final failures = <({String chainName, String error})>[];
  final next = <ChainDefinition>[];
  var changed = false;
  for (final chain in chains) {
    switch (chainRebuildAction(
      chain: chain,
      updatedProfileId: updatedProfileId,
      currentProfileId: currentProfileId,
    )) {
      case ChainRebuildAction.none:
        next.add(chain);
      case ChainRebuildAction.markPending:
        pending.add(chain.name);
        if (chain.needsRebuild) {
          next.add(chain);
        } else {
          changed = true;
          next.add(chain.copyWith(needsRebuild: true));
        }
      case ChainRebuildAction.rebuildNow:
        try {
          final updated = await materialize(chain);
          rebuilt.add(chain.name);
          changed = true;
          next.add(updated.copyWith(needsRebuild: false));
        } catch (error) {
          failures.add((chainName: chain.name, error: error.toString()));
          if (chain.needsRebuild) {
            next.add(chain);
          } else {
            changed = true;
            next.add(chain.copyWith(needsRebuild: true));
          }
        }
    }
  }
  if (changed) {
    await save(next);
  }
  return (rebuilt: rebuilt, pending: pending, failures: failures);
}
