import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// LinkChain stage 5: wallpaper library and settings.
///
/// Entries point at files already copied into the app's private
/// storage (the view layer performs the copy); this model only tracks
/// metadata and decides which entry is active under the rotation
/// policy. The decision function is pure so it is unit-testable.

enum WallpaperRotation { manual, onStart, hourly, daily }

/// One wallpaper file in the private library.
class WallpaperEntry {
  const WallpaperEntry({
    required this.id,
    required this.path,
    required this.isVideo,
  });

  factory WallpaperEntry.fromJson(Map<String, dynamic> json) {
    return WallpaperEntry(
      id: json['id']?.toString() ?? '',
      path: json['path']?.toString() ?? '',
      isVideo: json['isVideo'] == true,
    );
  }

  final String id;

  /// Absolute path inside the app's private storage.
  final String path;
  final bool isVideo;

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'isVideo': isVideo,
  };
}

/// Wallpaper settings plus the rotation bookkeeping.
class WallpaperState {
  const WallpaperState({
    this.entries = const [],
    this.enabled = false,
    this.activeId,
    this.rotation = WallpaperRotation.manual,
    this.shuffle = false,
    this.dimOpacity = 0.35,
    this.fitCover = true,
    this.lastSwitchMillis = 0,
  });

  factory WallpaperState.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'];
    return WallpaperState(
      entries: [
        if (rawEntries is List)
          for (final item in rawEntries)
            if (item is Map)
              WallpaperEntry.fromJson(Map<String, dynamic>.from(item)),
      ],
      enabled: json['enabled'] == true,
      activeId: json['activeId']?.toString(),
      rotation: WallpaperRotation.values.asNameMap()[json['rotation']] ??
          WallpaperRotation.manual,
      shuffle: json['shuffle'] == true,
      dimOpacity: (json['dimOpacity'] as num?)?.toDouble() ?? 0.35,
      fitCover: json['fitCover'] != false,
      lastSwitchMillis: (json['lastSwitchMillis'] as num?)?.toInt() ?? 0,
    );
  }

  final List<WallpaperEntry> entries;
  final bool enabled;
  final String? activeId;
  final WallpaperRotation rotation;
  final bool shuffle;

  /// Opacity of the dark overlay above the wallpaper (0 keeps the raw
  /// image, higher values keep foreground text readable).
  final double dimOpacity;

  /// True: fill the screen cropping overflow; false: fit whole image.
  final bool fitCover;
  final int lastSwitchMillis;

  WallpaperEntry? get activeEntry {
    for (final entry in entries) {
      if (entry.id == activeId) return entry;
    }
    return entries.isEmpty ? null : entries.first;
  }

  Map<String, dynamic> toJson() => {
    'entries': [for (final entry in entries) entry.toJson()],
    'enabled': enabled,
    'activeId': activeId,
    'rotation': rotation.name,
    'shuffle': shuffle,
    'dimOpacity': dimOpacity,
    'fitCover': fitCover,
    'lastSwitchMillis': lastSwitchMillis,
  };

  WallpaperState copyWith({
    List<WallpaperEntry>? entries,
    bool? enabled,
    String? activeId,
    bool clearActiveId = false,
    WallpaperRotation? rotation,
    bool? shuffle,
    double? dimOpacity,
    bool? fitCover,
    int? lastSwitchMillis,
  }) {
    return WallpaperState(
      entries: entries ?? this.entries,
      enabled: enabled ?? this.enabled,
      activeId: clearActiveId ? null : (activeId ?? this.activeId),
      rotation: rotation ?? this.rotation,
      shuffle: shuffle ?? this.shuffle,
      dimOpacity: dimOpacity ?? this.dimOpacity,
      fitCover: fitCover ?? this.fitCover,
      lastSwitchMillis: lastSwitchMillis ?? this.lastSwitchMillis,
    );
  }
}

/// Decides the active entry index for [state] at [nowMillis].
///
/// Manual rotation never moves on its own. onStart advances once per
/// call when the caller reports a fresh app start. hourly/daily
/// advance when at least the period elapsed since the last switch.
/// With shuffle the next entry is a random other entry ([nextInt] is
/// injectable for tests); otherwise the next entry in list order.
({int index, bool advanced}) resolveWallpaperIndex(
  WallpaperState state, {
  required int nowMillis,
  bool isAppStart = false,
  int Function(int max)? nextInt,
}) {
  final count = state.entries.length;
  if (count == 0) return (index: -1, advanced: false);
  var current = state.entries.indexWhere((entry) => entry.id == state.activeId);
  if (current < 0) current = 0;
  if (count == 1) return (index: current, advanced: false);
  final due = switch (state.rotation) {
    WallpaperRotation.manual => false,
    WallpaperRotation.onStart => isAppStart,
    WallpaperRotation.hourly =>
      nowMillis - state.lastSwitchMillis >= 3600000,
    WallpaperRotation.daily =>
      nowMillis - state.lastSwitchMillis >= 86400000,
  };
  if (!due) return (index: current, advanced: false);
  if (state.shuffle) {
    final pick = (nextInt ?? _defaultNextInt)(count - 1);
    final next = pick >= current ? pick + 1 : pick;
    return (index: next, advanced: next != current);
  }
  return (index: (current + 1) % count, advanced: true);
}

int _defaultNextInt(int max) {
  // A tiny LCG keeps this file free of a dart:math import in the model
  // layer; entropy is not a concern for wallpaper order.
  final seed = DateTime.now().microsecondsSinceEpoch;
  return ((seed * 1103515245 + 12345) >> 16) % max;
}

/// Returns [state] with [entry] present and active, adding it when
/// its id is new, and the wallpaper feature enabled. Callers that
/// re-apply a stable-id entry (the built-in wallpaper) never create
/// duplicates.
WallpaperState activateWallpaperEntry(
  WallpaperState state,
  WallpaperEntry entry,
) {
  final exists = state.entries.any((item) => item.id == entry.id);
  return state.copyWith(
    enabled: true,
    entries: exists ? state.entries : [...state.entries, entry],
    activeId: entry.id,
  );
}

/// Persistence for [WallpaperState] in SharedPreferences.
class WallpaperStore {
  WallpaperStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static const storageKey = 'linkchain.wallpapers.v1';

  final Future<SharedPreferences> Function() _preferences;

  Future<WallpaperState> load() async {
    final prefs = await _preferences();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const WallpaperState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return WallpaperState.fromJson(Map<String, dynamic>.from(decoded));
      }
    } on FormatException {
      // A corrupted store falls back to no wallpapers.
    }
    return const WallpaperState();
  }

  Future<void> save(WallpaperState state) async {
    final prefs = await _preferences();
    await prefs.setString(storageKey, jsonEncode(state.toJson()));
  }
}
