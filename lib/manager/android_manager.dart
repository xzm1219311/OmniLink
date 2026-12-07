import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/launcher_icon.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:prism_ui/banner.dart';

/// SharedPreferences flag for the round-4 one-time theme migration.
const _themeColorMigratedPrefsKey = 'linkchain.themeColorMigrated.v2';

class AndroidManager extends ConsumerStatefulWidget {
  final Widget child;

  const AndroidManager({super.key, required this.child});

  @override
  ConsumerState<AndroidManager> createState() => _AndroidContainerState();
}

class _AndroidContainerState extends ConsumerState<AndroidManager>
    with ServiceListener {
  @override
  void initState() {
    super.initState();
    ref.listenManual(appSettingProvider.select((state) => state.hidden), (
      prev,
      next,
    ) {
      app?.updateExcludeFromRecents(next);
    }, fireImmediately: true);
    ref.listenManual(loadedLocaleProvider, (prev, next) {
      if (prev != null && prev != next && !safeModeBuild) {
        app?.initShortcuts();
      }
    });
    ref.listenManual(sharedStateProvider, (prev, next) {
      if (prev != next) {
        debouncer.call(FunctionTag.saveSharedFile, () async {
          await preferences.saveShareState(next);
        }, duration: const Duration(seconds: 1));
        if (prev?.needSyncSharedState != next.needSyncSharedState) {
          service?.syncState(next.needSyncSharedState);
        }
      }
    });
    service?.addListener(this);
    app?.onPackagesChanged = _reloadPackages;
    unawaited(_migrateLauncherIcon());
    unawaited(_migrateThemeColor());
  }

  /// Round 4: configs written before the rebrand carry the old stock
  /// blue as their primary color, because it used to be the default
  /// (defaultThemeProps). Rewrite exactly that value to the new brand
  /// default, once; any other stored color is a deliberate pick and
  /// stays. The provider update flows into the persisted config.
  Future<void> _migrateThemeColor() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_themeColorMigratedPrefsKey) ?? false) return;
      const oldDefaultBlue = 0xFF007AFF;
      if (ref.read(themeSettingProvider).primaryColor == oldDefaultBlue) {
        ref
            .read(themeSettingProvider.notifier)
            .update(
              (state) => state.copyWith(primaryColor: defaultPrimaryColor),
            );
      }
      await prefs.setBool(_themeColorMigratedPrefsKey, true);
    } catch (_) {
      // Cosmetic only; never block startup on the theme.
    }
  }

  /// Round 4: the Cyrene activity-alias is new, and Android keeps
  /// explicit alias enabled-states across upgrades. Without a one-time
  /// pass, a user who picked an icon in stage 5 could end up with two
  /// launcher icons (their pick plus the newly default-enabled Cyrene).
  /// Runs once: installs that never touched the icon switcher get
  /// Cyrene; a stored stage-5 pick is re-applied, which disables every
  /// other alias including Cyrene.
  Future<void> _migrateLauncherIcon() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(launcherIconMigratedPrefsKey) ?? false) return;
      final stored = prefs.getString(launcherIconPresetPrefsKey);
      final target =
          stored != null &&
              launcherIconPresets.any((preset) => preset.id == stored)
          ? stored
          : defaultLauncherIconPresetId;
      await LauncherIconChannel.setLauncherIcon(
        launcherIconPresets.firstWhere((preset) => preset.id == target),
      );
      await prefs.setString(launcherIconPresetPrefsKey, target);
      await prefs.setBool(launcherIconMigratedPrefsKey, true);
    } catch (_) {
      // Cosmetic only; never block startup on the icon.
    }
  }

  /// A reload reads every installed app's label, and a round of store updates
  /// reports each app on its own.
  void _reloadPackages() {
    if (ref.read(packagesProvider).isEmpty) {
      return;
    }
    debouncer.call(FunctionTag.reloadPackages, () async {
      if (mounted) {
        await ref.read(systemActionProvider.notifier).getPackages();
      }
    }, duration: const Duration(seconds: 2));
  }

  @override
  void dispose() {
    debouncer.cancel(FunctionTag.reloadPackages);
    if (app?.onPackagesChanged == _reloadPackages) {
      app?.onPackagesChanged = null;
    }
    service?.removeListener(this);
    super.dispose();
  }

  @override
  void onServiceEvent(CoreEvent event) {
    coreEventManager.sendEvent(event);
    super.onServiceEvent(event);
  }

  @override
  void onServiceStopped([ServiceStartFailure? failure]) {
    unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
    if (failure != null) {
      dialogs.showBanner(failure.label, level: BannerLevel.error);
    }
    super.onServiceStopped(failure);
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
