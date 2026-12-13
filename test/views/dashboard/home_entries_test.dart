import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/widgets/home_entries.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const _gib = 1024 * 1024 * 1024;

void main() {
  late ProviderContainer container;

  void setUpEntries({
    List<Profile> profiles = const [],
    List<Group> groups = const [],
  }) {
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        visibleGroupsStateProvider.overrideWithBuild(
          (_, _) => GroupsState(value: groups),
        ),
      ],
    );
    globalState.container = container;
    container.listen(currentProfileIdProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value =
        profiles.isEmpty ? null : profiles.first.id;
    addTearDown(container.dispose);
  }

  Future<void> pumpCard(WidgetTester tester, Widget card) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: HostScaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 380, child: card),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the chain entry invites a first chain when none is saved', (
    tester,
  ) async {
    setUpEntries();
    await pumpCard(tester, const ChainEntryCard());

    expect(find.text('链式代理'), findsOneWidget);
    expect(find.text('把多个订阅的节点串成多跳链'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('subscription and nodes share one card', (tester) async {
    setUpEntries(
      profiles: [
        Profile(
          id: 1,
          label: 'P1',
          type: ProfileType.url,
          url: 'https://sub.example.com/link',
          autoUpdateDuration: Duration.zero,
          subscriptionInfo: const SubscriptionInfo(
            upload: _gib,
            download: 41 * _gib,
            total: 100 * _gib,
            expire: 0,
          ),
        ),
      ],
      groups: const [
        Group(type: GroupType.Selector, name: 'PROXY', now: 'Tokyo 01'),
      ],
    );
    await pumpCard(tester, const SubscriptionNodesCard());

    expect(find.text('订阅与节点'), findsOneWidget);
    expect(find.text('P1'), findsOneWidget);
    expect(find.text('已用 42%'), findsOneWidget);
    expect(find.textContaining('Tokyo 01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the merged card still offers to add a profile', (tester) async {
    setUpEntries();
    await pumpCard(tester, const SubscriptionNodesCard());

    expect(find.text('Add profile'), findsOneWidget);
    expect(find.text('暂无节点'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
