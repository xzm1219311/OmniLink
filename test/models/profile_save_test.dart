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
        'obfs-host': 'cdn.example.com',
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
