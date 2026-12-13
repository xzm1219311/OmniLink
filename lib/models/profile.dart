import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'clash_config.dart';

part 'generated/profile.freezed.dart';
part 'generated/profile.g.dart';

/// Why the config at the path cannot be used, or null.
typedef ValidateConfig =
    Future<String?> Function(String path, String ageSecretKey);

/// Convert a SIP008 JSON server list into a mihomo-compatible JSON/YAML
/// document. JSON is valid YAML, so this avoids a second serializer.
Uint8List normalizeSip008Subscription(Uint8List bytes) {
  final String source;
  try {
    source = utf8.decode(bytes).trim();
  } on FormatException {
    return bytes;
  }
  if (!source.startsWith('{')) return bytes;

  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    return bytes;
  }
  if (decoded is! Map || decoded['servers'] is! List) return bytes;

  final servers = decoded['servers'] as List;
  if (servers.isEmpty) {
    throw MessageException('SIP008 订阅中没有可导入的服务器。');
  }
  final proxies = <Map<String, Object?>>[];
  final usedNames = <String>{};
  for (var index = 0; index < servers.length; index++) {
    final item = servers[index];
    if (item is! Map) {
      throw MessageException('SIP008 第${index + 1}个服务器格式无效，未导入。');
    }
    final server = item['server']?.toString().trim() ?? '';
    final rawPort = item['server_port'] ?? item['port'];
    final port = switch (rawPort) {
      int value => value,
      num value => value.toInt(),
      String value => int.tryParse(value.trim()),
      _ => null,
    };
    final method = item['method']?.toString().trim() ?? '';
    final password = item['password']?.toString() ?? '';
    if (server.isEmpty || method.isEmpty || password.isEmpty) {
      throw MessageException('SIP008 第${index + 1}个服务器缺少地址、加密方式或密码，未导入。');
    }
    if (port == null || port < 1 || port > 65535) {
      throw MessageException('SIP008 第${index + 1}个服务器端口无效，未导入。');
    }
    var name = (item['remarks'] ?? item['name'] ?? 'SIP008-${index + 1}')
        .toString();
    // mihomo rejects duplicate proxy names; disambiguate instead of
    // failing the whole import later with an opaque core error.
    if (usedNames.contains(name)) {
      var suffix = 2;
      while (usedNames.contains('$name ($suffix)')) {
        suffix++;
      }
      name = '$name ($suffix)';
    }
    usedNames.add(name);
    final proxy = <String, Object?>{
      'name': name,
      'type': 'ss',
      'server': server,
      'port': port,
      'cipher': method,
      'password': password,
      'udp': true,
    };
    final plugin = item['plugin']?.toString().trim() ?? '';
    if (plugin.isNotEmpty) {
      proxy['plugin'] = plugin == 'obfs-local' ? 'obfs' : plugin;
      final rawOptions = item['plugin_opts']?.toString() ?? '';
      final options = <String, Object?>{};
      for (final part in rawOptions.split(';')) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        final separator = trimmed.indexOf('=');
        if (separator < 0) {
          // Bare switches (the v2ray-plugin `tls` flag) carry no value.
          options[trimmed] = true;
        } else if (separator > 0) {
          options[trimmed.substring(0, separator).trim()] =
              trimmed.substring(separator + 1).trim();
        }
      }
      if (plugin == 'obfs-local') {
        // SIP008/obfs-local option names differ from mihomo's obfs
        // plugin-opts schema: obfs= -> mode, obfs-host= -> host.
        final mode = options.remove('obfs');
        if (mode != null) options['mode'] = mode;
        final host = options.remove('obfs-host');
        if (host != null) options['host'] = host;
      }
      if (options.isNotEmpty) proxy['plugin-opts'] = options;
    }
    proxies.add(proxy);
  }
  return Uint8List.fromList(utf8.encode(jsonEncode({'proxies': proxies})));
}



/// Result of converting sing-box outbounds: the mihomo proxies that were
/// converted, the structural (non-node) outbound types that were skipped,
/// and human-readable reasons for entries that could not be converted.
typedef SingBoxConversion = ({
  List<Map<String, Object?>> proxies,
  List<String> skipped,
  List<String> unsupported,
});

const _singBoxStructuralTypes = {'selector', 'urltest', 'direct', 'dns', 'block'};

String _sbString(Object? value) => value?.toString().trim() ?? '';

int? _sbPort(Object? raw) => switch (raw) {
      int value => value,
      num value => value.toInt(),
      String value => int.tryParse(value.trim()),
      _ => null,
    };

Map<String, Object?> _sbPluginOpts(String raw) {
  final options = <String, Object?>{};
  for (final part in raw.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final separator = trimmed.indexOf('=');
    if (separator < 0) {
      // Bare switches (the v2ray-plugin `tls` flag) carry no value.
      options[trimmed] = true;
    } else if (separator > 0) {
      options[trimmed.substring(0, separator).trim()] =
          trimmed.substring(separator + 1).trim();
    }
  }
  return options;
}

/// Translate a sing-box shadowsocks plugin name/options pair into the
/// mihomo plugin/plugin-opts schema (same rules as the SIP008 converter).
void _sbApplyPlugin(
  Map<String, Object?> proxy,
  Object? pluginRaw,
  Object? optsRaw,
) {
  final plugin = _sbString(pluginRaw);
  if (plugin.isEmpty) return;
  proxy['plugin'] = plugin == 'obfs-local' ? 'obfs' : plugin;
  final options = _sbPluginOpts(optsRaw?.toString() ?? '');
  if (plugin == 'obfs-local') {
    final mode = options.remove('obfs');
    if (mode != null) options['mode'] = mode;
    final host = options.remove('obfs-host');
    if (host != null) options['host'] = host;
  }
  if (options.isNotEmpty) proxy['plugin-opts'] = options;
}

