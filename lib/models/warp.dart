import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'chain.dart';

/// Built-in Cloudflare WARP as a WireGuard outbound node.
///
/// On first enable the app registers a free WARP device through the same
/// public endpoint the official Android client (and tools like wgcf) use:
/// `POST https://api.cloudflareclient.com/v0a2158/reg` with headers
/// `CF-Client-Version: a-6.10-2158` and `User-Agent: okhttp/3.12.1`, and a
/// JSON body carrying the base64 X25519 public key, a random install id, a
/// synthetic FCM token, the ToS timestamp, model and locale. The response
/// carries the assigned interface addresses (`config.interface.addresses`),
/// the peer (`config.peers[0]`) and `config.client_id`, whose base64 bytes
/// become the WireGuard `reserved` field. The account (private key
/// included) is stored only in local preferences; it is never logged.

/// The node name the built-in WARP proxy carries everywhere (chain pools
/// included).
const warpNodeName = 'WARP';

/// The select group wrapping the WARP node inside its own profile.
const warpGroupName = '内置 WARP';

/// The label of the materialized built-in WARP profile.
const warpProfileLabel = '内置 · WARP';

const warpRegistrationUrl = 'https://api.cloudflareclient.com/v0a2158/reg';

/// Cloudflare's well-known WARP peer public key; the registration response
/// normally repeats it, and this is the fallback when it does not.
const warpPeerPublicKey = 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=';

const warpDefaultEndpointHost = 'engage.cloudflareclient.com';
const warpDefaultEndpointPort = 2408;

/// A user-facing WARP failure. Messages never contain key material.
class WarpException implements Exception {
  WarpException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// X25519 (RFC 7748) in pure Dart: the app bundles no curve25519 library,
/// and key generation is a once-per-account operation, so a BigInt
/// Montgomery ladder is fast enough and keeps the dependency surface flat.
Uint8List x25519(Uint8List scalar, Uint8List uCoordinate) {
  final p = (BigInt.one << 255) - BigInt.from(19);
  final clamped = Uint8List.fromList(scalar);
  clamped[0] &= 248;
  clamped[31] &= 127;
  clamped[31] |= 64;
  final n = _littleEndian(clamped);
  final x1 = _littleEndian(uCoordinate) & ((BigInt.one << 255) - BigInt.one);
  var x2 = BigInt.one;
  var z2 = BigInt.zero;
  var x3 = x1;
  var z3 = BigInt.one;
  var swap = 0;
  final a24 = BigInt.from(121665);
  for (var t = 254; t >= 0; t--) {
    final kt = ((n >> t) & BigInt.one).toInt();
    swap ^= kt;
    if (swap == 1) {
      (x2, x3) = (x3, x2);
      (z2, z3) = (z3, z2);
    }
    swap = kt;
    final a = (x2 + z2) % p;
    final aa = (a * a) % p;
    final b = (x2 - z2) % p;
    final bb = (b * b) % p;
    final e = (aa - bb) % p;
    final c = (x3 + z3) % p;
    final d = (x3 - z3) % p;
    final da = (d * a) % p;
    final cb = (c * b) % p;
    x3 = ((da + cb) * (da + cb)) % p;
    z3 = (x1 * (da - cb) * (da - cb)) % p;
    x2 = (aa * bb) % p;
    z2 = (e * (aa + a24 * e)) % p;
  }
  if (swap == 1) {
    (x2, x3) = (x3, x2);
    (z2, z3) = (z3, z2);
  }
  final result = (x2 * z2.modInverse(p)) % p;
  final bytes = Uint8List(32);
  var value = result;
  for (var i = 0; i < 32; i++) {
    bytes[i] = (value & BigInt.from(0xff)).toInt();
    value >>= 8;
  }
  return bytes;
}

BigInt _littleEndian(Uint8List bytes) {
  var value = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    value = (value << 8) | BigInt.from(bytes[i]);
  }
  return value;
}

/// A fresh WireGuard key pair, base64-encoded. The private key is stored
/// clamped, exactly as `wg genkey` emits it.
({String privateKey, String publicKey}) generateWarpKeyPair({Random? random}) {
  final rng = random ?? Random.secure();
  final private = Uint8List.fromList([
    for (var i = 0; i < 32; i++) rng.nextInt(256),
  ]);
  private[0] &= 248;
  private[31] &= 127;
  private[31] |= 64;
  final basePoint = Uint8List(32)..[0] = 9;
  return (
    privateKey: base64Encode(private),
    publicKey: base64Encode(x25519(private, basePoint)),
  );
}

/// A registered WARP device: everything the WireGuard outbound needs.
/// [privateKey] and [token] are secrets; they live only in local storage
/// and must never reach a log line.
class WarpAccount {
  const WarpAccount({
    required this.privateKey,
    required this.ipv4,
    this.ipv6 = '',
    this.reserved = const [],
    this.peerPublicKey = warpPeerPublicKey,
    this.endpointHost = warpDefaultEndpointHost,
    this.endpointPort = warpDefaultEndpointPort,
    this.deviceId = '',
    this.token = '',
  });

