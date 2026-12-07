import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

/// LinkChain stage 5: wallpaper background, management and the
/// unobstructed full-screen viewer.
///
/// The background layer sits behind the home shell's pages. Videos
/// play muted and looping, and pause whenever the app leaves the
/// foreground; the dim overlay keeps page content readable.

/// Shared wallpaper state holder: the home shell and the management
/// page both read and update the same instance.
class WallpaperController extends ChangeNotifier {
  WallpaperController._();

  static final WallpaperController instance = WallpaperController._();

  final WallpaperStore _store = WallpaperStore();
  WallpaperState state = const WallpaperState();
  bool _loaded = false;

  Future<void> load({bool isAppStart = false}) async {
    state = await _store.load();
    _loaded = true;
    if (state.enabled && state.entries.length > 1) {
      final resolved = resolveWallpaperIndex(
        state,
        nowMillis: DateTime.now().millisecondsSinceEpoch,
        isAppStart: isAppStart,
      );
      if (resolved.advanced && resolved.index >= 0) {
        state = state.copyWith(
          activeId: state.entries[resolved.index].id,
          lastSwitchMillis: DateTime.now().millisecondsSinceEpoch,
        );
        await _store.save(state);
      }
    }
    notifyListeners();
  }

  Future<void> update(WallpaperState next) async {
    state = next;
    await _store.save(next);
    notifyListeners();
  }

  bool get isActive => _loaded && state.enabled && state.activeEntry != null;
}

Future<Directory> _wallpaperDir() async {
  final dir = Directory('${await appPath.homeDirPath}/linkchain/wallpapers');
  await dir.create(recursive: true);
  return dir;
}

/// The built-in Cyrene wallpaper (round 4): bundled artwork the user
/// can apply with one tap from the management page. It is never
/// enabled by default; applying it copies it into the wallpaper
/// library like any user-added entry, under a stable id.
const builtinWallpaperId = 'builtin-cyrene';
const builtinWallpaperAsset = 'assets/images/cyrene_wallpaper.jpg';
const _builtinWallpaperFileName = 'builtin_cyrene.jpg';

/// The built-in Furina wallpaper (round 5): bundled official artwork,
/// listed after Cyrene on the management page. Same rules as the
/// Cyrene entry — a stable id, applied through
/// [activateWallpaperEntry], and never enabled by default.
const builtinFurinaWallpaperId = 'builtin-furina';
const builtinFurinaWallpaperAsset = 'assets/images/furina_wallpaper.jpg';
const _builtinFurinaWallpaperFileName = 'builtin_furina.jpg';

/// Renders one wallpaper entry (image or muted looping video) with
/// the dim overlay applied. Used by the home background and by the
/// full-screen viewer (with [dim] 0 there).
class WallpaperMedia extends StatefulWidget {
  const WallpaperMedia({
    super.key,
    required this.entry,
    this.dim = 0,
    this.fitCover = true,
  });

  final WallpaperEntry entry;
  final double dim;
  final bool fitCover;

  @override
  State<WallpaperMedia> createState() => _WallpaperMediaState();
}

class _WallpaperMediaState extends State<WallpaperMedia>
    with WidgetsBindingObserver {
  VideoPlayerController? _video;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.entry.isVideo) {
      final controller = VideoPlayerController.file(File(widget.entry.path));
      _video = controller;
      unawaited(
        controller.initialize().then((_) {
          if (!mounted) return;
          controller
            ..setLooping(true)
            ..setVolume(0)
            ..play();
          setState(() {});
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _video?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _video;
    if (controller == null || !controller.value.isInitialized) return;
    // Off-screen pause: nothing renders while the app is backgrounded.
    if (state == AppLifecycleState.resumed) {
      controller.play();
    } else {
      controller.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fit = widget.fitCover ? BoxFit.cover : BoxFit.contain;
    final Widget media;
    if (widget.entry.isVideo) {
      final controller = _video;
      media = controller != null && controller.value.isInitialized
          ? FittedBox(
              fit: fit,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: VideoPlayer(controller),
              ),
            )
          : const SizedBox.shrink();
    } else {
      media = Image.file(
        File(widget.entry.path),
        fit: fit,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        media,
        if (widget.dim > 0)
          ColoredBox(color: Color.fromRGBO(0, 0, 0, widget.dim)),
      ],
    );
  }
}

/// The background layer mounted behind the home shell. Renders
/// nothing unless wallpapers are enabled, so the stock appearance is
/// untouched otherwise.
class WallpaperBackground extends StatefulWidget {
  const WallpaperBackground({super.key});

  @override
  State<WallpaperBackground> createState() => _WallpaperBackgroundState();
}

class _WallpaperBackgroundState extends State<WallpaperBackground> {
  final _controller = WallpaperController.instance;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    unawaited(_controller.load(isAppStart: true));
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_controller.isActive) return const SizedBox.shrink();
    final state = _controller.state;
    final entry = state.activeEntry!;
    return WallpaperMedia(
      entry: entry,
      dim: state.dimOpacity,
      fitCover: state.fitCover,
    );
  }
}