/// Apply a sing-box TLS object. [servernameKey] is 'servername' for
/// vmess/vless and 'sni' for the protocols whose mihomo schema uses sni.
/// Protocols in the sni group have TLS built in, so no 'tls' flag is set
/// for them; vmess/vless/http get an explicit flag.
void _sbApplyTls(
  Map<String, Object?> proxy,
  Object? tlsRaw, {
  required String servernameKey,
  required bool setTlsFlag,
}) {
  if (tlsRaw is! Map) return;
  if (tlsRaw['enabled'] == false) return;
  if (setTlsFlag) proxy['tls'] = true;
  final serverName = _sbString(tlsRaw['server_name']);
  if (serverName.isNotEmpty) proxy[servernameKey] = serverName;
  if (tlsRaw['insecure'] == true) proxy['skip-cert-verify'] = true;
  final alpn = tlsRaw['alpn'];
  if (alpn is List && alpn.isNotEmpty) {
    proxy['alpn'] = alpn.map((e) => e.toString()).toList();
  }
  final utls = tlsRaw['utls'];
  if (utls is Map && utls['enabled'] != false) {
    final fingerprint = _sbString(utls['fingerprint']);
    if (fingerprint.isNotEmpty) proxy['client-fingerprint'] = fingerprint;
  }
  final reality = tlsRaw['reality'];
  if (reality is Map && reality['enabled'] != false) {
    if (setTlsFlag) proxy['tls'] = true;
    final realityOpts = <String, Object?>{};
    final publicKey = _sbString(reality['public_key']);
    if (publicKey.isNotEmpty) realityOpts['public-key'] = publicKey;
    final shortId = _sbString(reality['short_id']);
    if (shortId.isNotEmpty) realityOpts['short-id'] = shortId;
    if (realityOpts.isNotEmpty) proxy['reality-opts'] = realityOpts;
  }
}

/// Apply a sing-box transport object (ws/grpc/http/httpupgrade) using the
/// mihomo network + *-opts schema. Returns false for transports mihomo
/// cannot express (for example quic).
bool _sbApplyTransport(Map<String, Object?> proxy, Object? transportRaw) {
  if (transportRaw is! Map) return true;
  final type = _sbString(transportRaw['type']);
  if (type.isEmpty || type == 'tcp') return true;
  final headers = transportRaw['headers'];
  String? hostHeader;
  if (headers is Map) {
    final host = headers['Host'] ?? headers['host'];
    if (host is List && host.isNotEmpty) {
      hostHeader = host.first.toString();
    } else if (host != null) {
      hostHeader = host.toString();
    }
  }
  switch (type) {
    case 'ws':
      proxy['network'] = 'ws';
      final opts = <String, Object?>{};
      final path = _sbString(transportRaw['path']);
      if (path.isNotEmpty) opts['path'] = path;
      if (hostHeader != null) opts['headers'] = {'Host': hostHeader};
      if (opts.isNotEmpty) proxy['ws-opts'] = opts;
      return true;
    case 'httpupgrade':
      proxy['network'] = 'ws';
      final opts = <String, Object?>{'v2ray-http-upgrade': true};
      final path = _sbString(transportRaw['path']);
      if (path.isNotEmpty) opts['path'] = path;
      if (hostHeader != null) opts['headers'] = {'Host': hostHeader};
      proxy['ws-opts'] = opts;
      return true;
    case 'grpc':
      proxy['network'] = 'grpc';
      final serviceName = _sbString(transportRaw['service_name']);
      if (serviceName.isNotEmpty) {
        proxy['grpc-opts'] = {'grpc-service-name': serviceName};
      }
      return true;
    case 'http':
      proxy['network'] = 'http';
      final opts = <String, Object?>{};
      final rawPath = transportRaw['path'];
      final path = rawPath is List && rawPath.isNotEmpty
          ? rawPath.first.toString()
          : _sbString(rawPath);
      if (path.isNotEmpty) opts['path'] = [path];
      if (hostHeader != null) opts['headers'] = {'Host': [hostHeader]};
      if (opts.isNotEmpty) proxy['http-opts'] = opts;
      return true;
    default:
      return false;
  }
}

String _sbBandwidth(Object? mbpsRaw, Object? stringRaw) {
  final mbps = _sbPort(mbpsRaw);
  if (mbps != null) return '$mbps Mbps';
  return _sbString(stringRaw);
}

