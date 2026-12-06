import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sing-box normalization', () {
    test('converts node outbounds and skips structural ones with counts', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {'type': 'selector', 'tag': 'Proxy', 'outbounds': ['ss-1', 'vm-1']},
          {'type': 'urltest', 'tag': 'Auto', 'outbounds': ['ss-1']},
          {'type': 'direct', 'tag': 'direct'},
          {
            'type': 'shadowsocks',
            'tag': 'ss-1',
            'server': 'ss.example.com',
            'server_port': 8388,
            'method': 'aes-256-gcm',
            'password': 'secret',
            'plugin': 'obfs-local',
            'plugin_opts': 'obfs=http;obfs-host=cdn.example.com',
          },
          {
            'type': 'vmess',
            'tag': 'vm-1',
            'server': 'vm.example.com',
            'server_port': 443,
            'uuid': '11111111-2222-3333-4444-555555555555',
            'alter_id': 0,
            'security': 'auto',
            'transport': {
              'type': 'ws',
              'path': '/ws',
              'headers': {'Host': 'cdn.example.com'},
            },
            'tls': {'enabled': true, 'server_name': 'vm.example.com'},
          },
        ],
      })));

      final conversion = convertSingBoxOutbounds(
        (jsonDecode(utf8.decode(input)) as Map)['outbounds'] as List,
      );
      expect(conversion.skipped, ['selector', 'urltest', 'direct']);
      expect(conversion.unsupported, isEmpty);
      expect(conversion.proxies, hasLength(2));

      final normalized = jsonDecode(
        utf8.decode(normalizeSingBoxSubscription(input)),
      ) as Map<String, dynamic>;
      final proxies = normalized['proxies'] as List;
      final ss = proxies[0] as Map;
      expect(ss['name'], 'ss-1');
      expect(ss['type'], 'ss');
      expect(ss['cipher'], 'aes-256-gcm');
      expect(ss['plugin'], 'obfs');
      expect(ss['plugin-opts'], {'mode': 'http', 'host': 'cdn.example.com'});

      final vmess = proxies[1] as Map;
      expect(vmess['name'], 'vm-1');
      expect(vmess['type'], 'vmess');
      expect(vmess['uuid'], '11111111-2222-3333-4444-555555555555');
      expect(vmess['alterId'], 0);
      expect(vmess['network'], 'ws');
      expect(vmess['ws-opts'], {
        'path': '/ws',
        'headers': {'Host': 'cdn.example.com'},
      });
      expect(vmess['tls'], isTrue);
      expect(vmess['servername'], 'vm.example.com');
    });

    test('converts vless reality, trojan and hysteria2 obfs', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {
            'type': 'vless',
            'tag': 'vl-1',
            'server': 'vl.example.com',
            'server_port': 443,
            'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
            'flow': 'xtls-rprx-vision',
            'tls': {
              'enabled': true,
              'server_name': 'www.example.com',
              'utls': {'enabled': true, 'fingerprint': 'chrome'},
              'reality': {
                'enabled': true,
                'public_key': 'PUBKEY',
                'short_id': 'ab12',
              },
            },
          },
          {
            'type': 'trojan',
            'tag': 'tj-1',
            'server': 'tj.example.com',
            'server_port': 443,
            'password': 'trojan-secret',
            'tls': {'enabled': true, 'server_name': 'tj.example.com'},
          },
          {
            'type': 'hysteria2',
            'tag': 'hy-1',
            'server': 'hy.example.com',
            'server_port': 8443,
            'password': 'hy-secret',
            'up_mbps': 50,
            'down_mbps': 200,
            'obfs': {'type': 'salamander', 'password': 'obfs-secret'},
            'tls': {'enabled': true, 'server_name': 'hy.example.com'},
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSingBoxSubscription(input)),
      ) as Map<String, dynamic>;
      final proxies = normalized['proxies'] as List;
      final vless = proxies[0] as Map;
      expect(vless['flow'], 'xtls-rprx-vision');
      expect(vless['client-fingerprint'], 'chrome');
      expect(vless['reality-opts'], {
        'public-key': 'PUBKEY',
        'short-id': 'ab12',
      });

      final trojan = proxies[1] as Map;
      expect(trojan['password'], 'trojan-secret');
      expect(trojan['sni'], 'tj.example.com');

      final hy2 = proxies[2] as Map;
      expect(hy2['up'], '50 Mbps');
      expect(hy2['down'], '200 Mbps');
      expect(hy2['obfs'], 'salamander');
      expect(hy2['obfs-password'], 'obfs-secret');
      expect(hy2['sni'], 'hy.example.com');
    });

    test('flattens a single-peer wireguard outbound', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {
            'type': 'wireguard',
            'tag': 'wg-1',
            'private_key': 'PRIVATEKEY=',
            'local_address': ['10.0.0.2/32', 'fd00::2/128'],
            'peers': [
              {
                'address': 'wg.example.com',
                'port': 51820,
                'public_key': 'PUBLICKEY=',
                'allowed_ips': ['0.0.0.0/0', '::/0'],
                'reserved': [1, 2, 3],
              },
            ],
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSingBoxSubscription(input)),
      ) as Map<String, dynamic>;
      final wg = (normalized['proxies'] as List).single as Map;
      expect(wg['type'], 'wireguard');
      expect(wg['server'], 'wg.example.com');
      expect(wg['port'], 51820);
      expect(wg['public-key'], 'PUBLICKEY=');
      expect(wg['ip'], '10.0.0.2');
      expect(wg['ipv6'], 'fd00::2');
      expect(wg['allowed-ips'], ['0.0.0.0/0', '::/0']);
      expect(wg['reserved'], [1, 2, 3]);
    });

    test('maps detour to dialer-proxy', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {
            'type': 'socks',
            'tag': 'relay',
            'server': 'relay.example.com',
            'server_port': 1080,
          },
          {
            'type': 'shadowsocks',
            'tag': 'landing',
            'server': 'land.example.com',
            'server_port': 8388,
            'method': 'aes-256-gcm',
            'password': 'secret',
            'detour': 'relay',
          },
        ],
      })));

      final normalized = jsonDecode(
        utf8.decode(normalizeSingBoxSubscription(input)),
      ) as Map<String, dynamic>;
      final proxies = normalized['proxies'] as List;
      expect((proxies[0] as Map)['type'], 'socks5');
      expect((proxies[1] as Map)['dialer-proxy'], 'relay');
    });

    test('reports unsupported node types instead of dropping them', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {
            'type': 'shadowtls',
            'tag': 'st-1',
            'server': 'st.example.com',
            'server_port': 443,
            'password': 'secret',
          },
        ],
      })));

      final conversion = convertSingBoxOutbounds(
        (jsonDecode(utf8.decode(input)) as Map)['outbounds'] as List,
      );
      expect(conversion.proxies, isEmpty);
      expect(conversion.unsupported, hasLength(1));
      expect(conversion.unsupported.single, contains('shadowtls'));
      expect(
        () => normalizeSingBoxSubscription(input),
        throwsA(isA<MessageException>()),
      );
    });

    test('rejects empty outbounds and node entries missing credentials', () {
      final empty = Uint8List.fromList(utf8.encode('{"outbounds": []}'));
      expect(
        () => normalizeSingBoxSubscription(empty),
        throwsA(isA<MessageException>()),
      );

      final missingPassword = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {
            'type': 'shadowsocks',
            'tag': 'ss-bad',
            'server': 'ss.example.com',
            'server_port': 8388,
            'method': 'aes-256-gcm',
          },
        ],
      })));
      expect(
        () => normalizeSingBoxSubscription(missingPassword),
        throwsA(isA<MessageException>()),
      );
    });

    test('passes non sing-box documents through untouched', () {
      final yaml = Uint8List.fromList(utf8.encode('proxies: []'));
      final otherJson = Uint8List.fromList(utf8.encode('{"hello":"world"}'));
      final invalidJson = Uint8List.fromList(utf8.encode('{not json'));
      expect(normalizeSingBoxSubscription(yaml), yaml);
      expect(normalizeSingBoxSubscription(otherJson), otherJson);
      expect(normalizeSingBoxSubscription(invalidJson), invalidJson);
    });

    test('only structural outbounds produce an explicit empty error', () {
      final input = Uint8List.fromList(utf8.encode(jsonEncode({
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
          {'type': 'selector', 'tag': 'Proxy', 'outbounds': ['direct']},
        ],
      })));
      expect(
        () => normalizeSingBoxSubscription(input),
        throwsA(isA<MessageException>()),
      );
    });

    test('converts the shadowsocks plugin variants', () {
      final conversion = convertSingBoxOutbounds([
        {
          'type': 'shadowsocks',
          'tag': 'ss-v2ray',
          'server': 'a.example.com',
          'server_port': 443,
          'method': 'aes-128-gcm',
          'password': 'pw',
          'plugin': 'v2ray-plugin',
          'plugin_opts': 'tls;host=cdn.example.com;path=/ws',
        },
        {
          'type': 'shadowsocks',
          'tag': 'ss-shadowtls',
          'server': 'b.example.com',
          'server_port': 8443,
          'method': '2022-blake3-aes-128-gcm',
          'password': 'cGFzcw==',
          'plugin': 'shadow-tls',
          'plugin_opts': 'host=front.example.com;password=stls-secret;version=3',
        },
      ]);

      final v2ray = conversion.proxies[0];
      expect(v2ray['plugin'], 'v2ray-plugin');
      // The bare `tls` switch becomes a boolean, as mihomo expects.
      expect(v2ray['plugin-opts'], {
        'tls': true,
        'host': 'cdn.example.com',
        'path': '/ws',
      });

      final shadowTls = conversion.proxies[1];
      expect(shadowTls['plugin'], 'shadow-tls');
      expect(shadowTls['plugin-opts'], {
        'host': 'front.example.com',
        'password': 'stls-secret',
        'version': '3',
      });
    });

    test('converts vmess grpc, tuic and anytls outbounds', () {
      final conversion = convertSingBoxOutbounds([
        {
          'type': 'vmess',
          'tag': 'vm-grpc',
          'server': 'vm.example.com',
          'server_port': 443,
          'uuid': '11111111-2222-3333-4444-555555555555',
          'transport': {'type': 'grpc', 'service_name': 'vm-grpc'},
          'tls': {'enabled': true, 'server_name': 'vm.example.com'},
        },
        {
          'type': 'tuic',
          'tag': 'tuic-1',
          'server': 't.example.com',
          'server_port': 443,
          'uuid': '11111111-2222-3333-4444-555555555555',
          'password': 'pw',
          'congestion_control': 'bbr',
          'udp_relay_mode': 'native',
          'zero_rtt_handshake': true,
          'tls': {
            'enabled': true,
            'server_name': 't.example.com',
            'alpn': ['h3'],
          },
        },
        {
          'type': 'anytls',
          'tag': 'at-1',
          'server': 'at.example.com',
          'server_port': 443,
          'password': 'pw',
          'idle_session_check_interval': '30s',
          'tls': {'enabled': true, 'server_name': 'at.example.com'},
        },
      ]);

      final vmess = conversion.proxies[0];
      expect(vmess['network'], 'grpc');
      expect(vmess['grpc-opts'], {'grpc-service-name': 'vm-grpc'});
      expect(vmess['tls'], isTrue);

      final tuic = conversion.proxies[1];
      expect(tuic['type'], 'tuic');
      expect(tuic['uuid'], '11111111-2222-3333-4444-555555555555');
      expect(tuic['password'], 'pw');
      expect(tuic['congestion-controller'], 'bbr');
      expect(tuic['udp-relay-mode'], 'native');
      expect(tuic['zero-rtt'], isTrue);
      expect(tuic['alpn'], ['h3']);

      final anytls = conversion.proxies[2];
      expect(anytls['type'], 'anytls');
      expect(anytls['password'], 'pw');
      expect(anytls['idle-session-check-interval'], '30s');
      expect(anytls['sni'], 'at.example.com');
    });

    test('converts hysteria, ssh and http outbounds', () {
      final conversion = convertSingBoxOutbounds([
        {
          'type': 'hysteria',
          'tag': 'hy-1',
          'server': 'h.example.com',
          'server_port': 443,
          'up_mbps': 50,
          'down_mbps': 100,
          'auth_str': 'auth-token',
          'obfs': 'obfs-password',
          'tls': {
            'enabled': true,
            'server_name': 'h.example.com',
            'alpn': ['h3'],
          },
        },
        {
          'type': 'ssh',
          'tag': 'ssh-1',
          'server': 's.example.com',
          'server_port': 22,
          'user': 'root',
          'password': 'pw',
          'host_key': ['SHA256:abcdef'],
        },
        {
          'type': 'http',
          'tag': 'http-1',
          'server': 'p.example.com',
          'server_port': 8080,
          'username': 'user',
          'password': 'pass',
          'tls': {'enabled': true, 'server_name': 'p.example.com'},
        },
      ]);

      final hysteria = conversion.proxies[0];
      expect(hysteria['type'], 'hysteria');
      expect(hysteria['up'], '50 Mbps');
      expect(hysteria['down'], '100 Mbps');
      expect(hysteria['auth-str'], 'auth-token');
      expect(hysteria['obfs'], 'obfs-password');
      expect(hysteria['alpn'], ['h3']);

      final ssh = conversion.proxies[1];
      expect(ssh['type'], 'ssh');
      expect(ssh['username'], 'root');
      expect(ssh['password'], 'pw');
      expect(ssh['host-key'], ['SHA256:abcdef']);

      final http = conversion.proxies[2];
      expect(http['type'], 'http');
      expect(http['username'], 'user');
      expect(http['password'], 'pass');
      expect(http['tls'], isTrue);
    });
  });
}