  factory WarpAccount.fromJson(Map<String, dynamic> json) {
    return WarpAccount(
      privateKey: json['privateKey']?.toString() ?? '',
      ipv4: json['ipv4']?.toString() ?? '',
      ipv6: json['ipv6']?.toString() ?? '',
      reserved: [
        for (final byte in json['reserved'] as List? ?? const [])
          if (byte is num) byte.toInt(),
      ],
      peerPublicKey:
          json['peerPublicKey']?.toString() ?? warpPeerPublicKey,
      endpointHost:
          json['endpointHost']?.toString() ?? warpDefaultEndpointHost,
      endpointPort:
          (json['endpointPort'] as num?)?.toInt() ?? warpDefaultEndpointPort,
      deviceId: json['deviceId']?.toString() ?? '',
      token: json['token']?.toString() ?? '',
    );
  }

  final String privateKey;
  final String ipv4;
  final String ipv6;
  final List<int> reserved;
  final String peerPublicKey;
  final String endpointHost;
  final int endpointPort;
  final String deviceId;
  final String token;

  bool get isUsable => privateKey.isNotEmpty && ipv4.isNotEmpty;

  Map<String, dynamic> toJson() {
    return {
      'privateKey': privateKey,
      'ipv4': ipv4,
      'ipv6': ipv6,
      'reserved': reserved,
      'peerPublicKey': peerPublicKey,
      'endpointHost': endpointHost,
      'endpointPort': endpointPort,
      'deviceId': deviceId,
      'token': token,
    };
  }
}

/// The persisted WARP switch state: whether the node is on, the registered
/// account (kept across off/on so re-enabling never re-registers), and the
/// materialized profile carrying the node into the chain pool.
class WarpState {
  const WarpState({this.enabled = false, this.account, this.profileId});

  factory WarpState.fromJson(Map<String, dynamic> json) {
    final account = json['account'];
    return WarpState(
      enabled: json['enabled'] == true,
      account: account is Map
          ? WarpAccount.fromJson(Map<String, dynamic>.from(account))
          : null,
      profileId: (json['profileId'] as num?)?.toInt(),
    );
  }

  final bool enabled;
  final WarpAccount? account;
  final int? profileId;

  WarpState copyWith({
    bool? enabled,
    WarpAccount? account,
    int? profileId,
    bool clearProfileId = false,
  }) {
    return WarpState(
      enabled: enabled ?? this.enabled,
      account: account ?? this.account,
      profileId: clearProfileId ? null : profileId ?? this.profileId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'enabled': enabled,
      'account': account?.toJson(),
      'profileId': profileId,
    };
  }
}

class WarpRepository {
  WarpRepository([ChainKeyValueStore? store])
      : _store = store ?? SharedPreferencesChainKeyValueStore();

  static const storageKey = 'linkchain.warp.v1';

  final ChainKeyValueStore _store;

  Future<WarpState> load() async {
    final raw = await _store.read(storageKey);
    if (raw == null || raw.isEmpty) return const WarpState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return WarpState.fromJson(Map<String, dynamic>.from(decoded));
      }
    } on FormatException {
      // A corrupt document reads as "never enabled"; the next toggle
      // rewrites it.
    }
    return const WarpState();
  }

  Future<void> save(WarpState state) async {
    await _store.write(storageKey, jsonEncode(state.toJson()));
  }
}

const _installIdAlphabet =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_';

String _randomToken(int length, Random rng) {
  return [
    for (var i = 0; i < length; i++)
      _installIdAlphabet[rng.nextInt(_installIdAlphabet.length)],
  ].join();
}

/// The registration request body, mirroring the official client's shape.
Map<String, dynamic> buildWarpRegistrationPayload({
  required String publicKey,
  required String installId,
  required String fcmToken,
  required DateTime now,
}) {
  return {
    'key': publicKey,
    'install_id': installId,
    'fcm_token': fcmToken,
    'tos': '${now.toUtc().toIso8601String().substring(0, 23)}Z',
    'model': 'Android',
    'serial_number': installId,
    'locale': 'zh_CN',
  };
}

const warpRegistrationHeaders = {
  'CF-Client-Version': 'a-6.10-2158',
  'User-Agent': 'okhttp/3.12.1',
  'Content-Type': 'application/json; charset=UTF-8',
};