/// Convert sing-box [outbounds] into mihomo proxies. Structural outbounds
/// (selector/urltest/direct/dns/block) are counted in `skipped`; node
/// types mihomo cannot express, and malformed node entries, are reported
/// in `unsupported` with reasons instead of being silently dropped.
SingBoxConversion convertSingBoxOutbounds(List<Object?> outbounds) {
  final proxies = <Map<String, Object?>>[];
  final skipped = <String>[];
  final unsupported = <String>[];
  final usedNames = <String>{};
  final tagToName = <String, String>{};
  final detours = <Map<String, Object?>, String>{};

  String uniqueName(String base) {
    var name = base;
    if (usedNames.contains(name)) {
      var suffix = 2;
      while (usedNames.contains('$name ($suffix)')) {
        suffix++;
      }
      name = '$name ($suffix)';
    }
    usedNames.add(name);
    return name;
  }

  for (var index = 0; index < outbounds.length; index++) {
    final item = outbounds[index];
    if (item is! Map) {
      unsupported.add('第${index + 1}个出站格式无效');
      continue;
    }
    final type = _sbString(item['type']);
    if (type.isEmpty) {
      unsupported.add('第${index + 1}个出站缺少 type');
      continue;
    }
    if (_singBoxStructuralTypes.contains(type)) {
      skipped.add(type);
      continue;
    }
    final tag = _sbString(item['tag']);
    final name = uniqueName(tag.isNotEmpty ? tag : 'sing-box-${index + 1}');
    if (tag.isNotEmpty) tagToName[tag] = name;
    final proxy = <String, Object?>{'name': name};

    bool requireServerPort() {
      final server = _sbString(item['server']);
      final port = _sbPort(item['server_port'] ?? item['port']);
      if (server.isEmpty || port == null || port < 1 || port > 65535) {
        unsupported.add('$name（$type）：缺少有效的服务器地址或端口');
        return false;
      }
      proxy['server'] = server;
      proxy['port'] = port;
      return true;
    }

    switch (type) {
      case 'shadowsocks':
        if (!requireServerPort()) continue;
        final method = _sbString(item['method']);
        final password = item['password']?.toString() ?? '';
        if (method.isEmpty || password.isEmpty) {
          unsupported.add('$name（ss）：缺少加密方式或密码');
          continue;
        }
        proxy['type'] = 'ss';
        proxy['cipher'] = method;
        proxy['password'] = password;
        proxy['udp'] = true;
        _sbApplyPlugin(proxy, item['plugin'], item['plugin_opts']);
      case 'vmess':
        if (!requireServerPort()) continue;
        final uuid = _sbString(item['uuid']);
        if (uuid.isEmpty) {
          unsupported.add('$name（vmess）：缺少 uuid');
          continue;
        }
        proxy['type'] = 'vmess';
        proxy['uuid'] = uuid;
        final alterId = _sbPort(item['alter_id']);
        if (alterId != null) proxy['alterId'] = alterId;
        final security = _sbString(item['security']);
        if (security.isNotEmpty) proxy['cipher'] = security;
        proxy['udp'] = true;
        if (!_sbApplyTransport(proxy, item['transport'])) {
          unsupported.add('$name（vmess）：transport 类型不受 mihomo 支持');
          continue;
        }
        _sbApplyTls(proxy, item['tls'],
            servernameKey: 'servername', setTlsFlag: true);
      case 'vless':
        if (!requireServerPort()) continue;
        final uuid = _sbString(item['uuid']);
        if (uuid.isEmpty) {
          unsupported.add('$name（vless）：缺少 uuid');
          continue;
        }
        proxy['type'] = 'vless';
        proxy['uuid'] = uuid;
        final flow = _sbString(item['flow']);
        if (flow.isNotEmpty) proxy['flow'] = flow;
        final packetEncoding = _sbString(item['packet_encoding']);
        if (packetEncoding.isNotEmpty) {
          proxy['packet-encoding'] = packetEncoding;
        }
        proxy['udp'] = true;
        if (!_sbApplyTransport(proxy, item['transport'])) {
          unsupported.add('$name（vless）：transport 类型不受 mihomo 支持');
          continue;
        }
        _sbApplyTls(proxy, item['tls'],
            servernameKey: 'servername', setTlsFlag: true);
      case 'trojan':
        if (!requireServerPort()) continue;
        final password = item['password']?.toString() ?? '';
        if (password.isEmpty) {
          unsupported.add('$name（trojan）：缺少密码');
          continue;
        }
        proxy['type'] = 'trojan';
        proxy['password'] = password;
        proxy['udp'] = true;
        if (!_sbApplyTransport(proxy, item['transport'])) {
          unsupported.add('$name（trojan）：transport 类型不受 mihomo 支持');
          continue;
        }
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: false);
      case 'anytls':
        if (!requireServerPort()) continue;
        final password = item['password']?.toString() ?? '';
        if (password.isEmpty) {
          unsupported.add('$name（anytls）：缺少密码');
          continue;
        }
        proxy['type'] = 'anytls';
        proxy['password'] = password;
        proxy['udp'] = true;
        final idleCheck = _sbString(item['idle_session_check_interval']);
        if (idleCheck.isNotEmpty) {
          proxy['idle-session-check-interval'] = idleCheck;
        }
        final idleTimeout = _sbString(item['idle_session_timeout']);
        if (idleTimeout.isNotEmpty) {
          proxy['idle-session-timeout'] = idleTimeout;
        }
        final minIdle = item['min_idle_session'];
        if (minIdle is num) proxy['min-idle-session'] = minIdle.toInt();
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: false);
      case 'hysteria':
        if (!requireServerPort()) continue;
        proxy['type'] = 'hysteria';
        final up = _sbBandwidth(item['up_mbps'], item['up']);
        if (up.isNotEmpty) proxy['up'] = up;
        final down = _sbBandwidth(item['down_mbps'], item['down']);
        if (down.isNotEmpty) proxy['down'] = down;
        final auth = _sbString(item['auth_str'] ?? item['auth']);
        if (auth.isNotEmpty) proxy['auth-str'] = auth;
        final obfs = _sbString(item['obfs']);
        if (obfs.isNotEmpty) proxy['obfs'] = obfs;
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: false);
      case 'hysteria2':
        if (!requireServerPort()) continue;
        final password = item['password']?.toString() ?? '';
        if (password.isEmpty) {
          unsupported.add('$name（hysteria2）：缺少密码');
          continue;
        }
        proxy['type'] = 'hysteria2';
        proxy['password'] = password;
        final up = _sbBandwidth(item['up_mbps'], item['up']);
        if (up.isNotEmpty) proxy['up'] = up;
        final down = _sbBandwidth(item['down_mbps'], item['down']);
        if (down.isNotEmpty) proxy['down'] = down;
        final obfs = item['obfs'];
        if (obfs is Map) {
          final obfsType = _sbString(obfs['type']);
          final obfsPassword = obfs['password']?.toString() ?? '';
          if (obfsType.isNotEmpty) proxy['obfs'] = obfsType;
          if (obfsPassword.isNotEmpty) proxy['obfs-password'] = obfsPassword;
        }
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: false);
      case 'tuic':
        if (!requireServerPort()) continue;
        final uuid = _sbString(item['uuid']);
        final password = item['password']?.toString() ?? '';
        if (uuid.isEmpty || password.isEmpty) {
          unsupported.add('$name（tuic）：缺少 uuid 或密码');
          continue;
        }
        proxy['type'] = 'tuic';
        proxy['uuid'] = uuid;
        proxy['password'] = password;
        final congestion = _sbString(item['congestion_control']);
        if (congestion.isNotEmpty) {
          proxy['congestion-controller'] = congestion;
        }
        final udpRelayMode = _sbString(item['udp_relay_mode']);
        if (udpRelayMode.isNotEmpty) proxy['udp-relay-mode'] = udpRelayMode;
        if (item['zero_rtt_handshake'] == true) proxy['zero-rtt'] = true;
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: false);
      case 'wireguard':
        final peers = item['peers'];
        if (peers is! List || peers.isEmpty || peers.first is! Map) {
          unsupported.add('$name（wireguard）：缺少 peers');
          continue;
        }
        final privateKey = _sbString(item['private_key']);
        if (privateKey.isEmpty) {
          unsupported.add('$name（wireguard）：缺少 private_key');
          continue;
        }
        proxy['type'] = 'wireguard';
        proxy['private-key'] = privateKey;
        proxy['udp'] = true;
        final addresses = item['local_address'];
        if (addresses is List) {
          for (final address in addresses) {
            final text = address.toString();
            final ip = text.split('/').first.trim();
            if (ip.contains(':')) {
              proxy['ipv6'] = ip;
            } else if (ip.isNotEmpty) {
              proxy['ip'] = ip;
            }
          }
        }
        Map<String, Object?> convertPeer(Map peer) {
          final converted = <String, Object?>{
            'server': _sbString(peer['address']),
            'port': _sbPort(peer['port']),
            'public-key': _sbString(peer['public_key']),
          };
          final preSharedKey = _sbString(peer['pre_shared_key']);
          if (preSharedKey.isNotEmpty) {
            converted['pre-shared-key'] = preSharedKey;
          }
          final allowedIps = peer['allowed_ips'];
          if (allowedIps is List && allowedIps.isNotEmpty) {
            converted['allowed-ips'] =
                allowedIps.map((e) => e.toString()).toList();
          }
          final reserved = peer['reserved'];
          if (reserved is List && reserved.isNotEmpty) {
            converted['reserved'] =
                reserved.map((e) => _sbPort(e) ?? 0).toList();
          }
          return converted;
        }

        if (peers.length == 1) {
          final peer = convertPeer(peers.first as Map);
          if (_sbString(peer['server']).isEmpty || peer['port'] == null) {
            unsupported.add('$name（wireguard）：peer 缺少地址或端口');
            continue;
          }
          proxy.addAll(peer);
        } else {
          proxy['peers'] = peers
              .whereType<Map>()
              .map(convertPeer)
              .toList(growable: false);
        }
        final mtu = _sbPort(item['mtu']);
        if (mtu != null) proxy['mtu'] = mtu;
      case 'socks':
        if (!requireServerPort()) continue;
        final version = _sbString(item['version']);
        if (version == '4' || version == '4a') {
          unsupported.add('$name（socks）：mihomo 不支持 SOCKS4');
          continue;
        }
        proxy['type'] = 'socks5';
        final username = _sbString(item['username']);
        if (username.isNotEmpty) proxy['username'] = username;
        final password = item['password']?.toString() ?? '';
        if (password.isNotEmpty) proxy['password'] = password;
        proxy['udp'] = true;
      case 'http':
        if (!requireServerPort()) continue;
        proxy['type'] = 'http';
        final username = _sbString(item['username']);
        if (username.isNotEmpty) proxy['username'] = username;
        final password = item['password']?.toString() ?? '';
        if (password.isNotEmpty) proxy['password'] = password;
        _sbApplyTls(proxy, item['tls'], servernameKey: 'sni', setTlsFlag: true);
      case 'ssh':
        if (!requireServerPort()) continue;
        proxy['type'] = 'ssh';
        final user = _sbString(item['user']);
        if (user.isNotEmpty) proxy['username'] = user;
        final password = item['password']?.toString() ?? '';
        if (password.isNotEmpty) proxy['password'] = password;
        final privateKey = _sbString(item['private_key']);
        if (privateKey.isNotEmpty) proxy['private-key'] = privateKey;
        final privateKeyPassphrase = _sbString(item['private_key_passphrase']);
        if (privateKeyPassphrase.isNotEmpty) {
          proxy['private-key-passphrase'] = privateKeyPassphrase;
        }
        final hostKey = item['host_key'];
        if (hostKey is List && hostKey.isNotEmpty) {
          proxy['host-key'] = hostKey.map((e) => e.toString()).toList();
        }
      default:
        unsupported.add('$name（$type）：mihomo 不支持该出站类型');
        continue;
    }

    final detour = _sbString(item['detour']);
    if (detour.isNotEmpty) detours[proxy] = detour;
    proxies.add(proxy);
  }

  // Resolve sing-box detour references into mihomo dialer-proxy, using
  // the tag -> name mapping built above.
  for (final proxy in proxies) {
    final detour = detours[proxy];
    if (detour == null) continue;
    final target = tagToName[detour];
    if (target == null || target == proxy['name']) {
      unsupported.add('${proxy['name']}：detour 指向不存在的出站 $detour');
    } else {
      proxy['dialer-proxy'] = target;
    }
  }

  return (proxies: proxies, skipped: skipped, unsupported: unsupported);
}

