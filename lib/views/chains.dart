import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The country a proxy belongs to: the name signal first (flag emoji,
/// country names), then the bundled offline GeoIP database for
/// IP-literal servers (stage 4).
String? chainCountryOf(Map<String, dynamic> proxy, {GeoIpCountryDb? geoIp}) {
  return countryCodeForProxy(proxy, geoIp: geoIp);
}

String _poolKindLabel(ChainPoolKind kind) {
  return switch (kind) {
    ChainPoolKind.profileAll => '订阅全部节点',
    ChainPoolKind.profileGroup => '订阅内分组',
    ChainPoolKind.manual => '手动勾选节点',
    ChainPoolKind.country => '按国家筛选',
  };
}

String _hopSummary(ChainHop hop, List<Profile> profiles) {
  final profile = profiles.getProfile(hop.profileId);
  final source = profile?.realLabel ?? '订阅已删除';
  return switch (hop.kind) {
    ChainPoolKind.profileAll => '$source · 全部节点',
    ChainPoolKind.profileGroup => '$source · 分组「${hop.groupName}」',
    ChainPoolKind.manual => '$source · 已选 ${hop.nodeNames.length} 个节点',
    ChainPoolKind.country => '$source · 国家 ${hop.countryCode}',
  };
}

/// The chain management page: every saved chain with its hops, the node
/// each hop currently exits through, and the actions to edit, generate,
/// enable and speed-test it. Enabling a chain materializes it as a
/// generated file profile (see REPORT_FOR_MUSE.md, stage 3) and makes
/// it the current profile.
class ChainsView extends ConsumerStatefulWidget {
  const ChainsView({super.key});

  @override
  ConsumerState<ChainsView> createState() => _ChainsViewState();
}

class _ChainsViewState extends ConsumerState<ChainsView> {
  final _repository = ChainRepository();
  List<ChainDefinition> _chains = const [];
  final Map<String, String> _testResults = {};
  bool _loaded = false;
  GeoIpCountryDb? _geoDb;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(
      loadGeoIpCountryDb().then((db) {
        if (mounted) setState(() => _geoDb = db);
      }),
    );
  }

  Future<void> _load() async {
    final chains = await _repository.load();
    if (!mounted) return;
    setState(() {
      _chains = chains;
      _loaded = true;
    });
  }

  Future<void> _save(List<ChainDefinition> chains) async {
    setState(() => _chains = chains);
    await _repository.save(chains);
  }

  Future<void> _replaceChain(ChainDefinition updated) async {
    await _save([
      for (final chain in _chains)
        if (chain.id == updated.id) updated else chain,
    ]);
  }

  List<Profile> _sourceProfiles(List<Profile> profiles) {
    final generatedIds = {
      for (final chain in _chains)
        if (chain.generatedProfileId != null) chain.generatedProfileId!,
    };
    return [
      for (final profile in profiles)
        if (profile.type != ProfileType.custom &&
            !generatedIds.contains(profile.id))
          profile,
    ];
  }

  Future<void> _addChain() async {
    final sources = _sourceProfiles(ref.read(profilesProvider));
    if (sources.length < 1) {
      dialogs.showBanner('还没有可用的订阅，先导入一个订阅再建链。', level: BannerLevel.warning);
      return;
    }
    final first = sources.first.id;
    final chain = ChainDefinition(
      id: snowflake.id.toString(),
      name: '我的链 ${_chains.length + 1}',
      hops: [
        ChainHop(profileId: first, kind: ChainPoolKind.profileAll),
        ChainHop(profileId: first, kind: ChainPoolKind.profileAll),
      ],
    );
    await _save([..._chains, chain]);
  }

  Future<void> _deleteChain(ChainDefinition chain) async {
    await _save([
      for (final item in _chains)
        if (item.id != chain.id) item,
    ]);
    final profileId = chain.generatedProfileId;
    if (profileId != null &&
        ref.read(profilesProvider).getProfile(profileId) != null) {
      await ref.read(profilesActionProvider.notifier).deleteProfile(profileId);
    }
  }

  /// Generates (or regenerates) the chain's profile from the current
  /// source subscriptions. Selections on the generated profile are
  /// reconciled by endpoint identity, as with a subscription update.
  Future<Profile> _materialize(ChainDefinition chain) async {
    final core = ref.read(coreHandlerProvider);
    final pools = <List<Map<String, dynamic>>>[];
    for (final hop in chain.hops) {
      final Map<String, dynamic> config;
      try {
        config = await core.readConfig(hop.profileId);
      } catch (_) {
        throw MessageException('读取来源订阅失败（订阅 ${hop.profileId}），链未生成。');
      }
      pools.add(
        resolveChainHopPool(
          config,
          hop,
          countryOf: (proxy) => chainCountryOf(proxy, geoIp: _geoDb),
        ),
      );
    }
    final result = buildChainConfig(hopPools: pools);
    final yaml = await encodeYamlTask(result.config);
    var profile = ref.read(profilesProvider).getProfile(chain.generatedProfileId);
    Map<String, dynamic>? oldConfig;
    if (profile != null && profile.selectedMap.isNotEmpty) {
      try {
        oldConfig = await core.readConfig(profile.id);
      } catch (_) {
        oldConfig = null;
      }
    }
    profile ??= Profile.normal(label: '链式 · ${chain.name}');
    final saved = await profile.saveFile(
      utf8.encode(yaml),
      validate: (path, _) => core.validateConfig(path),
    );
    ref.read(profilesProvider.notifier).put(saved);
    if (saved.id != chain.generatedProfileId) {
      await _replaceChain(chain.copyWith(generatedProfileId: saved.id));
    }
    if (oldConfig != null) {
      await ref
          .read(profilesActionProvider.notifier)
          .reconcileProfileSelections(saved.id, oldConfig: oldConfig, notify: true);
    }
    if (result.warnings.isNotEmpty) {
      dialogs.showBanner(
        '生成链时有 ${result.warnings.length} 条提示：${result.warnings.join('；')}',
        level: BannerLevel.warning,
      );
    }
    return saved;
  }

  Future<void> _runGuarded(Future<void> Function() task) async {
    try {
      await globalState.loadingRun(task, tag: LoadingTag.profiles, title: '链式代理');
    } catch (error) {
      dialogs.showBanner(error.toString(), level: BannerLevel.error);
    }
  }

  Future<void> _enableChain(ChainDefinition chain) async {
    await _runGuarded(() async {
      final saved = await _materialize(chain);
      ref.read(currentProfileIdProvider.notifier).value = saved.id;
      ref.read(setupActionProvider.notifier).applyProfileDebounce(force: true);
      dialogs.showBanner('链「${chain.name}」已启用，出口组为 $chainOutGroupName。');
    });
  }

  Future<void> _regenerate(ChainDefinition chain) async {
    await _runGuarded(() async {
      await _materialize(chain);
      if (chain.generatedProfileId == ref.read(currentProfileIdProvider)) {
        ref.read(setupActionProvider.notifier).applyProfileDebounce(force: true);
      }
      dialogs.showBanner('链「${chain.name}」已按最新订阅重新生成。');
    });
  }

  Future<void> _testChain(ChainDefinition chain) async {
    if (chain.generatedProfileId != ref.read(currentProfileIdProvider)) {
      dialogs.showBanner('先启用这条链，再测整链速度。', level: BannerLevel.warning);
      return;
    }
    setState(() => _testResults[chain.id] = '测速中…');
    try {
      final delay = await ref
          .read(coreHandlerProvider)
          .testDelay(
            TestDelayParams(
              proxyName: chainOutGroupName,
              testUrl: chainTestUrl,
              timeout: ref.read(appSettingProvider).delayTestTimeout,
            ),
          );
      var label = delay.value == null
          ? '整链延迟：超时'
          : '整链延迟：${delay.value} ms';
      if (!mounted) return;
      setState(() => _testResults[chain.id] = '$label · 吞吐测速中…');
      try {
        final ThroughputResult? result = await measureDownloadThroughput(
          url: throughputTestUrl(),
          proxyPort: ref.read(patchClashConfigProvider).mixedPort,
        );
        label = result == null
            ? '$label · 吞吐：无数据'
            : '$label · 吞吐：${result.label}';
      } catch (_) {
        label = '$label · 吞吐测速失败';
      }
      if (!mounted) return;
      setState(() => _testResults[chain.id] = label);
    } catch (error) {
      if (!mounted) return;
      setState(() => _testResults[chain.id] = '整链测速失败：$error');
    }
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 16, 4),
      child: Text(text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);
    final groups = ref.watch(groupsProvider);
    final currentProfile = ref.watch(currentProfileProvider);
    final groupNow = {for (final group in groups) group.name: group.now ?? ''};
    final selectedMap = currentProfile?.selectedMap ?? const <String, String>{};
    return Scaffold(
      title: '链式代理',
      body: ListView(
        children: [
          ListItem(
            title: const Text('新建链'),
            subtitle: const Text('2–5 跳，每跳自动选最佳节点，也可手动锁定'),
            onTap: _addChain,
          ),
          if (_loaded && _chains.isEmpty)
            const ListItem(title: Text('还没有链，点上方新建')),
          for (final chain in _chains) ...[
            _sectionTitle(
              '链「${chain.name}」· ${chain.hops.length} 跳'
              '${chain.generatedProfileId == currentProfileId ? ' · 使用中' : ''}',
            ),
            for (var i = 0; i < chain.hops.length; i++)
              ListItem(
                title: Text('第 ${i + 1} 跳：${_hopSummary(chain.hops[i], profiles)}'),
                subtitle: chain.generatedProfileId == currentProfileId
                    ? Text(
                        '当前节点：${resolveChainHopCurrent(hopIndex: i + 1, isLast: i == chain.hops.length - 1, groupNow: groupNow, selectedMap: selectedMap).takeFirstValid(['未连接或未上报'])}',
                      )
                    : null,
              ),
            ListItem.open(
              title: const Text('编辑这条链'),
              builder: (context) => ChainEditorView(
                chain: chain,
                sourceProfiles: _sourceProfiles(profiles),
                onChanged: _replaceChain,
                geoIp: _geoDb,
              ),
            ),
            ListItem(
              title: const Text('启用这条链'),
              subtitle: const Text('生成链配置并切换为当前订阅'),
              onTap: () => _enableChain(chain),
            ),
            if (chain.generatedProfileId != null)
              ListItem(
                title: const Text('重新生成'),
                subtitle: const Text('来源订阅更新后，按最新节点重建这条链'),
                onTap: () => _regenerate(chain),
              ),
            ListItem(
              title: const Text('整链测速'),
              subtitle: Text(_testResults[chain.id] ?? '测整条链的端到端延迟'),
              onTap: () => _testChain(chain),
            ),
            ListItem(
              title: const Text('删除这条链'),
              onTap: () => _deleteChain(chain),
            ),
          ],
        ],
      ),
    );
  }
}

