import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _MockCoreHandlerInterface core;
  late ProviderContainer container;

  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => core.decodeShareLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Future<void> pumpHost(WidgetTester tester) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: SizedBox()),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  /// Drives a widget test through work that performs real IO (saving a
  /// profile file, fetching a subscription): IO completions only reach
  /// the fake test zone when it yields, so alternate real-async waits
  /// with pumps until [future] completes instead of awaiting it bare.
  Future<void> driveRealAsyncWork(
    WidgetTester tester,
    Future<void> future,
  ) async {
    Object? error;
    var done = false;
    unawaited(
      future.then(
        (_) => done = true,
        onError: (Object e) {
          error = e;
          done = true;
        },
      ),
    );
    for (var i = 0; i < 400 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(done, isTrue, reason: 'the work never completed');
    if (error != null) throw error!;
  }

  group('addProfileFromLink with a share link', () {
    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports SSTP as recognized but unsupported', (
      tester,
    ) async {
      const link = 'sstp://vpn.example.com';
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        find.text('已识别但内核不支持：SSTP ×1，未写入配置。请移除 SSTP 链接后重新导入。'),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.decodeShareLinks(any()));
      verifyNever(() => core.validateConfig(any()));
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        find.text('未能导入任何节点：跳过 1 条：vmess://not-base64（无法解析出节点）'),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfileFromLink with a scanned list', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK2',
    ];

    void decodesList() {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK2', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
        ],
      );
    }

    test('imports a multi-line list with CRLF and blank lines', () async {
      decodesList();

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink('  ${links[0]}\r\n\r\n${links[1]}  \r\n');

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK2'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    test('imports a base64 list through the same path', () async {
      decodesList();
      final encoded = base64.encode(utf8.encode(links.join('\n')));

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(encoded);

      final profile = container.read(profilesProvider).single;
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK2'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    test('empty input adds nothing and never reaches the core', () async {
      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink('  \r\n ');
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.decodeShareLinks(any()));
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    testWidgets(
      'imports the readable links and reports the one that is not',
      (tester) async {
        when(() => core.decodeShareLinks(links)).thenAnswer(
          (_) async => [
            [
              {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
            ],
            const [],
            [
              {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
            ],
          ],
        );
        await pumpHost(tester);

        await driveRealAsyncWork(
          tester,
          container
              .read(profilesActionProvider.notifier)
              .addProfilesFromLinks(links),
        );
        await tester.pump(const Duration(seconds: 1));

        final profile = container.read(profilesProvider).single;
        expect(
          profile.label,
          currentAppLocalizations.proxiesProfileLabel('HK', 2),
        );
        final proxies = await tester.runAsync(() => savedProxies(profile)) ?? const <Map>[];
        expect(
          [for (final proxy in proxies) proxy['name']],
          ['HK', 'ss.example.com'],
        );
        expect(
          find.text(
            '成功导入 2 个节点（vless ×1、ss ×1）；'
            '跳过 1 条：trojan://pass@hk2.example.com:443#HK（无法解析出节点）',
          ),
          findsOne,
        );
      },
    );

    testWidgets('imports around an SSTP link and reports it unsupported', (
      tester,
    ) async {
      const mixed = [
        'sstp://vpn.example.com',
        'vless://id@hk.example.com:443#HK',
      ];
      when(() => core.decodeShareLinks([mixed[1]])).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
        ],
      );
      await pumpHost(tester);

      await driveRealAsyncWork(
        tester,
        container
            .read(profilesActionProvider.notifier)
            .addProfilesFromLinks(mixed),
      );
        await tester.pump(const Duration(seconds: 1));

        final profile = container.read(profilesProvider).single;
      final proxies = await tester.runAsync(() => savedProxies(profile)) ?? const <Map>[];
      expect([for (final proxy in proxies) proxy['name']], ['HK']);
      expect(
        find.text('成功导入 1 个节点（vless ×1）；已识别但内核不支持：SSTP ×1，未写入配置'),
        findsOne,
      );
    });

    testWidgets('adds nothing and says why when no link can be read', (
      tester,
    ) async {
      const broken = ['vmess://not-base64', 'trojan://broken'];
      when(() => core.decodeShareLinks(broken)).thenAnswer(
        (_) async => [const [], const []],
      );
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(broken);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      expect(
        find.text(
          l10n.failedItem(
            broken.first,
            '未能导入任何节点：跳过 2 条：vmess://not-base64（无法解析出节点）；'
            'trojan://broken（无法解析出节点）',
          ),
        ),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('http subscription URLs', () {
    late HttpServer server;
    late String subUrl;
    var hits = 0;

    setUpAll(() async {
      // The widget-test binding stubs every HttpClient with a 400
      // response; the download checks below need the real loopback
      // server, so hand HttpClient creation back to dart:io.
      HttpOverrides.global = null;
      globalState.packageInfo = PackageInfo(
        appName: 'FlClash',
        packageName: 'com.follow.clash',
        version: '0.0.0',
        buildNumber: '0',
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      subUrl = 'http://127.0.0.1:${server.port}/sub';
      server.listen((request) {
        hits++;
        request.response
          ..headers.contentType = ContentType('text', 'plain')
          ..write('proxies: []')
          ..close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    setUp(() {
      hits = 0;
    });


    testWidgets('asks first and imports nothing when declined', (
      tester,
    ) async {
      await pumpHost(tester);

      final future = container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(subUrl);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('安全提示'), findsOne);
      expect(find.textContaining('HTTP 明文'), findsOne);

      await tester.tap(find.text('Cancel'));
      await driveRealAsyncWork(tester, future);

      expect(container.read(profilesProvider), isEmpty);
      expect(hits, 0);
    });

    testWidgets('imports once and stores no updatable subscription', (
      tester,
    ) async {
      await pumpHost(tester);

      final future = container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(subUrl);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('安全提示'), findsOne);

      await tester.tap(find.text('继续导入'));
      await driveRealAsyncWork(tester, future);
      await tester.pump(const Duration(seconds: 1));

      expect(hits, 1);
      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.autoUpdate, isFalse);
      expect(profile.realAutoUpdate, isFalse);
      final content = await tester.runAsync(
        () async => (await profile.file).readAsString(),
      );
      expect(content, contains('proxies'));
      // Let the HTTP client's keep-alive idle timer lapse.
      await tester.pump(const Duration(seconds: 20));
    });

    testWidgets('does not warn for an https subscription URL', (
      tester,
    ) async {
      await pumpHost(tester);

      final future = container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink('https://127.0.0.1:9/sub');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('安全提示'), findsNothing);

      await driveRealAsyncWork(tester, future);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(profilesProvider), isEmpty);
    });

    testWidgets('a batch warns once; declining skips only the http link', (
      tester,
    ) async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      await pumpHost(tester);

      final future = container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks([subUrl, link]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('安全提示'), findsOne);

      await tester.tap(find.text('Cancel'));
      await driveRealAsyncWork(tester, future);
      await tester.pump(const Duration(seconds: 1));

      expect(hits, 0);
      final profiles = container.read(profilesProvider);
      expect(profiles, hasLength(1));
      expect(profiles.single.label, 'HK');
    });

    testWidgets('a batch confirmed imports http once, as a file profile', (
      tester,
    ) async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      await pumpHost(tester);

      final future = container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks([subUrl, link]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('安全提示'), findsOne);

      await tester.tap(find.text('继续导入'));
      await driveRealAsyncWork(tester, future);
      await tester.pump(const Duration(seconds: 1));

      expect(hits, 1);
      final profiles = container.read(profilesProvider);
      expect(profiles, hasLength(2));
      final imported = profiles.firstWhere((p) => p.label != 'HK');
      expect(imported.type, ProfileType.file);
      expect(imported.url, isEmpty);
      expect(imported.realAutoUpdate, isFalse);
      // Let the HTTP client's keep-alive idle timer lapse.
      await tester.pump(const Duration(seconds: 20));
    });
  });

  group('reconcileProfileSelections', () {
    Map<String, Object?> leafMap(String name, String secret) => {
      'name': name,
      'type': 'vless',
      'server': 'a.example.com',
      'port': 443,
      'uuid': secret,
    };

    Map<String, dynamic> configOf(
      List<Map<String, Object?>> proxies,
      List<Object?> groups,
    ) => {'proxies': proxies, 'proxy-groups': groups};

    Map<String, Object?> groupOf(String name, List<String> members) => {
      'name': name,
      'type': 'select',
      'proxies': members,
    };

    Profile seedProfile(Map<String, String> selectedMap) {
      final profile = Profile.normal(
        label: 'Sub',
        url: 'https://example.com/sub',
      ).copyWith(selectedMap: selectedMap);
      container.read(profilesProvider.notifier).put(profile);
      return profile;
    }

    void stubNewConfig(Map<String, dynamic> config) {
      when(() => core.readConfig(any())).thenAnswer(
        (_) async => Map<String, dynamic>.from(config),
      );
    }

    test('a renamed node keeps its selection under the new name', () async {
      final profile = seedProfile({'G': 'Old'});
      stubNewConfig(
        configOf([leafMap('New', 'u-1')], [groupOf('G', ['New'])]),
      );

      final dropped = await container
          .read(profilesActionProvider.notifier)
          .reconcileProfileSelections(
            profile.id,
            oldConfig: configOf(
              [leafMap('Old', 'u-1')],
              [groupOf('G', ['Old'])],
            ),
          );

      expect(dropped, isEmpty);
      final stored = container
          .read(profilesProvider)
          .getProfile(profile.id);
      expect(stored?.selectedMap, {'G': 'New'});
    });

    test('a vanished node drops the pick back to automatic', () async {
      final profile = seedProfile({'G': 'Old'});
      stubNewConfig(
        configOf([leafMap('Other', 'u-2')], [groupOf('G', ['Other'])]),
      );

      final dropped = await container
          .read(profilesActionProvider.notifier)
          .reconcileProfileSelections(
            profile.id,
            oldConfig: configOf(
              [leafMap('Old', 'u-1')],
              [groupOf('G', ['Old'])],
            ),
          );

      expect(dropped, ['G']);
      final stored = container
          .read(profilesProvider)
          .getProfile(profile.id);
      expect(stored?.selectedMap, isEmpty);
    });

    testWidgets('a dropped pick raises the fallback notice when asked', (
      tester,
    ) async {
      final profile = seedProfile({'G': 'Old'});
      stubNewConfig(
        configOf([leafMap('Other', 'u-2')], [groupOf('G', ['Other'])]),
      );
      await pumpHost(tester);

      late List<String> dropped;
      final future =
          container
              .read(profilesActionProvider.notifier)
              .reconcileProfileSelections(
                profile.id,
                oldConfig: configOf(
                  [leafMap('Old', 'u-1')],
                  [groupOf('G', ['Old'])],
                ),
                notify: true,
              )
              .then((value) => dropped = value);
      await driveRealAsyncWork(tester, future);
      await tester.pump(const Duration(seconds: 1));

      expect(dropped, ['G']);
      expect(find.textContaining('已切回自动选择'), findsOne);
    });
  });
}
