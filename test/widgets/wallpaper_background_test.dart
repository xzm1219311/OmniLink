import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/models/wallpaper.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/wallpaper.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';

// A 1x1 transparent PNG.
const _onePixelPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

void main() {
  testWidgets('page scaffold is translucent while a wallpaper is active', (
    tester,
  ) async {
    await tester.pumpWidget(
      const TestApp(
        wrapInProviderScope: true,
        child: WallpaperPageScope(
          active: true,
          child: Scaffold(title: 'Page', body: SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scaffold = tester.widget<PrismScaffold>(find.byType(PrismScaffold));
    expect(scaffold.backgroundColor, isNotNull);
    expect(scaffold.backgroundColor!.a, lessThan(1));
    expect(
      scaffold.backgroundColor!.a,
      closeTo(wallpaperPageBackgroundAlpha, 0.001),
    );
  });

  testWidgets('page scaffold keeps its opaque default without a wallpaper', (
    tester,
  ) async {
    await tester.pumpWidget(
      const TestApp(
        wrapInProviderScope: true,
        child: Scaffold(title: 'Page', body: SizedBox.expand()),
      ),
    );
    await tester.pumpAndSettle();
    final scaffold = tester.widget<PrismScaffold>(find.byType(PrismScaffold));
    expect(scaffold.backgroundColor, isNull);
  });

  testWidgets('wallpaper background renders the active entry', (
    tester,
  ) async {
    // Real file IO has to run outside the test's fake-async zone.
    final file = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('lc_wallpaper_test');
      final created = File('${dir.path}/wp.png');
      await created.writeAsBytes(_onePixelPng);
      return created;
    });
    final state = WallpaperState(
      enabled: true,
      entries: [WallpaperEntry(id: 't1', path: file!.path, isVideo: false)],
      activeId: 't1',
    );
    SharedPreferences.setMockInitialValues({
      'linkchain.wallpapers.v1': jsonEncode(state.toJson()),
    });
    await tester.pumpWidget(
      const TestApp(wrapInProviderScope: true, child: WallpaperBackground()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WallpaperMedia), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
