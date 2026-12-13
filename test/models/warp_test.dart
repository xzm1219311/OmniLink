import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fl_clash/models/chain.dart';
import 'package:fl_clash/models/warp.dart';
import 'package:test/test.dart';

Uint8List hexBytes(String hex) {
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

String hexOf(List<int> bytes) {
  return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

/// A registration response in the shape the live endpoint returns
/// (fixture only; tests never touch the network).
Map<String, dynamic> registrationFixture() {
  return {
    'id': 'device-123',
    'token': 'secret-token',
    'account': {'id': 'account-1', 'account_type': 'free'},
    'config': {
      'client_id': base64Encode([1, 2, 3]),
      'interface': {
        'addresses': {'v4': '172.16.0.2', 'v6': 'fd01:5ca1:ab1e::2'},
      },
      'peers': [
        {
          'public_key': warpPeerPublicKey,
          'endpoint': {'host': 'engage.cloudflareclient.com:2408'},
        },
      ],
    },
  };
}

void main() {
  group('x25519', () {
    test('matches the RFC 7748 test vectors', () {
      final basePoint = Uint8List(32)..[0] = 9;
      expect(
        hexOf(x25519(
          hexBytes(
            '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
          ),
          basePoint,
        )),
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
      );
      expect(
        hexOf(x25519(
          hexBytes(
            'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4',
          ),
          hexBytes(
            'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c',
          ),
        )),
        'c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552',
      );
    });

    test('generated key pair is clamped and self-consistent', () {
      final keyPair = generateWarpKeyPair(random: Random(42));
      final private = base64Decode(keyPair.privateKey);
      expect(private, hasLength(32));
      expect(private[0] & 7, 0);
      expect(private[31] & 0x80, 0);
      expect(private[31] & 0x40, 0x40);
      final basePoint = Uint8List(32)..[0] = 9;
      expect(
        keyPair.publicKey,
        base64Encode(x25519(Uint8List.fromList(private), basePoint)),
      );
    });
  });

  group('parseWarpRegistration', () {
    test('extracts addresses, reserved bytes and peer from the fixture', () {
      final account = parseWarpRegistration(
        registrationFixture(),
        privateKey: 'private-key',
      );
      expect(account.ipv4, '172.16.0.2');
      expect(account.ipv6, 'fd01:5ca1:ab1e::2');
      expect(account.reserved, [1, 2, 3]);
      expect(account.peerPublicKey, warpPeerPublicKey);
      expect(account.endpointHost, 'engage.cloudflareclient.com');
      expect(account.endpointPort, 2408);
      expect(account.deviceId, 'device-123');
      expect(account.isUsable, isTrue);
    });

    test('falls back to the well-known peer when peers are absent', () {
      final fixture = registrationFixture();
      (fixture['config'] as Map).remove('peers');
      (fixture['config'] as Map).remove('client_id');
      final account = parseWarpRegistration(fixture, privateKey: 'k');
      expect(account.peerPublicKey, warpPeerPublicKey);
      expect(account.endpointHost, warpDefaultEndpointHost);
      expect(account.reserved, isEmpty);
    });

    test('rejects a response without an IPv4 address', () {
      expect(
        () => parseWarpRegistration({'config': {}}, privateKey: 'k'),
        throwsA(isA<WarpException>()),
      );
      expect(
        () => parseWarpRegistration({}, privateKey: 'k'),
        throwsA(isA<WarpException>()),
      );
    });
  });

  group('registerWarpAccount', () {
    test('posts the official-client payload shape and parses the reply',
        () async {
      Uri? seenUrl;
      Map<String, String>? seenHeaders;
      Map<String, dynamic>? seenPayload;
      final account = await registerWarpAccount(
        random: Random(7),
        now: () => DateTime.utc(2026, 12, 13, 9),
        transport: (url, headers, payload) async {
          seenUrl = url;
          seenHeaders = headers;
          seenPayload = payload;
          return (status: 200, body: registrationFixture());
        },
      );
      expect(seenUrl.toString(), warpRegistrationUrl);
      expect(seenHeaders?['CF-Client-Version'], 'a-6.10-2158');
      expect(seenPayload?['key'], isA<String>());
      expect((seenPayload?['install_id'] as String).length, 22);
      expect(seenPayload?['fcm_token'], contains(':APA91b'));
      expect(seenPayload?['tos'], '2026-12-13T09:00:00.000Z');
      expect(account.ipv4, '172.16.0.2');
      expect(base64Decode(account.privateKey), hasLength(32));
    });

    test('HTTP rejection is a retryable WarpException without secrets',
        () async {
      await expectLater(
        registerWarpAccount(
          transport: (url, headers, payload) async =>
              (status: 429, body: const <String, dynamic>{}),
        ),
        throwsA(
          isA<WarpException>().having(
            (error) => error.message,
            'message',
            allOf(contains('429'), contains('重试')),
          ),
        ),
      );
    });

    test('transport failure is wrapped, not leaked raw', () async {
      await expectLater(
        registerWarpAccount(
          transport: (url, headers, payload) async =>
              throw const SocketExceptionStub(),
        ),
        throwsA(isA<WarpException>()),
      );
    });
  });

  group('warpProxyDefinition', () {
    test('builds the mihomo wireguard outbound', () {
      final account = parseWarpRegistration(
        registrationFixture(),
        privateKey: 'private-key',
      );
      final definition = warpProxyDefinition(account);
      expect(definition['name'], warpNodeName);
      expect(definition['type'], 'wireguard');
      expect(definition['server'], 'engage.cloudflareclient.com');
      expect(definition['port'], 2408);
      expect(definition['ip'], '172.16.0.2');
      expect(definition['ipv6'], 'fd01:5ca1:ab1e::2');
      expect(definition['private-key'], 'private-key');
      expect(definition['public-key'], warpPeerPublicKey);
      expect(definition['reserved'], [1, 2, 3]);
      expect(definition['udp'], isTrue);
      expect(definition['remote-dns-resolve'], isTrue);
    });

    test('the node clones into a chain hop like any other proxy', () {
      final account = parseWarpRegistration(
        registrationFixture(),
        privateKey: 'private-key',
      );
      final result = buildChainConfig(hopPools: [
        [warpProxyDefinition(account)],
        [
          {
            'name': 'L1',
            'type': 'ss',
            'server': 'l1.example.com',
            'port': 443,
            'cipher': 'aes-128-gcm',
            'password': 'pw',
          },
        ],
      ]);
      final proxies = result.config['proxies'] as List;
      expect((proxies.first as Map)['name'], warpNodeName);
      expect((proxies.last as Map)['dialer-proxy'], 'HOP1');
    });
  });

  group('WarpRepository', () {
    test('round-trips state including the account', () async {
      final values = <String, String>{};
      final repository = WarpRepository(_MemoryStore(values));
      final account = parseWarpRegistration(
        registrationFixture(),
        privateKey: 'private-key',
      );
      await repository.save(
        WarpState(enabled: true, account: account, profileId: 55),
      );
      final loaded = await repository.load();
      expect(loaded.enabled, isTrue);
      expect(loaded.profileId, 55);
      expect(loaded.account?.privateKey, 'private-key');
      expect(loaded.account?.reserved, [1, 2, 3]);
    });

    test('loads disabled on missing or malformed data', () async {
      expect((await WarpRepository(_MemoryStore({})).load()).enabled, isFalse);
      final broken = WarpRepository(
        _MemoryStore({WarpRepository.storageKey: '{oops'}),
      );
      expect((await broken.load()).account, isNull);
    });
  });

  group('parseWarpEndpoint', () {
    test('splits host and port, including bracketed IPv6', () {
      expect(parseWarpEndpoint('162.159.192.1:2408'), ('162.159.192.1', 2408));
      expect(parseWarpEndpoint('[2606:4700:d0::a29f:c001]:2408'),
          ('2606:4700:d0::a29f:c001', 2408));
      expect(parseWarpEndpoint('engage.cloudflareclient.com'),
          ('engage.cloudflareclient.com', 2408));
      expect(parseWarpEndpoint(''), isNull);
      expect(parseWarpEndpoint('host:notaport'), isNull);
    });
  });
}

class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}

class _MemoryStore implements ChainKeyValueStore {
  _MemoryStore(this.values);

  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}