/// The chain editor: name and per-hop pool settings. Every change is
/// saved immediately, like the other settings pages.
class ChainEditorView extends ConsumerStatefulWidget {
  const ChainEditorView({
    super.key,
    required this.chain,
    required this.sourceProfiles,
    required this.onChanged,
    this.geoIp,
  });

  final ChainDefinition chain;
  final List<Profile> sourceProfiles;
  final ValueChanged<ChainDefinition> onChanged;
  final GeoIpCountryDb? geoIp;

  @override
  ConsumerState<ChainEditorView> createState() => _ChainEditorViewState();
}

class _ChainEditorViewState extends ConsumerState<ChainEditorView> {
  late ChainDefinition _draft;
  final Map<int, Map<String, dynamic>> _configs = {};

  @override
  void initState() {
    super.initState();
    _draft = widget.chain;
    for (final hop in _draft.hops) {
      unawaited(_ensureConfig(hop.profileId));
    }
  }

  Future<void> _ensureConfig(int profileId) async {
    if (_configs.containsKey(profileId)) return;
    Map<String, dynamic> config;
    try {
      config = await ref.read(coreHandlerProvider).readConfig(profileId);
    } catch (_) {
      config = const {};
    }
    if (!mounted) return;
    setState(() => _configs[profileId] = config);
  }