/// The unobstructed full-screen wallpaper page: swipe between
/// entries, tap to show or hide the controls.
class WallpaperFullView extends StatefulWidget {
  const WallpaperFullView({super.key, required this.initialId});

  final String? initialId;

  @override
  State<WallpaperFullView> createState() => _WallpaperFullViewState();
}

class _WallpaperFullViewState extends State<WallpaperFullView> {
  final _controller = WallpaperController.instance;
  late final PageController _pageController;
  bool _controlsVisible = true;

  List<WallpaperEntry> get _entries => _controller.state.entries;

  @override
  void initState() {
    super.initState();
    final initial = _entries.indexWhere(
      (entry) => entry.id == widget.initialId,
    );
    _pageController = PageController(initialPage: initial < 0 ? 0 : initial);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) {
      return Scaffold(title: '壁纸', body: const SizedBox.shrink());
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          onTap: () => setState(() => _controlsVisible = !_controlsVisible),
          child: PageView.builder(
            controller: _pageController,
            itemCount: _entries.length,
            itemBuilder: (_, index) => WallpaperMedia(entry: _entries[index]),
          ),
        ),
        if (_controlsVisible)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: GlyphIcon(AppGlyphs.arrowBack, size: 24),
                    ),
                  ),
                  const Text('壁纸'),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The wallpaper management page: library, rotation policy and the
/// readability overlay.
class WallpaperView extends StatefulWidget {
  const WallpaperView({super.key});

  @override
  State<WallpaperView> createState() => _WallpaperViewState();
}

class _WallpaperViewState extends State<WallpaperView> {
  final _controller = WallpaperController.instance;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    if (!_controller._loaded) {
      unawaited(_controller.load());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  WallpaperState get _state => _controller.state;

  Future<void> _addEntry({required bool video}) async {
    try {
      String? sourcePath;
      if (video) {
        final files = await FilePicker.pickFiles(type: FileType.video);
        sourcePath = files.isEmpty ? null : files.first.path;
      } else {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
        );
        sourcePath = picked?.path;
      }
      if (sourcePath == null) return;
      final dir = await _wallpaperDir();
      final id = snowflake.id.toString();
      final extension = sourcePath.contains('.')
          ? sourcePath.split('.').last
          : (video ? 'mp4' : 'jpg');
      final target = File('${dir.path}/$id.$extension');
      await File(sourcePath).copy(target.path);
      final entry = WallpaperEntry(
        id: id,
        path: target.path,
        isVideo: video,
      );
      await _controller.update(
        _state.copyWith(
          entries: [..._state.entries, entry],
          activeId: _state.activeId ?? id,
          enabled: true,
        ),
      );
      dialogs.showBanner(video ? '视频壁纸已加入库。' : '图片壁纸已加入库。');
    } catch (error) {
      dialogs.showBanner('添加壁纸失败：$error', level: BannerLevel.error);
    }
  }

  Future<void> _applyBuiltin() => _applyBuiltinArtwork(
    id: builtinWallpaperId,
    asset: builtinWallpaperAsset,
    fileName: _builtinWallpaperFileName,
    name: '昔涟',
  );

  Future<void> _applyBuiltinFurina() => _applyBuiltinArtwork(
    id: builtinFurinaWallpaperId,
    asset: builtinFurinaWallpaperAsset,
    fileName: _builtinFurinaWallpaperFileName,
    name: '芙宁娜',
  );

  Future<void> _applyBuiltinArtwork({
    required String id,
    required String asset,
    required String fileName,
    required String name,
  }) async {
    try {
      WallpaperEntry? existing;
      for (final entry in _state.entries) {
        if (entry.id == id) {
          existing = entry;
          break;
        }
      }
      if (existing == null || !await File(existing.path).exists()) {
        final dir = await _wallpaperDir();
        final file = File('${dir.path}/$fileName');
        if (!await file.exists()) {
          final data = await rootBundle.load(asset);
          await file.writeAsBytes(data.buffer.asUint8List());
        }
        existing = WallpaperEntry(id: id, path: file.path, isVideo: false);
      }
      await _controller.update(activateWallpaperEntry(_state, existing));
      dialogs.showBanner('已把内置壁纸「$name」设为当前壁纸。');
    } catch (error) {
      dialogs.showBanner('设置内置壁纸失败：$error', level: BannerLevel.error);
    }
  }