/// Convert a sing-box JSON document (top-level `outbounds`) into a
/// mihomo-compatible JSON document. Documents that are not sing-box JSON
/// are returned untouched. Unsupported node types abort the import with
/// an explicit message instead of being silently dropped.
Uint8List normalizeSingBoxSubscription(Uint8List bytes) {
  final String source;
  try {
    source = utf8.decode(bytes).trim();
  } on FormatException {
    return bytes;
  }
  if (!source.startsWith('{')) return bytes;

  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    return bytes;
  }
  if (decoded is! Map || decoded['outbounds'] is! List) return bytes;

  final outbounds = decoded['outbounds'] as List;
  if (outbounds.isEmpty) {
    throw MessageException('sing-box 订阅中没有可导入的出站节点。');
  }
  final result = convertSingBoxOutbounds(outbounds);
  if (result.unsupported.isNotEmpty) {
    throw MessageException(
      'sing-box 订阅包含无法导入的出站，未导入：${result.unsupported.join('；')}。',
    );
  }
  if (result.proxies.isEmpty) {
    throw MessageException(
      'sing-box 订阅中没有可导入的节点出站（已跳过分组/直连等非节点出站 ${result.skipped.length} 个）。',
    );
  }
  return Uint8List.fromList(utf8.encode(jsonEncode({'proxies': result.proxies})));
}