  void _update(ChainDefinition draft) {
    setState(() => _draft = draft);
    widget.onChanged(draft);
  }

  void _updateHop(int index, ChainHop hop) {
    final hops = [..._draft.hops];
    hops[index] = hop;
    _update(_draft.copyWith(hops: hops));
    unawaited(_ensureConfig(hop.profileId));
  }

  List<String> _groupNames(int profileId) {
    final groups = _configs[profileId]?['proxy-groups'];
    if (groups is! List) return const [];
    return [
      for (final group in groups)
        if (group is Map &&
            group['name'] != null &&
            (group['use'] is! List || (group['use'] as List).isEmpty))
          group['name'].toString(),
    ];
  }

  List<String> _nodeNames(int profileId) {
    final config = _configs[profileId];
    if (config == null) return const [];
    return [
      for (final proxy in chainConfigProxies(config))
        if (proxy['name'] != null) proxy['name'].toString(),
    ];
  }

  List<String> _countryCodes(int profileId) {
    final config = _configs[profileId];
    if (config == null) return const [];
    final codes = <String>{
      for (final proxy in chainConfigProxies(config))
        if (chainCountryOf(proxy, geoIp: widget.geoIp) case final code?) code,
    };
    return codes.toList()..sort();
  }

  Map<String, String> _nodeCountries(int profileId) {
    final config = _configs[profileId];
    if (config == null) return const {};
    final result = <String, String>{};
    for (final proxy in chainConfigProxies(config)) {
      final name = proxy['name']?.toString();
      final code = chainCountryOf(proxy, geoIp: widget.geoIp);
      if (name != null && code != null) {
        result[name] = countryLabel(code);
      }
    }
    return result;
  }

