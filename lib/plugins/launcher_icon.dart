import 'package:fl_clash/common/common.dart';
import 'package:flutter/services.dart';

/// One preset launcher icon (LinkChain stage 5). [alias] is the
/// activity-alias simple name declared in the Android manifest;
/// [colorValue] is only the settings-page swatch.
class LauncherIconPreset {
  const LauncherIconPreset({
    required this.id,
    required this.alias,
    required this.label,
    required this.colorValue,
    this.assetImage,
  });

  final String id;
  final String alias;
  final String label;
  final int colorValue;

  /// Bundled artwork shown instead of the glyph swatch, for presets
  /// that are a picture rather than a tinted glyph.
  final String? assetImage;
}

/// SharedPreferences key holding the chosen preset id.
const launcherIconPresetPrefsKey = 'linkchain.launcherIconPreset';

/// SharedPreferences flag for the round-4 one-time icon migration.
const launcherIconMigratedPrefsKey = 'linkchain.launcherIconMigrated.v2';

/// The preset a fresh install shows, and the round-4 default.
const defaultLauncherIconPresetId = 'cyrene';

/// The preset icons shipped with the app. Round 4 puts the Cyrene
/// artwork first (it is also the manifest's default alias); the stock
/// FlClash artwork and the LinkChain chain-link colorways follow.
const launcherIconPresets = <LauncherIconPreset>[
  LauncherIconPreset(
    id: 'cyrene',
    alias: 'IconCyrene',
    label: '昔涟',
    colorValue: 0xFFCE93D8,
    assetImage: 'assets/images/cyrene_icon.png',
  ),
  LauncherIconPreset(
    id: 'default',
    alias: 'IconDefault',
    label: '默认图标',
    colorValue: 0xFFF7F9FB,
  ),
  LauncherIconPreset(
    id: 'blue',
    alias: 'IconBlue',
    label: '深蓝',
    colorValue: 0xFF1D4ED8,
  ),
  LauncherIconPreset(
    id: 'emerald',
    alias: 'IconEmerald',
    label: '翠绿',
    colorValue: 0xFF059669,
  ),
  LauncherIconPreset(
    id: 'violet',
    alias: 'IconViolet',
    label: '紫罗兰',
    colorValue: 0xFF7C3AED,
  ),
  LauncherIconPreset(
    id: 'sunset',
    alias: 'IconSunset',
    label: '落日橙',
    colorValue: 0xFFEA580C,
  ),
  LauncherIconPreset(
    id: 'graphite',
    alias: 'IconGraphite',
    label: '石墨黑',
    colorValue: 0xFF1F2937,
  ),
  LauncherIconPreset(
    id: 'rose',
    alias: 'IconRose',
    label: '玫红',
    colorValue: 0xFFE11D48,
  ),
];

/// The platform side of launcher-icon switching, on the existing app
/// method channel (see AppPlugin.kt).
class LauncherIconChannel {
  LauncherIconChannel._();

  static const MethodChannel _channel = MethodChannel('$packageName/app');

  /// Enables [preset]'s activity-alias and disables the others.
  static Future<bool> setLauncherIcon(LauncherIconPreset preset) async {
    final ok = await _channel.invokeMethod<bool>('setLauncherIcon', {
      'aliases': [for (final item in launcherIconPresets) item.alias],
      'active': preset.alias,
    });
    return ok ?? false;
  }

  /// Asks the launcher to pin a shortcut that uses the image at
  /// [iconPath]. Android does not let an app replace its own icon with
  /// a user image; a pinned shortcut is the supported equivalent, and
  /// the launcher may still refuse or ask the user to confirm.
  static Future<bool> pinCustomShortcut({
    required String label,
    required String iconPath,
  }) async {
    final ok = await _channel.invokeMethod<bool>('pinCustomShortcut', {
      'label': label,
      'iconPath': iconPath,
    });
    return ok ?? false;
  }
}
