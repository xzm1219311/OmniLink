part of '../action.dart';

@Riverpod(keepAlive: true)
class ProfilesAction extends _$ProfilesAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  /// The import accounting of the most recent share-link import, held
  /// until the import action has fully completed: a dialog shown from
  /// inside the import task itself would deadlock against the task's own
  /// loading UI, so callers surface it afterwards through
  /// [_surfaceUriImportSummary].
  UriImportSummary? _pendingShareLinkSummary;

  @override
  void build() {}

  void updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      final selectedMap = Map<String, String>.from(currentProfile.selectedMap)
        ..[groupName] = proxyName;
      ref
          .read(profilesProvider.notifier)
          .put(currentProfile.copyWith(selectedMap: selectedMap));
    }
  }

  /// An empty [proxyName] forgets the group's pick.
  void setSelection(int profileId, String groupName, String proxyName) {
    final profile = ref.read(profilesProvider).getProfile(profileId);
    if (profile == null ||
        (profile.selectedMap[groupName] ?? '') == proxyName) {
      return;
    }
    final selectedMap = Map<String, String>.from(profile.selectedMap);
    if (proxyName.isEmpty) {
      selectedMap.remove(groupName);
    } else {
      selectedMap[groupName] = proxyName;
    }
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(selectedMap: selectedMap));
  }

  Future<void> deleteProfile(int id) async {
    await ref.read(profilesProvider.notifier).del(id);
    await clearEffect(id);
    final currentProfileId = ref.read(currentProfileIdProvider);
    if (currentProfileId == id) {
      final profiles = ref.read(profilesProvider);
      if (profiles.isNotEmpty) {
        final updateId = profiles.first.id;
        ref.read(currentProfileIdProvider.notifier).value = updateId;
      } else {
        ref.read(currentProfileIdProvider.notifier).value = null;
        unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
      }
    }
  }

  Future<String?> validateConfigWithData(List<int> data) async {
    return _core.validateConfigWithData(data);
  }

  Future<void> autoUpdateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || !profile.autoUpdate) continue;
      // Plaintext-HTTP subscriptions are one-time imports; a URL profile
      // still pointing at one (stored before this rule existed) is never
      // fetched automatically again.
      if (isInsecureHttpUrl(profile.url)) continue;
      final isNotNeedUpdate = profile.lastUpdateDate
          ?.add(profile.autoUpdateDuration)
          .isBeforeNow;
      if (isNotNeedUpdate == false || profile.type != ProfileType.url) {
        continue;
      }
      try {
        await updateProfile(profile);
      } catch (e) {
        commonPrint.log(compactError(e), logLevel: LogLevel.warning);
      }
    }
  }

  void putProfile(Profile profile) {
    ref.read(profilesProvider.notifier).put(profile);
    if (ref.read(currentProfileIdProvider) != null) return;
    ref.read(currentProfileIdProvider.notifier).value = profile.id;
  }

  Future<List<Profile>> providerUsers(Profile profile) async {
    if (profile.type == ProfileType.custom) {
      return const [];
    }
    final users = await ref
        .read(clashProvidersActionProvider.notifier)
        .profilesReferencing(ProviderKind.proxy, profile.realLabel);
    return [
      for (final user in users)
        if (user.id != profile.id) user,
    ];
  }

  /// Where a profile's own group takes a name, the name stands for that group.
  Future<List<Profile>> proxyUsers(Set<String> names) async {
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    final users = <Profile>[];
    for (final profile in ref.read(profilesProvider)) {
      if (profile.type != ProfileType.custom) {
        continue;
      }
      final groups = await database.proxyGroupsDao.query(profile.id).get();
      final inUse = proxyNamesInUse(
        names.difference({for (final group in groups) group.name}),
        groups: groups,
        ruleTargets: ruleTargets[profile.id] ?? const {},
        dialerTargets: dialerTargets[profile.id] ?? const {},
        overrides: profile.overrides,
      );
      if (inUse.isNotEmpty) {
        users.add(profile);
      }
    }
    return users;
  }

  Future<Set<String>> groupsInUse(int profileId, Set<int> groupIds) async {
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final names = {
      for (final group in groups)
        if (groupIds.contains(group.id)) group.name,
    };
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    return proxyNamesInUse(
      names,
      groups: groups.where((group) => !groupIds.contains(group.id)),
      ruleTargets: ruleTargets[profileId] ?? const {},
      dialerTargets: dialerTargets[profileId] ?? const {},
      overrides:
          ref.read(profilesProvider).getProfile(profileId)?.overrides ??
          const ProfileOverrides(),
    );
  }

  Future<void> updateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || profile.type != ProfileType.url) continue;
      await updateProfile(profile, showLoading: true);
    }
  }

  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref.read(updatingKeysProvider.notifier).start(profile.updatingKey)
        : null;
    try {
      ref.read(profilesProvider.notifier).put(profile);
      // Only profiles carrying selections need the pre-update config
      // snapshot for reconciliation; skip the read otherwise.
      final oldConfig = profile.selectedMap.isEmpty
          ? null
          : await _configSnapshot(profile.id);
      final updated = await profile.update(
        validate: (path, key) => _core.validateProfile(path, key),
      );
      // The download can take minutes; edits and deletes made meanwhile win.
      final latest = ref.read(profilesProvider).getProfile(profile.id);
      if (latest == null) {
        await clearEffect(profile.id);
        return;
      }
      final newProfile = latest.copyWith(
        label: latest.label.takeFirstValid([updated.label]),
        subscriptionInfo: updated.subscriptionInfo,
        lastUpdateDate: updated.lastUpdateDate,
      );
      ref.read(profilesProvider.notifier).put(newProfile);
      await reconcileProfileSelections(
        profile.id,
        oldConfig: oldConfig,
        notify: showLoading,
      );
      if (profile.id == ref.read(currentProfileIdProvider)) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(silence: true);
      } else {
        final label = ref
            .read(profilesProvider.notifier)
            .labeled(newProfile)
            .realLabel;
        unawaited(
          ref.read(clashProvidersActionProvider.notifier).applyIfReferenced(
            ProviderKind.proxy,
            {label},
            force: true,
          ),
        );
      }
      await _rebuildChainsAfterUpdate(profile.id, notify: showLoading);
      _surfaceUriImportSummary(userInitiated: showLoading);
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(profile.updatingKey, operation);
      }
    }
  }

  /// Reads a profile's saved config for selection reconciliation. A
  /// profile whose file cannot be read simply skips reconciliation.
  Future<Map<String, dynamic>?> _configSnapshot(int profileId) async {
    try {
      return await _core.readConfig(profileId);
    } catch (_) {
      return null;
    }
  }

  /// Brings a refreshed profile's persisted group selections back in
  /// line with its new config: a renamed node keeps its selection by
  /// endpoint identity, a vanished one falls back to automatic
  /// selection. Returns the names of the groups whose pick was dropped;
  /// when [notify] is set, dropped picks also raise a one-time banner.
  Future<List<String>> reconcileProfileSelections(
    int profileId, {
    Map<String, dynamic>? oldConfig,
    bool notify = false,
  }) async {
    final profile = ref.read(profilesProvider).getProfile(profileId);
    if (profile == null || profile.selectedMap.isEmpty) return const [];
    final newConfig = await _configSnapshot(profileId);
    if (newConfig == null) return const [];
    final result = reconcileSelections(
      selectedMap: profile.selectedMap,
      oldConfig: oldConfig,
      newConfig: newConfig,
    );
    if (result.remapped.isEmpty && result.dropped.isEmpty) return const [];
    final latest = ref.read(profilesProvider).getProfile(profileId);
    if (latest == null) return const [];
    ref
        .read(profilesProvider.notifier)
        .put(latest.copyWith(selectedMap: result.selectedMap));
    if (notify && result.dropped.isNotEmpty) {
      dialogs.showBanner(
        '部分分组的所选节点已在订阅更新后失效，已切回自动选择。',
        level: BannerLevel.warning,
      );
    }
    return result.dropped;
  }

  /// Generates (or regenerates) a chain's profile from the current
  /// source subscriptions and returns the saved profile with the chain
  /// as updated. Manual hop locks survive through the same endpoint
  /// identity reconciliation a subscription update gets. The new config
  /// is built and validated before the old profile file is replaced, so
  /// a failure leaves the previous chain config running untouched.
  Future<({Profile profile, ChainDefinition chain})> materializeChain(
    ChainDefinition chain, {
    bool notifyWarnings = false,
  }) async {
    final geoDb = await loadGeoIpCountryDb();
    final pools = <List<Map<String, dynamic>>>[];
    for (final hop in chain.hops) {
      final Map<String, dynamic> config;
      try {
        config = await _core.readConfig(hop.profileId);
      } catch (_) {
        throw MessageException('读取来源订阅失败（订阅 ${hop.profileId}），链未生成。');
      }
      pools.add(
        resolveChainHopPool(
          config,
          hop,
          countryOf: (proxy) => countryCodeForProxy(proxy, geoIp: geoDb),
        ),
      );
    }
    final result = buildChainConfig(hopPools: pools);
    final yaml = await encodeYamlTask(result.config);
    var profile =
        ref.read(profilesProvider).getProfile(chain.generatedProfileId);
    final oldConfig = profile != null && profile.selectedMap.isNotEmpty
        ? await _configSnapshot(profile.id)
        : null;
    profile ??= Profile.normal(label: '链式 · ${chain.name}');
    final saved = await profile.saveFile(
      utf8.encode(yaml),
      validate: (path, _) => _core.validateConfig(path),
    );
    ref.read(profilesProvider.notifier).put(saved);
    if (oldConfig != null) {
      await reconcileProfileSelections(
        saved.id,
        oldConfig: oldConfig,
        notify: notifyWarnings,
      );
    }
    if (result.warnings.isNotEmpty) {
      final message =
          '生成链「${chain.name}」时有 ${result.warnings.length} 条提示：'
          '${result.warnings.join('；')}';
      if (notifyWarnings) {
        dialogs.showBanner(message, level: BannerLevel.warning);
      } else {
        commonPrint.log(message, logLevel: LogLevel.warning);
      }
    }
    return (
      profile: saved,
      chain: chain.copyWith(
        generatedProfileId: saved.id,
        needsRebuild: false,
      ),
    );
  }

  bool _chainRebuildRunning = false;
  final List<({int profileId, bool notify})> _chainRebuildQueue = [];

  /// After a source subscription update: the live chain (if any) is
  /// regenerated and hot-switched, idle chains are flagged for rebuild
  /// on next enable. Manual updates surface the outcome; the automatic
  /// sweep stays silent except in the log. A failed regeneration keeps
  /// the old chain running. Never throws into the update path.
  Future<void> _rebuildChainsAfterUpdate(
    int updatedProfileId, {
    required bool notify,
  }) async {
    _chainRebuildQueue.add((profileId: updatedProfileId, notify: notify));
    if (_chainRebuildRunning) return;
    _chainRebuildRunning = true;
    try {
      while (_chainRebuildQueue.isNotEmpty) {
        final job = _chainRebuildQueue.removeAt(0);
        try {
          await _rebuildChainsOnce(job.profileId, notify: job.notify);
        } catch (error) {
          commonPrint.log(
            'chain rebuild after profile ${job.profileId} update failed: '
            '${compactError(error)}',
            logLevel: LogLevel.warning,
          );
        }
      }
    } finally {
      _chainRebuildRunning = false;
    }
  }

  Future<void> _rebuildChainsOnce(
    int updatedProfileId, {
    required bool notify,
  }) async {
    final repository = ChainRepository();
    final chains = await repository.load();
    if (chains.isEmpty) return;
    final report = await rebuildChainsAfterSourceUpdate(
      chains: chains,
      updatedProfileId: updatedProfileId,
      currentProfileId: ref.read(currentProfileIdProvider),
      materialize: (chain) async =>
          (await materializeChain(chain, notifyWarnings: notify)).chain,
      save: repository.save,
    );
    if (report.rebuilt.isNotEmpty) {
      // The regenerated chain is the current profile by construction;
      // re-apply so the core picks the new nodes up without a restart.
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(force: true);
      commonPrint.log(
        'chain(s) rebuilt after subscription update: '
        '${report.rebuilt.join(', ')}',
      );
      if (notify) {
        dialogs.showBanner('链「${report.rebuilt.join('、')}」已按最新订阅自动重建。');
      }
    }
    for (final failure in report.failures) {
      commonPrint.log(
        'chain "${failure.chainName}" rebuild failed, old chain kept: '
        '${failure.error}',
        logLevel: LogLevel.warning,
      );
      if (notify) {
        dialogs.showBanner(
          '链「${failure.chainName}」自动重建失败，已保留旧链继续使用：${failure.error}',
          level: BannerLevel.error,
        );
      }
    }
  }

  Future<WarpState> warpState() => WarpRepository().load();

  /// The built-in WARP switch. First enable registers a free WARP device
  /// (keys generated locally, account kept in local storage only) and
  /// materializes it as a profile, which is what puts the WARP node
  /// into the chain pool as a selectable hop source. Disabling removes
  /// that profile but keeps the account, so re-enabling never
  /// re-registers; it refuses while a chain still references the node.
  /// Throws [MessageException] with a retryable, user-facing message.
  Future<WarpState> setWarpEnabled(bool enabled) async {
    final repository = WarpRepository();
    final state = await repository.load();
    if (!enabled) {
      final profileId = state.profileId;
      if (profileId != null) {
        final users = [
          for (final chain in await ChainRepository().load())
            if (chain.usesProfile(profileId)) chain.name,
        ];
        if (users.isNotEmpty) {
          throw MessageException(
            '链「${users.join('、')}」正在使用内置 WARP，先把这些链的跳改掉再关闭。',
          );
        }
        if (ref.read(profilesProvider).getProfile(profileId) != null) {
          await deleteProfile(profileId);
        }
      }
      final next = state.copyWith(enabled: false, clearProfileId: true);
      await repository.save(next);
      return next;
    }
    final WarpAccount account;
    final storedAccount = state.account;
    if (storedAccount == null || !storedAccount.isUsable) {
      try {
        account = await registerWarpAccount(
          transport: (url, headers, payload) => request.postJsonViaProxy(
            url.toString(),
            headers: headers,
            payload: payload,
          ),
        );
      } on WarpException catch (error) {
        throw MessageException(error.message);
      }
      // Persist the account before materializing: a later failure must
      // not strand a registered device and force a second registration.
      await repository.save(state.copyWith(account: account));
    } else {
      account = storedAccount;
    }
    final yaml = await encodeYamlTask(warpProfileConfig(account));
    final existing = ref.read(profilesProvider).getProfile(state.profileId);
    final profile = existing ?? Profile.normal(label: warpProfileLabel);
    final Profile saved;
    try {
      saved = await profile.saveFile(
        utf8.encode(yaml),
        validate: (path, _) => _core.validateConfig(path),
      );
    } catch (error) {
      throw MessageException('内置 WARP 配置未通过内核校验，可重试：${compactError(error)}');
    }
    ref.read(profilesProvider.notifier).put(saved);
    final next = WarpState(
      enabled: true,
      account: account,
      profileId: saved.id,
    );
    await repository.save(next);
    return next;
  }

  Future<void> addProfileFormFile() async {
    final platformFile = await globalState.safeRun(picker.pickerFile);
    if (platformFile == null) return;
    final bytes = await platformFile.readBytes();
    globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(currentPageLabelProvider.notifier).toProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => _withAgeSecretKey(
        Profile.normal(label: platformFile.name),
        (profile) => profile.saveFile(
          bytes,
          validate: (path, key) => _core.validateProfile(path, key),
        ),
      ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
      _surfaceUriImportSummary(userInitiated: true);
    }
  }

  int addCustomProfile(String label) {
    final profile = Profile.custom(label: label);
    putProfile(profile);
    return profile.id;
  }

  void touchProfile(int id) {
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.now()));
  }

  Future<CustomProfileImport> readCustomImport(
    int profileId,
    Uint8List bytes,
  ) async {
    final profiles = ref.read(profilesProvider);
    final (ruleProviders, proxies, groupNames) = await (
      database.clashProvidersDao.query().get(),
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names(except: profileId).get(),
    ).wait;
    final CustomImportApp app = (
      profileLabels: {
        for (final profile in profiles) ...[profile.label, profile.realLabel],
      },
      profileSources: {
        for (final profile in profiles)
          if (profile.type == ProfileType.url)
            (url: profile.url, ageSecretKey: profile.ageSecretKey):
                profile.realLabel,
      },
      ruleProviderLabels: {
        for (final provider in ruleProviders) provider.label,
      },
      ruleProviderSources: {
        for (final provider in ruleProviders)
          if (provider.isRemote)
            (url: provider.url, ageSecretKey: ''): provider.label,
      },
      proxies: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    try {
      return await compute(readCustomProfileImport, (bytes: bytes, app: app));
    } on CustomImportException catch (error) {
      final appLocalizations = currentAppLocalizations;
      throw MessageException(switch (error.issue) {
        CustomImportIssue.unreadable => appLocalizations.importConfigInvalid,
        CustomImportIssue.ruleType => appLocalizations.failedItem(
          error.item,
          appLocalizations.ruleTextInvalid,
        ),
        CustomImportIssue.entry => appLocalizations.failedItem(
          error.item,
          error.detail,
        ),
      });
    }
  }

  /// [config] replaces what [profileId] holds. The providers it adds are saved
  /// before the groups and rules naming them, and loaded afterwards; the
  /// future completes once they have loaded.
  Future<void> importCustomProfile(int profileId, CustomProfileImport config) {
    final profiles = ref.read(profilesProvider.notifier);
    final clashProviders = ref.read(clashProvidersProvider.notifier);
    final loads = <({String label, Future<void> Function() load})>[];
    for (final (:label, :url, :ageSecretKey, :content)
        in config.proxyProviders) {
      final profile = Profile.normal(
        label: label,
        url: url,
      ).copyWith(ageSecretKey: ageSecretKey);
      profiles.put(profile);
      loads.add((
        label: label,
        load: url.isNotEmpty
            ? () => updateProfile(profile, showLoading: true)
            : () async => profiles.put(
                await profile.saveFile(
                  utf8.encode(content),
                  validate: (path, key) => _core.validateProfile(path, key),
                ),
              ),
      ));
    }
    for (final (:label, :url, ageSecretKey: _, :content)
        in config.ruleProviders) {
      final provider = ClashProvider.create(label: label, url: url);
      clashProviders.put(provider);
      loads.add((
        label: label,
        load: url.isNotEmpty
            ? () => ref
                  .read(resourcesActionProvider.notifier)
                  .updateRuleProvider(provider)
            : () => ref
                  .read(clashProvidersActionProvider.notifier)
                  .putProvider(provider, content: utf8.encode(content)),
      ));
    }
    final customProxies = ref.read(customProxiesProvider.notifier);
    customProxies.putAll([
      for (final definition in config.proxies)
        CustomProxy.fromDefinition(definition),
    ]);
    final proxyIds = {
      for (final proxy in customProxies.value) proxy.name: proxy.id,
    };
    ref.read(proxyGroupsProvider(profileId).notifier).setAll([
      for (final group in config.proxyGroups) group.copyWith(id: snowflake.id),
    ]);
    ref.read(profileRulesProvider(profileId).notifier).setAll([
      for (final rule in config.rules) rule.copyWith(id: snowflake.id),
    ]);
    ref.read(proxyDialersProvider(profileId).notifier).setAll({
      for (final MapEntry(:key, :value) in config.dialers.entries)
        ?proxyIds[key]: value,
    });
    profiles.updateProfile(
      profileId,
      (profile) => profile.copyWith(overrides: config.overrides),
    );
    return globalState.batchRun(
      loads,
      (item) => item.load(),
      label: (item) => item.label,
      concurrency: maxConcurrentImports,
      tag: null,
    );
  }

  void _showProfiles() {
    if (globalState.navigatorKey.currentState?.canPop() ?? false) {
      globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(currentPageLabelProvider.notifier).value = PageLabel.profiles;
  }

  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    final text = link.trim();
    if (text.isEmpty) {
      return;
    }
    // A scanned code (or a paste) may carry a whole list instead of one
    // link: several share links, one per line, or the base64 form of
    // such a list. Those take the same import path as a batch of links
    // instead of being mistaken for one subscription URL.
    final lines = extractUriListLines(text);
    final decodedSingle =
        lines != null &&
        lines.length == 1 &&
        (lines.single.isShareLink || lines.single.isUrl) &&
        !text.isShareLink &&
        !text.isUrl;
    // A list with a stray unreadable line still imports through the
    // share-link path, which reports the line it skipped; only a list
    // mixing subscription URLs in has to be all-importable, since the
    // batch path would otherwise take the stray line for a URL.
    final isList =
        lines != null &&
        lines.any((line) => line.isShareLink) &&
        (decodedSingle ||
            (lines.length > 1 &&
                (!lines.any((line) => line.isUrl) ||
                    lines.every((line) => line.isShareLink || line.isUrl))));
    if (lines != null && isList) {
      if (!lines.any((line) => line.isUrl)) {
        _showProfiles();
        final profile = await globalState.loadingRun(
          tag: LoadingTag.profiles,
          () => _fromShareLinks(Profile.normal(label: label), lines),
          title: currentAppLocalizations.addProfile,
        );
        if (profile != null) {
          putProfile(profile);
          _surfaceUriImportSummary(userInitiated: true);
        }
      } else {
        await addProfilesFromLinks(lines);
      }
      return;
    }
    final single = decodedSingle ? lines!.single : text;
    _showProfiles();
    final insecureOnce = !single.isShareLink && isInsecureHttpUrl(single);
    if (insecureOnce && !await _confirmInsecureHttpImport()) {
      return;
    }
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => single.isShareLink
          ? _fromShareLinks(Profile.normal(label: label), [single])
          : _withAgeSecretKey(
              Profile.normal(
                label: label,
                url: single,
              ).copyWith(ageSecretKey: ageSecretKey),
              insecureOnce ? _downloadOnce : _download,
            ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
      _surfaceUriImportSummary(userInitiated: true);
    }
  }

  /// Ids are taken up front so the list keeps the order of [links]; the share
  /// links among them make up one profile, in the place of the first.
  Future<void> addProfilesFromLinks(List<String> links) async {
    _showProfiles();
    final shareLinks = [
      for (final link in links)
        if (link.isShareLink) link,
    ];
    // One warning covers every plaintext-HTTP link in the batch; when it
    // is declined those links are skipped and the rest still import.
    final hasInsecure = links.any(
      (link) => !link.isShareLink && isInsecureHttpUrl(link),
    );
    final importInsecureOnce =
        !hasInsecure || await _confirmInsecureHttpImport();
    final items = <({Profile profile, List<String> shareLinks, bool once})>[];
    for (final link in links) {
      if (!link.isShareLink) {
        if (isInsecureHttpUrl(link) && !importInsecureOnce) continue;
        items.add((
          profile: Profile.normal(url: link),
          shareLinks: const <String>[],
          once: isInsecureHttpUrl(link),
        ));
      } else if (link == shareLinks.first) {
        items.add((profile: Profile.normal(), shareLinks: shareLinks, once: false));
      }
    }
    await globalState.batchRun(
      items,
      (item) async => putProfile(
        await (item.shareLinks.isEmpty
            ? (item.once
                  ? _downloadOnce(item.profile)
                  : _download(item.profile))
            : _fromShareLinks(item.profile, item.shareLinks)),
      ),
      label: (item) => item.shareLinks.firstOrNull ?? item.profile.url,
      concurrency: maxConcurrentImports,
      tag: LoadingTag.profiles,
    );
    _surfaceUriImportSummary(userInitiated: true);
  }

  Future<Profile> _download(Profile profile) {
    return profile.update(
      validate: (path, key) => _core.validateProfile(path, key),
    );
  }

  /// Downloads a plaintext-HTTP subscription exactly once. The stored
  /// profile keeps the downloaded file (same id, hence the same file
  /// name) but becomes a file profile with no URL and no auto-update, so
  /// it can never enter the update lists: updateProfiles and
  /// autoUpdateProfiles only apply to URL profiles, and
  /// Profile.realAutoUpdate is false for file profiles.
  Future<Profile> _downloadOnce(Profile profile) async {
    final downloaded = await _download(profile);
    return downloaded.copyWith(
      type: ProfileType.file,
      url: '',
      autoUpdate: false,
    );
  }

  /// The one-time warning shown before a plaintext-HTTP subscription is
  /// fetched: its content, node credentials included, crosses the network
  /// readable and modifiable by anyone on the path.
  Future<bool> _confirmInsecureHttpImport() async {
    final confirmed = await dialogs.showMessage(
      title: '安全提示',
      message: const TextSpan(
        text: '该订阅使用 HTTP 明文传输，订阅内容（包含节点凭据）可能被窃听或篡改。\n'
            '继续后仅导入这一次：不保存订阅链接，不会加入自动更新。',
      ),
      confirmText: '继续导入',
    );
    return confirmed == true;
  }

  Future<Profile> _withAgeSecretKey(
    Profile profile,
    Future<Profile> Function(Profile profile) save,
  ) async {
    try {
      return await save(profile);
    } on AgeSecretKeyRequiredException {
      final key = (await dialogs.showAgeSecretKeyInput())?.trim();
      if (key == null || key.isEmpty) {
        rethrow;
      }
      return save(profile.copyWith(ageSecretKey: key));
    }
  }

  /// Surfaces the per-line accounting of the most recent core share-link
  /// conversion (a URI-list subscription), as recorded by
  /// [CoreController.validateProfile]. The summary is always consumed so
  /// it cannot leak into a later import; it is only shown for imports the
  /// user just started, and only when something was skipped or is
  /// unsupported by the core.
  void _surfaceUriImportSummary({required bool userInitiated}) {
    final pending = _pendingShareLinkSummary;
    _pendingShareLinkSummary = null;
    final summary = pending ?? CoreController.takeUriImportSummary();
    if (summary == null || !userInitiated || !uriImportHasIssues(summary)) {
      return;
    }
    unawaited(
      dialogs.showAlert(
        title: '导入报告',
        message: TextSpan(text: describeUriImportSummary(summary)),
      ),
    );
  }

  Future<Profile> _fromShareLinks(Profile profile, List<String> links) async {
    // Every line is accounted for by analyzeUriImport: lines that decode
    // are imported, lines that do not are skipped with a reason, and
    // recognized links the bundled core cannot run (SSTP) are counted as
    // unsupported instead of reaching the converter, whose empty result
    // could not tell them apart from malformed links. The import only
    // fails when nothing at all can be imported.
    final analysis = await analyzeUriImport(links, _core.decodeShareLinks);
    final summary = analysis.summary;
    if (analysis.imported.isEmpty) {
      // Keep the long-standing exact wording for the pure-SSTP case.
      if (summary.skipped.isEmpty &&
          summary.unsupportedByType.length == 1 &&
          summary.unsupportedByType.containsKey('sstp')) {
        throw MessageException(
          '已识别但内核不支持：SSTP ×${summary.unsupportedByType['sstp']}，未写入配置。'
          '请移除 SSTP 链接后重新导入。',
        );
      }
      throw MessageException(
        '未能导入任何节点：${describeUriImportSummary(summary)}',
      );
    }
    final appLocalizations = currentAppLocalizations;
    final taken = {...reservedCustomProxyNames};
    final proxies = <Map<String, dynamic>>[];
    for (final entry in analysis.imported) {
      for (final definition in entry.definitions) {
        final name = freeProxyName(linkProxyName(definition), taken);
        proxies.add({...definition, 'name': name});
      }
    }
    final first = proxies.first['name'] as String;
    final label = proxies.length == 1
        ? first
        : appLocalizations.proxiesProfileLabel(first, proxies.length);
    final config = await encodeYamlTask({'proxies': proxies});
    final saved = await profile
        .copyWith(label: profile.label.takeFirstValid([label]))
        .saveFile(
          utf8.encode(config),
          validate: (path, _) => _core.validateConfig(path),
        );
    if (uriImportHasIssues(summary)) {
      _pendingShareLinkSummary = summary;
    }
    return saved;
  }

  Future<void> addProfileFormQrCode() async {
    final url = await globalState.safeRun(picker.pickerConfigQRCode);
    if (url == null) return;
    unawaited(addProfileFromLink(url));
  }

  Future<void> clearEffect(int profileId) async {
    final profilePath = await appPath.getProfilePath(profileId.toString());
    final profileFile = File(profilePath);
    final isExists = await profileFile.exists();
    if (isExists) {
      await profileFile.safeDelete(recursive: true);
    }
    try {
      await _core.clearEffect(profileId);
    } catch (error) {
      commonPrint.log(
        'clearEffect($profileId) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }
}