/// One entry of a URI import that was not imported, with the reason.
typedef UriImportSkip = ({String item, String reason});

/// Structured accounting of a share-link / URI-list import: how many
/// proxies were imported per protocol, which entries were skipped and
/// why, and which recognized protocols the bundled core cannot run.
typedef UriImportSummary = ({
  Map<String, int> importedByType,
  List<UriImportSkip> skipped,
  Map<String, int> unsupportedByType,
});

/// The outcome of [analyzeUriImport]: the [UriImportSummary] plus the
/// decoded definitions of every line that did import, in input order.
typedef UriImportAnalysis = ({
  UriImportSummary summary,
  List<({String line, List<Map<String, dynamic>> definitions})> imported,
});

/// Schemes that are well-formed share links but that the bundled mihomo
/// core cannot turn into proxies. They are reported, never imported.
const uriImportUnsupportedSchemes = {'sstp'};

/// The scheme of a share link (the part before `://`), lower-cased, or an
/// empty string when the line has no scheme separator.
String uriLinkScheme(String line) {
  final index = line.indexOf('://');
  return index > 0 ? line.substring(0, index).trim().toLowerCase() : '';
}

/// Splits subscription [content] into candidate share-link lines, or
/// returns null when the content is not a URI list. Accepts the plain
/// form (one link per line) and the base64 form such subscriptions are
/// usually shipped in, mirroring the core converter's own base64 handling
/// (whole buffer, whitespace ignored, failure means it was never base64).
List<String>? extractUriListLines(String content) {
  var text = content.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) {
    final compact = text.replaceAll(RegExp(r'\s+'), '');
    try {
      final decoded = utf8.decode(
        base64.decode(
          base64.normalize(
            compact.replaceAll('-', '+').replaceAll('_', '/'),
          ),
        ),
      );
      if (!decoded.contains('://')) return null;
      text = decoded;
    } on FormatException {
      return null;
    }
  }
  final lines = [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  return lines.any((line) => line.contains('://')) ? lines : null;
}

/// Why the SIP002 `plugin=shadow-tls;...` argument of an ss link cannot
/// be turned into the mihomo `plugin: shadow-tls` configuration, or null
/// when the line carries no shadow-tls plugin or a usable one. The core
/// converter silently drops plugins it does not know, so this check is
/// what keeps a malformed shadow-tls link from importing as a plain ss
/// node that would never connect; the conversion itself happens in the
/// core (`core/share_link.go`), whose parser mirrors these rules.
String? shadowTlsPluginError(String line) {
  if (uriLinkScheme(line) != 'ss') return null;
  final plugin = _sip002PluginValue(line);
  if (plugin == null) return null;
  final tokens = _splitPluginTokens(plugin);
  if (tokens.isEmpty || tokens.first.trim().toLowerCase() != 'shadow-tls') {
    return null;
  }
  const known = {
    'host',
    'password',
    'version',
    'skip-cert-verify',
    'fingerprint',
    'alpn',
    'name-cert-verify',
  };
  final options = <String, String>{};
  for (final token in tokens.skip(1)) {
    if (token.trim().isEmpty) continue;
    final equals = _indexOfUnescaped(token, '=');
    if (equals <= 0) {
      return 'shadow-tls 插件参数格式错误';
    }
    final key = token.substring(0, equals).trim().toLowerCase();
    final value = _unescapePluginValue(token.substring(equals + 1));
    if (!known.contains(key)) {
      return 'shadow-tls 插件参数不支持（$key）';
    }
    if (options.containsKey(key)) {
      return 'shadow-tls 插件参数重复（$key）';
    }
    options[key] = value;
  }
  if ((options['host'] ?? '').isEmpty) {
    return 'shadow-tls 插件缺少 host 参数';
  }
  if ((options['password'] ?? '').isEmpty) {
    return 'shadow-tls 插件缺少 password 参数';
  }
  final version = options['version'];
  if (version != null && !const {'1', '2', '3'}.contains(version.trim())) {
    return 'shadow-tls 插件 version 只支持 1、2、3（$version）';
  }
  final skipCertVerify = options['skip-cert-verify'];
  if (skipCertVerify != null &&
      !const {'true', 'false', '1', '0'}.contains(
        skipCertVerify.trim().toLowerCase(),
      )) {
    return 'shadow-tls 插件 skip-cert-verify 不是布尔值（$skipCertVerify）';
  }
  return null;
}