  Future<void> _deleteEntry(WallpaperEntry entry) async {
    await File(entry.path).safeDelete();
    final entries = [
      for (final item in _state.entries)
        if (item.id != entry.id) item,
    ];
    await _controller.update(
      _state.copyWith(
        entries: entries,
        clearActiveId: _state.activeId == entry.id,
        activeId: _state.activeId == entry.id
            ? (entries.isEmpty ? null : entries.first.id)
            : _state.activeId,
      ),
    );
  }

  String _rotationLabel(WallpaperRotation rotation) {
    return switch (rotation) {
      WallpaperRotation.manual => '手动切换',
      WallpaperRotation.onStart => '每次打开应用',
      WallpaperRotation.hourly => '每小时',
      WallpaperRotation.daily => '每天',
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return Scaffold(
      title: '壁纸',
      body: ListView(
        children: [
          ListItem(
            title: const Text('内置壁纸 · 昔涟'),
            subtitle: const Text('随应用附带的官方立绘，点按设为壁纸'),
            leading: ClipRSuperellipse(
              borderRadius: AppRadius.md,
              child: Image.asset(
                builtinWallpaperAsset,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
              ),
            ),
            onTap: _applyBuiltin,
          ),
          ListItem(
            title: const Text('内置壁纸 · 芙宁娜'),
            subtitle: const Text('随应用附带的官方立绘，点按设为壁纸'),
            leading: ClipRSuperellipse(
              borderRadius: AppRadius.md,
              child: Image.asset(
                builtinFurinaWallpaperAsset,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
              ),
            ),
            onTap: _applyBuiltinFurina,
          ),
          ListItem(
            title: const Text('启用壁纸'),
            subtitle: Text(state.enabled ? '已启用' : '已关闭'),
            onTap: () => _controller.update(
              state.copyWith(enabled: !state.enabled),
            ),
          ),
          ListItem(
            title: const Text('添加图片壁纸'),
            subtitle: const Text('从相册选图，复制进应用私有存储'),
            onTap: () => _addEntry(video: false),
          ),
          ListItem(
            title: const Text('添加视频壁纸'),
            subtitle: const Text('视频静音循环播放，应用切到后台时暂停'),
            onTap: () => _addEntry(video: true),
          ),
          ListItem<WallpaperRotation>.options(
            title: const Text('轮换'),
            options: WallpaperRotation.values,
            value: state.rotation,
            textBuilder: _rotationLabel,
            onChanged: (rotation) =>
                _controller.update(state.copyWith(rotation: rotation)),
          ),
          ListItem(
            title: const Text('随机顺序'),
            subtitle: Text(state.shuffle ? '轮换时随机挑下一张' : '按库内顺序轮换'),
            onTap: () =>
                _controller.update(state.copyWith(shuffle: !state.shuffle)),
          ),
          ListItem<double>.options(
            title: const Text('暗色遮罩'),
            options: const [0.0, 0.2, 0.35, 0.5, 0.65],
            value: state.dimOpacity,
            textBuilder: (value) => value == 0 ? '无遮罩' : '${(value * 100).round()}%',
            onChanged: (value) =>
                _controller.update(state.copyWith(dimOpacity: value)),
          ),
          ListItem(
            title: const Text('填充方式'),
            subtitle: Text(state.fitCover ? '铺满屏幕（裁剪溢出部分）' : '完整显示（可能留边）'),
            onTap: () =>
                _controller.update(state.copyWith(fitCover: !state.fitCover)),
          ),
          if (state.entries.isEmpty)
            const ListItem(title: Text('库里还没有壁纸，先添加一张')),
          for (final entry in state.entries) ...[
            ListItem(
              title: Text(
                entry.id == builtinWallpaperId
                    ? '内置壁纸 · 昔涟'
                    : entry.id == builtinFurinaWallpaperId
                    ? '内置壁纸 · 芙宁娜'
                    : entry.isVideo
                    ? '视频壁纸'
                    : '图片壁纸',
              ),
              subtitle: Text(
                entry.id == state.activeId ? '当前壁纸' : '点按设为当前',
              ),
              onTap: () => _controller.update(
                state.copyWith(activeId: entry.id, enabled: true),
              ),
            ),
            ListItem.open(
              title: const Text('全屏查看'),
              builder: (_) => WallpaperFullView(initialId: entry.id),
            ),
            ListItem(
              title: const Text('删除这张壁纸'),
              onTap: () => _deleteEntry(entry),
            ),
          ],
        ],
      ),
    );
  }
}
