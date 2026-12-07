import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/plugins/launcher_icon.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings page for the launcher icon (stage 5): preset icons switch
/// the app's real launcher icon through Android activity-aliases; a
/// custom image can only become a pinned desktop shortcut, which the
/// page states plainly instead of pretending otherwise.
class LauncherIconView extends StatefulWidget {
  const LauncherIconView({super.key});

  @override
  State<LauncherIconView> createState() => _LauncherIconViewState();
}

class _LauncherIconViewState extends State<LauncherIconView> {
  static const _prefKey = launcherIconPresetPrefsKey;
  String _currentId = defaultLauncherIconPresetId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(
      () => _currentId = prefs.getString(_prefKey) ?? defaultLauncherIconPresetId,
    );
  }

  Future<void> _applyPreset(LauncherIconPreset preset) async {
    if (preset.id == _currentId) return;
    try {
      final ok = await LauncherIconChannel.setLauncherIcon(preset);
      if (!ok) {
        dialogs.showBanner('切换图标失败，桌面启动器可能不支持。', level: BannerLevel.error);
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, preset.id);
      if (!mounted) return;
      setState(() => _currentId = preset.id);
      dialogs.showBanner('图标已切换为「${preset.label}」，桌面上可能需要几秒才会刷新。');
    } catch (error) {
      dialogs.showBanner('切换图标失败：$error', level: BannerLevel.error);
    }
  }

  Future<void> _pinCustomShortcut() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
      );
      if (picked == null) return;
      final dir = Directory(
        '${await appPath.homeDirPath}/linkchain/custom-icon',
      );
      await dir.create(recursive: true);
      final target = File('${dir.path}/custom_icon.png');
      await File(picked.path).copy(target.path);
      final ok = await LauncherIconChannel.pinCustomShortcut(
        label: appDisplayName,
        iconPath: target.path,
      );
      dialogs.showBanner(
        ok ? '已请求把自定义图标快捷方式放到桌面，请在桌面确认。' : '当前桌面启动器不支持固定快捷方式。',
        level: ok ? BannerLevel.info : BannerLevel.warning,
      );
    } catch (error) {
      dialogs.showBanner('创建快捷方式失败：$error', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '应用图标',
      body: ListView(
        children: [
          const ListItem(
            title: Text('预置图标'),
            subtitle: Text('切换的是应用在桌面上的真实图标'),
          ),
          for (final preset in launcherIconPresets)
            ListItem(
              title: Text(preset.label),
              leading: preset.assetImage == null
                  ? GlyphIcon(
                      AppGlyphs.link,
                      size: 28,
                      color: Color(preset.colorValue),
                    )
                  : ClipRSuperellipse(
                      borderRadius: AppRadius.md,
                      child: Image.asset(
                        preset.assetImage!,
                        width: 28,
                        height: 28,
                        fit: BoxFit.cover,
                      ),
                    ),
              trailing: Text(preset.id == _currentId ? '使用中' : ''),
              onTap: () => _applyPreset(preset),
            ),
          const ListItem(
            title: Text('自定义图片'),
            subtitle: Text(
              'Android 的限制：应用不能把自己的图标换成用户图片。'
              '这里能做的是用所选图片创建一个桌面快捷方式，点它同样打开应用；'
              '原图标仍然保留，介意的话可以把原图标移进抽屉或文件夹。',
            ),
          ),
          ListItem(
            title: const Text('用自定义图片创建桌面快捷方式'),
            subtitle: const Text('从相册选一张图片作为快捷方式图标'),
            onTap: _pinCustomShortcut,
          ),
        ],
      ),
    );
  }
}