/// The decoded `plugin` query value of an ss link, or null when it has
/// none. Parsed by hand because the raw SIP002 form separates plugin
/// options with `;`, which query parsers treat as a pair separator and
/// would lose everything after the plugin name.
String? _sip002PluginValue(String line) {
  final hash = line.indexOf('#');
  final body = hash == -1 ? line : line.substring(0, hash);
  final question = body.indexOf('?');
  if (question == -1) return null;
  for (final pair in body.substring(question + 1).split('&')) {
    final equals = pair.indexOf('=');
    if (equals <= 0) continue;
    final String key;
    try {
      key = Uri.decodeQueryComponent(pair.substring(0, equals));
    } on FormatException {
      continue;
    } on ArgumentError {
      continue;
    }
    if (key != 'plugin') continue;
    final raw = pair.substring(equals + 1);
    try {
      return Uri.decodeQueryComponent(raw);
    } on FormatException {
      // An undecodable value that still names shadow-tls must surface as
      // a malformed shadow-tls plugin, not vanish.
      return raw.toLowerCase().contains('shadow-tls')
          ? 'shadow-tls;%invalid-encoding'
          : null;
    } on ArgumentError {
      return raw.toLowerCase().contains('shadow-tls')
          ? 'shadow-tls;%invalid-encoding'
          : null;
    }
  }
  return null;
}

/// Splits a SIP002 plugin argument on unescaped `;`.
List<String> _splitPluginTokens(String plugin) {
  final tokens = <String>[];
  final current = StringBuffer();
  for (var i = 0; i < plugin.length; i++) {
    final char = plugin[i];
    if (char == '\\' && i + 1 < plugin.length) {
      current.write(char);
      current.write(plugin[++i]);
    } else if (char == ';') {
      tokens.add(current.toString());
      current.clear();
    } else {
      current.write(char);
    }
  }
  tokens.add(current.toString());
  return tokens;
}

int _indexOfUnescaped(String text, String char) {
  for (var i = 0; i < text.length; i++) {
    if (text[i] == '\\') {
      i++;
    } else if (text[i] == char) {
      return i;
    }
  }
  return -1;
}

/// SIP002 escapes `;`, `=` and `\` inside plugin option values.
String _unescapePluginValue(String value) {
  final result = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    if (value[i] == '\\' && i + 1 < value.length) {
      result.write(value[++i]);
    } else {
      result.write(value[i]);
    }
  }
  return result.toString();
}

/// Accounts for one URI import attempt. Lines whose scheme the core
/// cannot run (see [uriImportUnsupportedSchemes]) and lines with no
/// scheme are classified here and never reach [decode], which is the
/// core share-link converter and is called once with the remaining
/// lines; its per-line results decide imported versus skipped.
Future<UriImportAnalysis> analyzeUriImport(
  List<String> lines,
  Future<List<List<Map<String, dynamic>>>> Function(List<String> lines)
  decode,
) async {
  final importedByType = <String, int>{};
  final unsupportedByType = <String, int>{};
  final imported =
      <({String line, List<Map<String, dynamic>> definitions})>[];
  // Skips are keyed by input position so the report lists them in the
  // order the user pasted them, not in classification order.
  final skipByIndex = <int, UriImportSkip>{};
  final decodable = <String>[];
  final decodableIndexes = <int>[];
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty) continue;
    final scheme = uriLinkScheme(line);
    if (scheme.isEmpty) {
      skipByIndex[index] = (item: line, reason: '不是节点链接');
      continue;
    }
    if (uriImportUnsupportedSchemes.contains(scheme)) {
      unsupportedByType.update(scheme, (value) => value + 1, ifAbsent: () => 1);
      continue;
    }
    final pluginError = shadowTlsPluginError(line);
    if (pluginError != null) {
      skipByIndex[index] = (item: line, reason: pluginError);
      continue;
    }
    decodable.add(line);
    decodableIndexes.add(index);
  }
  if (decodable.isNotEmpty) {
    final decoded = await decode(decodable);
    for (var index = 0; index < decodable.length; index++) {
      final definitions = index < decoded.length
          ? decoded[index]
          : const <Map<String, dynamic>>[];
      if (definitions.isEmpty) {
        skipByIndex[decodableIndexes[index]] = (
          item: decodable[index],
          reason: '无法解析出节点',
        );
        continue;
      }
      imported.add((line: decodable[index], definitions: definitions));
      for (final definition in definitions) {
        final type = (definition['type'] ?? '').toString();
        final key = type.isEmpty ? uriLinkScheme(decodable[index]) : type;
        importedByType.update(key, (value) => value + 1, ifAbsent: () => 1);
      }
    }
  }
  final skipped = [
    for (final index in skipByIndex.keys.toList()..sort())
      skipByIndex[index]!,
  ];
  return (
    summary: (
      importedByType: importedByType,
      skipped: skipped,
      unsupportedByType: unsupportedByType,
    ),
    imported: imported,
  );
}

/// The total number of proxies a [UriImportSummary] accounts as imported.
int uriImportTotal(UriImportSummary summary) =>
    summary.importedByType.values.fold(0, (total, count) => total + count);

/// Whether a [UriImportSummary] has anything worth showing the user
/// beyond the imported proxies themselves.
bool uriImportHasIssues(UriImportSummary summary) =>
    summary.skipped.isNotEmpty || summary.unsupportedByType.isNotEmpty;

