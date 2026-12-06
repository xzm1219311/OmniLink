import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> leaf(
  String name, {
  String type = 'vless',
  String server = 'a.example.com',
  int port = 443,
  String? secret,
}) => {
  'name': name,
  'type': type,
  'server': server,
  'port': port,
  if (type == 'wireguard') 'private-key': secret ?? 'key-$name',
  if (type != 'wireguard') 'uuid': secret ?? 'uuid-$name',
};

Map<String, Object?> groupOf(String name, List<String> members) => {
  'name': name,
  'type': 'select',
  'proxies': members,
};

Map<String, dynamic> config({
  List<Map<String, Object?>> proxies = const [],
  List<Map<String, Object?>> groups = const [],
}) => {'proxies': proxies, 'proxy-groups': groups};

void main() {
  group('proxyEndpointIdentity', () {
    test('combines type, server, port and the credential', () {
      expect(
        proxyEndpointIdentity(leaf('A', secret: 'u-1')),
        'vless|a.example.com|443|u-1',
      );
    });

    test('uses the wireguard private key as the credential', () {
      expect(
        proxyEndpointIdentity(leaf('W', type: 'wireguard', secret: 'k-1')),
        'wireguard|a.example.com|443|k-1',
      );
    });

    test('is null for groups and incomplete entries', () {
      expect(proxyEndpointIdentity(groupOf('G', ['A'])), isNull);
      expect(proxyEndpointIdentity({'name': 'A', 'type': 'ss'}), isNull);
      expect(
        proxyEndpointIdentity({'name': 'A', 'server': 'x', 'port': 1}),
        isNull,
      );
    });
  });

  group('reconcileSelections', () {
    test('keeps a pick whose node is still a member', () {
      final oldConfig = config(
        proxies: [leaf('A', secret: 'u-1')],
        groups: [groupOf('G', ['A'])],
      );
      final newConfig = config(
        proxies: [leaf('A', secret: 'u-1'), leaf('B')],
        groups: [groupOf('G', ['A', 'B'])],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'A'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, {'G': 'A'});
      expect(result.remapped, isEmpty);
      expect(result.dropped, isEmpty);
    });

    test('follows a renamed node by endpoint identity', () {
      final oldConfig = config(
        proxies: [leaf('Old', secret: 'u-1')],
        groups: [groupOf('G', ['Old'])],
      );
      final newConfig = config(
        proxies: [leaf('New', secret: 'u-1')],
        groups: [groupOf('G', ['New'])],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'Old'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, {'G': 'New'});
      expect(result.remapped, ['G']);
      expect(result.dropped, isEmpty);
    });

    test('does not remap to an identical node outside the group', () {
      final oldConfig = config(
        proxies: [leaf('Old', secret: 'u-1')],
        groups: [groupOf('G', ['Old']), groupOf('H', ['Old'])],
      );
      final newConfig = config(
        proxies: [leaf('New', secret: 'u-1'), leaf('Other')],
        groups: [groupOf('G', ['Other']), groupOf('H', ['New'])],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'Old'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, isEmpty);
      expect(result.dropped, ['G']);
    });

    test('drops a pick whose node vanished', () {
      final oldConfig = config(
        proxies: [leaf('A', secret: 'u-1')],
        groups: [groupOf('G', ['A'])],
      );
      final newConfig = config(
        proxies: [leaf('B', secret: 'u-2')],
        groups: [groupOf('G', ['B'])],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'A'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, isEmpty);
      expect(result.dropped, ['G']);
    });

    test('drops a pick whose group vanished', () {
      final oldConfig = config(
        proxies: [leaf('A')],
        groups: [groupOf('G', ['A'])],
      );
      final newConfig = config(proxies: [leaf('A')], groups: []);
      final result = reconcileSelections(
        selectedMap: {'G': 'A'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, isEmpty);
      expect(result.dropped, ['G']);
    });

    test('leaves provider-fed groups untouched', () {
      final oldConfig = config(groups: [groupOf('G', ['A'])]);
      final newConfig = config(
        groups: [
          {'name': 'G', 'type': 'select', 'use': ['provider-1']},
        ],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'A'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, {'G': 'A'});
      expect(result.dropped, isEmpty);
    });

    test('leaves groups unknown to both configs untouched', () {
      final result = reconcileSelections(
        selectedMap: {'GLOBAL': 'A'},
        oldConfig: config(),
        newConfig: config(),
      );
      expect(result.selectedMap, {'GLOBAL': 'A'});
      expect(result.dropped, isEmpty);
    });

    test('keeps a nested-group pick that is still a member', () {
      final oldConfig = config(
        proxies: [leaf('A')],
        groups: [groupOf('Inner', ['A']), groupOf('G', ['Inner'])],
      );
      final newConfig = config(
        proxies: [leaf('A'), leaf('B')],
        groups: [groupOf('Inner', ['A', 'B']), groupOf('G', ['Inner'])],
      );
      final result = reconcileSelections(
        selectedMap: {'G': 'Inner'},
        oldConfig: oldConfig,
        newConfig: newConfig,
      );
      expect(result.selectedMap, {'G': 'Inner'});
      expect(result.dropped, isEmpty);
    });

    test('changes nothing without both configs', () {
      final configMap = config(
        proxies: [leaf('A')],
        groups: [groupOf('G', ['A'])],
      );
      expect(
        reconcileSelections(
          selectedMap: {'G': 'A'},
          oldConfig: null,
          newConfig: configMap,
        ).selectedMap,
        {'G': 'A'},
      );
      expect(
        reconcileSelections(
          selectedMap: {'G': 'A'},
          oldConfig: configMap,
          newConfig: null,
        ).selectedMap,
        {'G': 'A'},
      );
    });

    test('leaves an empty pick untouched', () {
      final result = reconcileSelections(
        selectedMap: {'G': ''},
        oldConfig: config(),
        newConfig: config(),
      );
      expect(result.selectedMap, {'G': ''});
      expect(result.dropped, isEmpty);
    });
  });
}