  Widget _hopEditor(int index, ChainHop hop) {
    final profiles = widget.sourceProfiles;
    if (profiles.isEmpty) {
      return const ListItem(title: Text('没有可用的来源订阅'));
    }
    final profile = profiles.getProfile(hop.profileId) ?? profiles.first;
    final groups = _groupNames(profile.id);
    final countries = _countryCodes(profile.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 16, 4),
          child: Text('第 ${index + 1} 跳'),
        ),
        ListItem<int>.options(
          title: const Text('来源订阅'),
          options: [for (final item in profiles) item.id],
          value: profile.id,
          textBuilder: (id) =>
              profiles.getProfile(id)?.realLabel ?? id.toString(),
          onChanged: (id) {
            _updateHop(
              index,
              ChainHop(profileId: id, kind: hop.kind),
            );
          },
        ),
        ListItem<ChainPoolKind>.options(
          title: const Text('候选池'),
          options: ChainPoolKind.values,
          value: hop.kind,
          textBuilder: _poolKindLabel,
          onChanged: (kind) {
            _updateHop(
              index,
              ChainHop(
                profileId: profile.id,
                kind: kind,
                groupName: groups.firstOrNull ?? '',
                countryCode: countries.firstOrNull ?? '',
              ),
            );
          },
        ),
        if (hop.kind == ChainPoolKind.profileGroup)
          ListItem<String>.options(
            title: const Text('分组'),
            options: groups.isEmpty ? const [''] : groups,
            value: groups.contains(hop.groupName)
                ? hop.groupName
                : (groups.firstOrNull ?? ''),
            textBuilder: (name) => name.isEmpty ? '无可用分组' : name,
            onChanged: (name) {
              _updateHop(
                index,
                ChainHop(
                  profileId: profile.id,
                  kind: hop.kind,
                  groupName: name,
                  nodeNames: hop.nodeNames,
                  countryCode: hop.countryCode,
                ),
              );
            },
          ),
        if (hop.kind == ChainPoolKind.manual)
          ListItem.open(
            title: Text('勾选节点（已选 ${hop.nodeNames.length} 个）'),
            builder: (context) => _NodePickerView(
              nodeNames: _nodeNames(profile.id),
              selected: hop.nodeNames,
              nodeCountries: _nodeCountries(profile.id),
            ),
            onChanged: (result) {
              if (result is! List) return;
              _updateHop(
                index,
                ChainHop(
                  profileId: profile.id,
                  kind: hop.kind,
                  nodeNames: result.map((item) => item.toString()).toList(),
                ),
              );
            },
          ),
        if (hop.kind == ChainPoolKind.country)
          ListItem<String>.options(
            title: const Text('国家（节点名 + 离线 GeoIP 识别）'),
            options: countries.isEmpty ? const [''] : countries,
            value: countries.contains(hop.countryCode)
                ? hop.countryCode
                : (countries.firstOrNull ?? ''),
            textBuilder: (code) =>
                code.isEmpty ? '未识别到国家' : countryLabel(code),
            onChanged: (code) {
              _updateHop(
                index,
                ChainHop(
                  profileId: profile.id,
                  kind: hop.kind,
                  countryCode: code,
                ),
              );
            },
          ),
        if (_draft.hops.length > 2)
          ListItem(
            title: const Text('删除这一跳'),
            onTap: () {
              final hops = [..._draft.hops]..removeAt(index);
              _update(_draft.copyWith(hops: hops));
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '编辑链',
      body: ListView(
        children: [
          ListItem.input(
            title: const Text('链名称'),
            dialogTitle: '链名称',
            value: _draft.name,
            onChanged: (value) {
              final name = value?.trim() ?? '';
              if (name.isNotEmpty) {
                _update(_draft.copyWith(name: name));
              }
            },
          ),
          for (var i = 0; i < _draft.hops.length; i++) _hopEditor(i, _draft.hops[i]),
          if (_draft.hops.length < 5)
            ListItem(
              title: const Text('增加一跳'),
              onTap: () {
                final profiles = widget.sourceProfiles;
                if (profiles.isEmpty) return;
                _update(
                  _draft.copyWith(
                    hops: [
                      ..._draft.hops,
                      ChainHop(
                        profileId: profiles.first.id,
                        kind: ChainPoolKind.profileAll,
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Multi-select page for the manual pool kind. Pops with the picked
/// node names in list order.
class _NodePickerView extends StatefulWidget {
  const _NodePickerView({
    required this.nodeNames,
    required this.selected,
    this.nodeCountries = const {},
  });

  final List<String> nodeNames;
  final List<String> selected;
  final Map<String, String> nodeCountries;

  @override
  State<_NodePickerView> createState() => _NodePickerViewState();
}

class _NodePickerViewState extends State<_NodePickerView> {
  late final Set<String> _picked = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '勾选节点',
      body: ListView(
        children: [
          ListItem(
            title: const Text('完成'),
            subtitle: Text('已选 ${_picked.length} 个'),
            onTap: () {
              Navigator.of(context).pop([
                for (final name in widget.nodeNames)
                  if (_picked.contains(name)) name,
              ]);
            },
          ),
          for (final name in widget.nodeNames)
            ListItem(
              title: Text(name),
              trailing: Text(
                _picked.contains(name)
                    ? '已选'
                    : (widget.nodeCountries[name] ?? ''),
              ),
              onTap: () {
                setState(() {
                  if (!_picked.add(name)) {
                    _picked.remove(name);
                }
                });
              },
            ),
        ],
      ),
    );
  }
}