/// A one-paragraph, user-facing rendering of a [UriImportSummary].
String describeUriImportSummary(UriImportSummary summary) {
  final parts = <String>[];
  final total = uriImportTotal(summary);
  if (total > 0) {
    final byType = summary.importedByType.entries
        .map((entry) => '${entry.key} ×${entry.value}')
        .join('、');
    parts.add('成功导入 $total 个节点（$byType）');
  }
  if (summary.skipped.isNotEmpty) {
    final items = summary.skipped
        .map((skip) => '${skip.item}（${skip.reason}）')
        .join('；');
    parts.add('跳过 ${summary.skipped.length} 条：$items');
  }
  if (summary.unsupportedByType.isNotEmpty) {
    final items = summary.unsupportedByType.entries
        .map((entry) => '${entry.key.toUpperCase()} ×${entry.value}')
        .join('、');
    parts.add('已识别但内核不支持：$items，未写入配置');
  }
  return parts.isEmpty ? '没有可导入的链接' : parts.join('；');
}

/// Whether [link] is a plaintext HTTP subscription URL. Such links are
/// imported once, after a warning, and are never stored as auto-updating
/// URL profiles.
bool isInsecureHttpUrl(String link) => link.webUri?.scheme == 'http';

/// Identity of a leaf proxy endpoint: the fields that make two entries
/// the same node even when a subscription update renames it. Returns
/// null when the entry does not carry enough information to identify
/// it (groups, incomplete entries).
String? proxyEndpointIdentity(Map proxy) {
  final type = proxy['type'];
  final server = proxy['server'];
  final port = proxy['port'];
  if (type is! String || type.isEmpty) return null;
  if (server is! String || server.isEmpty) return null;
  if (port == null) return null;
  final secret =
      proxy['password'] ?? proxy['uuid'] ?? proxy['private-key'] ?? '';
  return '$type|$server|$port|$secret';
}

typedef SelectionReconcileResult = ({
  Map<String, String> selectedMap,
  List<String> remapped,
  List<String> dropped,
});

/// Reconciles persisted group selections with a refreshed profile
/// config. A pick survives when its node is still a member of the
/// group; when the node was renamed but an endpoint-identical node is
/// a member, the pick follows it to the new name; when the node (or
/// the group itself) is gone, the pick is dropped so the group falls
/// back to automatic selection. Groups fed by proxy providers cannot
/// be verified this way and keep their picks, as do groups unknown to
/// both configs (built-ins). Without both configs nothing is touched.
SelectionReconcileResult reconcileSelections({
  required Map<String, String> selectedMap,
  required Map<String, dynamic>? oldConfig,
  required Map<String, dynamic>? newConfig,
}) {
  final kept = Map<String, String>.from(selectedMap);
  final remapped = <String>[];
  final dropped = <String>[];
  if (oldConfig == null || newConfig == null) {
    return (selectedMap: kept, remapped: remapped, dropped: dropped);
  }
  final oldGroups = _configGroups(oldConfig);
  final newGroups = _configGroups(newConfig);
  final oldProxies = _configProxies(oldConfig);
  final newProxies = _configProxies(newConfig);
  for (final entry in selectedMap.entries) {
    final group = entry.key;
    final pick = entry.value;
    if (pick.isEmpty) continue;
    final oldGroup = oldGroups[group];
    final newGroup = newGroups[group];
    if (oldGroup == null && newGroup == null) continue;
    if (newGroup == null) {
      kept.remove(group);
      dropped.add(group);
      continue;
    }
    final use = newGroup['use'];
    if (use is List && use.isNotEmpty) continue;
    final members = newGroup['proxies'];
    if (members is! List) continue;
    final memberNames = members.whereType<String>().toSet();
    if (memberNames.contains(pick)) continue;
    final oldLeaf = oldProxies[pick];
    final identity = oldLeaf == null ? null : proxyEndpointIdentity(oldLeaf);
    String? renamed;
    if (identity != null) {
      for (final candidate in newProxies.entries) {
        if (!memberNames.contains(candidate.key)) continue;
        if (proxyEndpointIdentity(candidate.value) == identity) {
          renamed = candidate.key;
          break;
        }
      }
    }
    if (renamed != null) {
      kept[group] = renamed;
      remapped.add(group);
    } else {
      kept.remove(group);
      dropped.add(group);
    }
  }
  return (selectedMap: kept, remapped: remapped, dropped: dropped);
}

Map<String, Map> _configGroups(Map<String, dynamic> config) {
  final groups = <String, Map>{};
  final list = config['proxy-groups'];
  if (list is List) {
    for (final group in list) {
      if (group is Map && group['name'] is String) {
        groups[group['name'] as String] = group;
      }
    }
  }
  return groups;
}

Map<String, Map> _configProxies(Map<String, dynamic> config) {
  final proxies = <String, Map>{};
  final list = config['proxies'];
  if (list is List) {
    for (final proxy in list) {
      if (proxy is Map && proxy['name'] is String) {
        proxies[proxy['name'] as String] = proxy;
      }
    }
  }
  return proxies;
}

@freezed
abstract class SubscriptionInfo with _$SubscriptionInfo {
  const factory SubscriptionInfo({
    @Default(0) int upload,
    @Default(0) int download,
    @Default(0) int total,
    @Default(0) int expire,
  }) = _SubscriptionInfo;

  factory SubscriptionInfo.fromJson(Map<String, Object?> json) =>
      _$SubscriptionInfoFromJson(json);