/// Parses a registration response into the account to persist. Throws
/// [WarpException] naming what is missing; the raw body is never echoed
/// back (it carries the account token).
WarpAccount parseWarpRegistration(
  Map<String, dynamic> response, {
  required String privateKey,
}) {
  final config = response['config'];
  if (config is! Map) {
    throw WarpException('WARP 注册响应缺少 config，注册未完成，可重试。');
  }
  final interface = config['interface'];
  final addresses = interface is Map ? interface['addresses'] : null;
  final ipv4 = addresses is Map ? addresses['v4']?.toString() ?? '' : '';
  final ipv6 = addresses is Map ? addresses['v6']?.toString() ?? '' : '';
  if (ipv4.isEmpty) {
    throw WarpException('WARP 注册响应缺少分配的 IPv4 地址，注册未完成，可重试。');
  }
  var reserved = const <int>[];
  final clientId = config['client_id']?.toString() ?? '';
  if (clientId.isNotEmpty) {
    try {
      reserved = base64Decode(clientId);
    } on FormatException {
      throw WarpException('WARP 注册响应的 client_id 无法解析，注册未完成，可重试。');
    }
  }
  var peerPublicKey = warpPeerPublicKey;
  var endpointHost = warpDefaultEndpointHost;
  var endpointPort = warpDefaultEndpointPort;
  final peers = config['peers'];
  if (peers is List && peers.isNotEmpty && peers.first is Map) {
    final peer = peers.first as Map;
    final key = peer['public_key']?.toString() ?? '';
    if (key.isNotEmpty) peerPublicKey = key;
    final endpoint = peer['endpoint'];
    final host = endpoint is Map ? endpoint['host']?.toString() ?? '' : '';
    final parsed = parseWarpEndpoint(host);
    if (parsed != null) {
      endpointHost = parsed.$1;
      endpointPort = parsed.$2;
    }
  }
  return WarpAccount(
    privateKey: privateKey,
    ipv4: ipv4,
    ipv6: ipv6,
    reserved: reserved,
    peerPublicKey: peerPublicKey,
    endpointHost: endpointHost,
    endpointPort: endpointPort,
    deviceId: response['id']?.toString() ?? '',
    token: response['token']?.toString() ?? '',
  );
}

/// Splits an endpoint `host:port` (the host may be a bracketed IPv6
/// literal). Null when the shape is unusable.
(String, int)? parseWarpEndpoint(String endpoint) {
  final trimmed = endpoint.trim();
  if (trimmed.isEmpty) return null;
  final separator = trimmed.lastIndexOf(':');
  if (separator <= 0) return (trimmed, warpDefaultEndpointPort);
  final port = int.tryParse(trimmed.substring(separator + 1));
  if (port == null || port <= 0 || port > 65535) return null;
  var host = trimmed.substring(0, separator);
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host.isEmpty) return null;
  return (host, port);
}

/// The mihomo WireGuard outbound definition for [account]. This is the
/// node that enters the chain pool; a chain hop cloning it only rewrites
/// `name` and adds `dialer-proxy`, both of which WireGuard accepts.
Map<String, dynamic> warpProxyDefinition(WarpAccount account) {
  return {
    'name': warpNodeName,
    'type': 'wireguard',
    'server': account.endpointHost,
    'port': account.endpointPort,
    'ip': account.ipv4,
    if (account.ipv6.isNotEmpty) 'ipv6': account.ipv6,
    'private-key': account.privateKey,
    'public-key': account.peerPublicKey,
    if (account.reserved.isNotEmpty) 'reserved': account.reserved,
    'udp': true,
    'mtu': 1280,
    'remote-dns-resolve': true,
    'dns': ['1.1.1.1', '1.0.0.1'],
  };
}

/// The standalone config of the built-in WARP profile.
Map<String, dynamic> warpProfileConfig(WarpAccount account) {
  return {
    'proxies': [warpProxyDefinition(account)],
    'proxy-groups': [
      {
        'name': warpGroupName,
        'type': 'select',
        'proxies': [warpNodeName],
      },
    ],
    'rules': ['MATCH,$warpGroupName'],
  };
}

/// One registration HTTP round trip, injected so tests replay a fixture
/// instead of touching the network. Returns the status code and the
/// decoded JSON body (empty when the body is not a JSON object).
typedef WarpRegistrationTransport = Future<({int status, Map<String, dynamic> body})>
    Function(Uri url, Map<String, String> headers, Map<String, dynamic> payload);

/// Registers a fresh WARP device and returns its account. Every failure
/// is a [WarpException] the UI can show verbatim with a retry affordance.
Future<WarpAccount> registerWarpAccount({
  required WarpRegistrationTransport transport,
  Random? random,
  DateTime Function()? now,
}) async {
  final rng = random ?? Random.secure();
  final keyPair = generateWarpKeyPair(random: rng);
  final installId = _randomToken(22, rng);
  final payload = buildWarpRegistrationPayload(
    publicKey: keyPair.publicKey,
    installId: installId,
    fcmToken: '$installId:APA91b${_randomToken(134, rng)}',
    now: (now ?? DateTime.now)(),
  );
  final ({int status, Map<String, dynamic> body}) result;
  try {
    result = await transport(
      Uri.parse(warpRegistrationUrl),
      warpRegistrationHeaders,
      payload,
    );
  } on WarpException {
    rethrow;
  } catch (error) {
    throw WarpException(
      'WARP 注册请求失败（${error.runtimeType}）：请检查网络后重试。'
      '直连不通时，先启用一个可用节点再重试。',
    );
  }
  if (result.status < 200 || result.status >= 300) {
    throw WarpException(
      'WARP 注册被服务器拒绝（HTTP ${result.status}），可稍后重试。',
    );
  }
  return parseWarpRegistration(result.body, privateKey: keyPair.privateKey);
}
