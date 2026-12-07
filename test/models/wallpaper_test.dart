import 'dart:convert';

import 'package:fl_clash/models/wallpaper.dart';
import 'package:test/test.dart';

WallpaperEntry entry(String id) =>
    WallpaperEntry(id: id, path: '/data/$id.jpg', isVideo: id == 'v');

WallpaperState stateWith({
  List<String> ids = const ['a', 'b', 'c'],
  String? activeId = 'a',
  WallpaperRotation rotation = WallpaperRotation.manual,
  bool shuffle = false,
  int lastSwitchMillis = 0,
}) {
  return WallpaperState(
    entries: [for (final id in ids) entry(id)],
    enabled: true,
    activeId: activeId,
    rotation: rotation,
    shuffle: shuffle,
    lastSwitchMillis: lastSwitchMillis,
  );
}

void main() {
  group('WallpaperState JSON', () {
    test('round-trips entries and settings', () {
      final state = WallpaperState(
        entries: [entry('a'), entry('v')],
        enabled: true,
        activeId: 'v',
        rotation: WallpaperRotation.daily,
        shuffle: true,
        dimOpacity: 0.5,
        fitCover: false,
        lastSwitchMillis: 42,
      );
      final restored = WallpaperState.fromJson(
        jsonDecode(jsonEncode(state.toJson())) as Map<String, dynamic>,
      );
      expect(restored.entries.map((item) => item.id), ['a', 'v']);
      expect(restored.entries.last.isVideo, isTrue);
      expect(restored.enabled, isTrue);
      expect(restored.activeId, 'v');
      expect(restored.rotation, WallpaperRotation.daily);
      expect(restored.shuffle, isTrue);
      expect(restored.dimOpacity, 0.5);
      expect(restored.fitCover, isFalse);
      expect(restored.lastSwitchMillis, 42);
    });

    test('defaults survive an empty document', () {
      final restored = WallpaperState.fromJson(const {});
      expect(restored.entries, isEmpty);
      expect(restored.enabled, isFalse);
      expect(restored.rotation, WallpaperRotation.manual);
      expect(restored.dimOpacity, 0.35);
      expect(restored.fitCover, isTrue);
    });
  });

  group('resolveWallpaperIndex', () {
    test('empty and single-entry states never advance', () {
      expect(
        resolveWallpaperIndex(stateWith(ids: const []), nowMillis: 100).index,
        -1,
      );
      final single = resolveWallpaperIndex(
        stateWith(ids: const ['a'], rotation: WallpaperRotation.daily),
        nowMillis: 999999999,
      );
      expect(single, (index: 0, advanced: false));
    });

    test('manual rotation stays put', () {
      final result = resolveWallpaperIndex(
        stateWith(),
        nowMillis: 999999999,
        isAppStart: true,
      );
      expect(result, (index: 0, advanced: false));
    });

    test('onStart advances only on an app start, in order', () {
      expect(
        resolveWallpaperIndex(
          stateWith(rotation: WallpaperRotation.onStart),
          nowMillis: 0,
        ).advanced,
        isFalse,
      );
      final started = resolveWallpaperIndex(
        stateWith(rotation: WallpaperRotation.onStart),
        nowMillis: 0,
        isAppStart: true,
      );
      expect(started, (index: 1, advanced: true));
    });

    test('hourly and daily advance only after their period', () {
      const hour = 3600000;
      expect(
        resolveWallpaperIndex(
          stateWith(rotation: WallpaperRotation.hourly),
          nowMillis: hour - 1,
        ).advanced,
        isFalse,
      );
      expect(
        resolveWallpaperIndex(
          stateWith(rotation: WallpaperRotation.hourly),
          nowMillis: hour,
        ),
        (index: 1, advanced: true),
      );
      expect(
        resolveWallpaperIndex(
          stateWith(rotation: WallpaperRotation.daily),
          nowMillis: hour * 23,
        ).advanced,
        isFalse,
      );
      expect(
        resolveWallpaperIndex(
          stateWith(rotation: WallpaperRotation.daily),
          nowMillis: hour * 24,
        ).advanced,
        isTrue,
      );
    });

    test('sequential rotation wraps around', () {
      final result = resolveWallpaperIndex(
        stateWith(activeId: 'c', rotation: WallpaperRotation.onStart),
        nowMillis: 0,
        isAppStart: true,
      );
      expect(result.index, 0);
    });

    test('shuffle never stays on the current entry', () {
      final result = resolveWallpaperIndex(
        stateWith(
          activeId: 'b',
          rotation: WallpaperRotation.onStart,
          shuffle: true,
        ),
        nowMillis: 0,
        isAppStart: true,
        nextInt: (_) => 0,
      );
      // nextInt picks among count-1 slots; slot 0 maps past current (1).
      expect(result.index, 0);
      expect(result.advanced, isTrue);
    });

    test('an unknown active id falls back to the first entry', () {
      final result = resolveWallpaperIndex(
        stateWith(activeId: 'gone', rotation: WallpaperRotation.onStart),
        nowMillis: 0,
        isAppStart: true,
      );
      expect(result.index, 1);
    });
  });

  group('activateWallpaperEntry', () {
    test('adds a new entry, activates it and enables the feature', () {
      final state = activateWallpaperEntry(
        const WallpaperState(),
        entry('builtin'),
      );
      expect(state.enabled, isTrue);
      expect(state.entries.map((item) => item.id), ['builtin']);
      expect(state.activeId, 'builtin');
    });

    test('re-applying the same id never duplicates the entry', () {
      final once = activateWallpaperEntry(
        stateWith(),
        entry('builtin'),
      );
      final twice = activateWallpaperEntry(once, entry('builtin'));
      expect(twice.entries.map((item) => item.id), [
        'a',
        'b',
        'c',
        'builtin',
      ]);
      expect(twice.activeId, 'builtin');
    });

    test('both built-in wallpapers coexist without duplicates', () {
      // The management page ships two stable-id built-ins (Cyrene from
      // round 4, Furina from round 5); applying them in any order and
      // re-applying either one must keep exactly one entry per id.
      var state = activateWallpaperEntry(
        const WallpaperState(),
        entry('builtin-cyrene'),
      );
      state = activateWallpaperEntry(state, entry('builtin-furina'));
      state = activateWallpaperEntry(state, entry('builtin-cyrene'));
      expect(state.entries.map((item) => item.id), [
        'builtin-cyrene',
        'builtin-furina',
      ]);
      expect(state.activeId, 'builtin-cyrene');
      expect(state.enabled, isTrue);
    });
  });
}