  factory SubscriptionInfo.formHString(String? info) {
    if (info == null) return const SubscriptionInfo();
    final Map<String, int> map = {};
    for (final field in info.split(';')) {
      final separator = field.indexOf('=');
      if (separator == -1) continue;
      final value = _parseCount(field.substring(separator + 1).trim());
      if (value != null) {
        map[field.substring(0, separator).trim().toLowerCase()] = value;
      }
    }
    return SubscriptionInfo(
      upload: map['upload'] ?? 0,
      download: map['download'] ?? 0,
      total: map['total'] ?? 0,
      expire: map['expire'] ?? 0,
    );
  }

  static int? _parseCount(String value) {
    final count = int.tryParse(value);
    if (count != null) return count;
    final decimal = double.tryParse(value);
    return decimal != null && decimal.isFinite ? decimal.truncate() : null;
  }
}

extension SubscriptionInfoExt on SubscriptionInfo {
  double? get usage =>
      total > 0 ? ((upload + download) / total).clamp(0.0, 1.0) : null;

  DateTime? get expireDate =>
      expire > 0 ? DateTime.fromMillisecondsSinceEpoch(expire * 1000) : null;
}

@freezed
abstract class Profile with _$Profile {
  const factory Profile({
    required int id,
    @Default(ProfileType.file) ProfileType type,
    @Default('') String label,
    String? currentGroupName,
    @Default('') String url,
    @Default('') String ageSecretKey,
    DateTime? lastUpdateDate,
    required Duration autoUpdateDuration,
    SubscriptionInfo? subscriptionInfo,
    @Default(true) bool autoUpdate,
    @Default({}) Map<String, String> selectedMap,
    @Default({}) Set<String> unfoldSet,
    int? scriptId,
    @Default({}) Map<String, String> exitTargets,
    int? order,
    @Default(ProfileOverrides())
    @JsonKey(fromJson: ProfileOverrides.safeFromJson)
    ProfileOverrides overrides,
  }) = _Profile;

  factory Profile.fromJson(Map<String, Object?> json) =>
      _$ProfileFromJson(json);

  factory Profile.normal({String? label, String url = ''}) {
    final id = snowflake.id;
    return Profile(
      type: url.isEmpty ? ProfileType.file : ProfileType.url,
      label: label ?? '',
      url: url,
      id: id,
      autoUpdateDuration: defaultUpdateDuration,
    );
  }

  factory Profile.custom({String? label}) {
    return Profile(
      id: snowflake.id,
      type: ProfileType.custom,
      label: label ?? '',
      lastUpdateDate: DateTime.now(),
      autoUpdate: false,
      autoUpdateDuration: defaultUpdateDuration,
    );
  }
}

/// A profile leaving out one of the global rules its extension would add.
@freezed
abstract class DisabledRule with _$DisabledRule {
  const factory DisabledRule({required int profileId, required int ruleId}) =
      _DisabledRule;
}

extension ProfilesExt on List<Profile> {
  Profile? getProfile(int? profileId) {
    final index = indexWhere((profile) => profile.id == profileId);
    return index == -1 ? null : this[index];
  }

  Profile optimizeLabel(Profile profile) {
    return profile.copyWith(
      label: uniqueLabelFor(
        profile.label,
        fallback: profile.defaultLabel,
        taken: (label) =>
            any((item) => item.label == label && item.id != profile.id),
      ),
    );
  }
}

extension ProfileExtension on Profile {
  bool get realAutoUpdate => type == ProfileType.url && autoUpdate;

  String get realLabel => label.takeFirstValid([defaultLabel]);

  String get defaultLabel => url.webUri?.host ?? id.toString();

  String get fileName => '$id.yaml';

  String get exportFileName {
    final label = realLabel;
    final lower = label.toLowerCase();
    if (lower.endsWith('.yaml') || lower.endsWith('.yml')) {
      return label;
    }
    return '$label.yaml';
  }

  String get updatingKey => 'profile_$id';

  Future<Profile?> checkAndUpdateAndCopy({
    required ValidateConfig validate,
  }) async {
    if (type != ProfileType.url) {
      return null;
    }
    final mFile = await _getFile(false);
    if (await mFile.exists()) {
      return null;
    }
    return update(validate: validate);
  }

  Future<File> _getFile([bool autoCreate = true]) async {
    final path = await appPath.getProfilePath(id.toString());
    final file = File(path);
    final isExists = await file.exists();
    if (!isExists && autoCreate) {
      return file.create(recursive: true);
    }
    return file;
  }

  Future<File> get file async {
    return _getFile();
  }

  Future<Profile> update({required ValidateConfig validate}) async {
    final response = await request.getFileResponseForUrl(url);
    final disposition = response.headers.value('content-disposition');
    final userinfo = response.headers.value('subscription-userinfo');
    return copyWith(
      label: label.takeFirstValid([
        getFileNameForDisposition(disposition),
        defaultLabel,
      ]),
      subscriptionInfo: SubscriptionInfo.formHString(userinfo),
    ).saveFile(
      decompressUnlabeled(response.data ?? Uint8List(0)),
      validate: validate,
    );
  }

  Future<Profile> saveFile(
    Uint8List bytes, {
    required ValidateConfig validate,
  }) async {
    final normalizedBytes = normalizeSingBoxSubscription(
      normalizeSip008Subscription(bytes),
    );
    final path = await appPath.tempFilePath;
    final tempFile = File(path);
    await tempFile.safeWriteAsBytes(normalizedBytes);
    if (await validate(path, ageSecretKey) case final issue?) {
      throw MessageException(issue);
    }
    final mFile = await file;
    await tempFile.copy(mFile.path);
    await tempFile.safeDelete();
    return copyWith(lastUpdateDate: DateTime.now());
  }
}
