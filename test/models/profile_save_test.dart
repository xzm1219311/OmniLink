import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('profile_save_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('SIP008 normalization', () {
    test('converts servers to mihomo Shadowsocks proxies', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [
          {
            'server': 'ss.example.com',
            'server_port': 8388,
            'password': 'secret',
            'method': 'chacha20-ietf-poly1305',
            'remarks': 'Test node',
            'plugin': 'obfs-local',
            'plugin_opts': 'obfs=tls;obfs-host=cdn.example.com',
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSip008Subscription(input)),
      ) as Map<String, dynamic>;
      final proxy = (normalized['proxies'] as List).single as Map;
      expect(proxy['name'], 'Test node');
      expect(proxy['type'], 'ss');
      expect(proxy['server'], 'ss.example.com');
      expect(proxy['port'], 8388);
      expect(proxy['cipher'], 'chacha20-ietf-poly1305');
      expect(proxy['plugin'], 'obfs');
      expect(proxy['plugin-opts'], {
        'mode': 'tls',
        'host': 'cdn.example.com',
      });
    });

    test('converts a v2ray-plugin entry, keeping the bare tls switch', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [
          {
            'server': 'ss.example.com',
            'server_port': 443,
            'password': 'secret',
            'method': 'aes-128-gcm',
            'remarks': 'V2Ray node',
            'plugin': 'v2ray-plugin',
            'plugin_opts': 'tls;host=cdn.example.com;path=/ws',
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSip008Subscription(input)),
      ) as Map<String, dynamic>;
      final proxy = (normalized['proxies'] as List).single as Map;
      expect(proxy['plugin'], 'v2ray-plugin');
      expect(proxy['plugin-opts'], {
        'tls': true,
        'host': 'cdn.example.com',
        'path': '/ws',
      });
    });

    test('does not rewrite ordinary YAML or unrelated JSON', () {
      final yaml = Uint8List.fromList(utf8.encode('proxies: []'));
      final json = Uint8List.fromList(utf8.encode('{"hello":"world"}'));
      expect(normalizeSip008Subscription(yaml), yaml);
      expect(normalizeSip008Subscription(json), json);
    });

    test('rejects malformed SIP008 server entries instead of dropping them', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [{'server': 'ss.example.com'}],
      })));
      expect(
        () => normalizeSip008Subscription(input),
        throwsA(isA<MessageException>()),
      );
    });

    test('converts multiple entries and keeps plugin-less nodes plain', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [
          {
            'server': 'a.example.com',
            'server_port': 8388,
            'password': 'pw-a',
            'method': 'aes-256-gcm',
            'remarks': 'Node A',
          },
          {
            'server': 'b.example.com',
            'server_port': 8389,
            'password': 'pw-b',
            'method': 'chacha20-ietf-poly1305',
            'remarks': 'Node B',
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSip008Subscription(input)),
      ) as Map<String, dynamic>;
      final proxies = normalized['proxies'] as List;
      expect(proxies, hasLength(2));
      final first = proxies.first as Map;
      expect(first['name'], 'Node A');
      expect(first.containsKey('plugin'), isFalse);
      expect(first.containsKey('plugin-opts'), isFalse);
      expect((proxies.last as Map)['name'], 'Node B');
    });

    test('rejects an empty server list explicitly', () {
      final input = Uint8List.fromList(utf8.encode('{"servers": []}'));
      expect(
        () => normalizeSip008Subscription(input),
        throwsA(isA<MessageException>()),
      );
    });

    test('passes invalid JSON through untouched for the core validator', () {
      final input = Uint8List.fromList(utf8.encode('{not json'));
      expect(normalizeSip008Subscription(input), input);
    });

    test('coerces a string port to an int and rejects bad ports', () {
      Map<String, Object?> entry(Object? port) => {
            'server': 'ss.example.com',
            'server_port': port,
            'password': 'secret',
            'method': 'aes-256-gcm',
          };
      final ok = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [entry('8388')],
      })));
      final normalized = jsonDecode(
        utf8.decode(normalizeSip008Subscription(ok)),
      ) as Map<String, dynamic>;
      expect(((normalized['proxies'] as List).single as Map)['port'], 8388);

      for (final bad in ['abc', 0, 70000, null]) {
        final input = Uint8List.fromList(utf8.encode(jsonEncode({
          'servers': [entry(bad)],
        })));
        expect(
          () => normalizeSip008Subscription(input),
          throwsA(isA<MessageException>()),
          reason: 'port $bad must be rejected',
        );
      }
    });

    test('rejects entries missing method or password', () {
      for (final entry in [
        {'server': 's', 'server_port': 8388, 'password': 'pw'},
        {'server': 's', 'server_port': 8388, 'method': 'aes-256-gcm'},
        {'server': 's', 'server_port': 8388, 'method': 'aes-256-gcm', 'password': ''},
      ]) {
        final input = Uint8List.fromList(utf8.encode(jsonEncode({
          'servers': [entry],
        })));
        expect(
          () => normalizeSip008Subscription(input),
          throwsA(isA<MessageException>()),
        );
      }
    });

    test('disambiguates duplicate remarks instead of failing validation', () {
      Map<String, Object?> entry(String server) => {
            'server': server,
            'server_port': 8388,
            'password': 'pw',
            'method': 'aes-256-gcm',
            'remarks': 'Same name',
          };
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'servers': [entry('a.example.com'), entry('b.example.com')],
      })));
      final normalized = jsonDecode(
        utf8.decode(normalizeSip008Subscription(input)),
      ) as Map<String, dynamic>;
      final names = (normalized['proxies'] as List)
          .map((e) => (e as Map)['name'])
          .toList();
      expect(names, ['Same name', 'Same name (2)']);
    });
  });

  group('Profile.saveFile', () {
    // EditProfileView relies on this throwing rather than silently
    // succeeding, so a caller-level try/catch can surface the failure.
    test('rejects an invalid config without touching the saved file', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('bad: ['));

      await expectLater(
        profile.saveFile(bytes, validate: (_, _) async => 'invalid config'),
        throwsA(
          isA<MessageException>().having(
            (e) => e.message,
            'message',
            'invalid config',
          ),
        ),
      );

      final savedFile = await profile.file;
      expect(await savedFile.length(), 0);
    });

    test('copies validated bytes and stamps the update time', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));

      final saved = await profile.saveFile(
        bytes,
        validate: (_, _) async => null,
      );

      expect(saved.lastUpdateDate, isNotNull);
      final savedFile = await profile.file;
      expect(await savedFile.readAsString(), 'proxies: []');
    });

    test('validates with the profile age key', () async {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(ageSecretKey: 'AGE-SECRET-KEY-1A');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));
      String? ageSecretKey;

      await profile.saveFile(
        bytes,
        validate: (_, key) async {
          ageSecretKey = key;
          return null;
        },
      );

      expect(ageSecretKey, 'AGE-SECRET-KEY-1A');
    });
  });
}
