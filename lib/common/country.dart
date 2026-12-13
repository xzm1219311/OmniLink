import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// LinkChain stage 4: offline country/region resolution for proxy nodes.
///
/// Resolution order (per the stage 4 spec): a flag emoji or country code
/// or country name carried by the node name wins; otherwise the server
/// IPv4 is looked up in the GeoIP range table bundled in the APK
/// (`assets/data/linkchain_geoip.bin`, generated from the same MetaCubeX
/// geoip data the core ships). Nothing here touches the network.

/// Every ISO 3166-1 alpha-2 code, packed two letters at a time.
const _isoAlpha2Packed =
    'ADAEAFAGAIALAMAOAQARASATAUAWAXAZBABBBDBEBFBGBHBIBJBLBMBNBOBQBRBSBTBVBWBYBZCA'
    'CCCDCFCGCHCICKCLCMCNCOCRCUCVCWCXCYCZDEDJDKDMDODZECEEEGEHERESETFIFJFKFMFOFRGA'
    'GBGDGEGFGGGHGIGLGMGNGPGQGRGSGTGUGWGYHKHMHNHRHTHUIDIEILIMINIOIQIRISITJEJMJOJP'
    'KEKGKHKIKMKNKPKRKWKYKZLALBLCLILKLRLSLTLULVLYMAMCMDMEMFMGMHMKMLMMMNMOMPMQMRMS'
    'MTMUMVMWMXMYMZNANCNENFNGNINLNONPNRNUNZOMPAPEPFPGPHPKPLPMPNPRPSPTPWPYQARERORS'
    'RURWSASBSCSDSESGSHSISJSKSLSMSNSOSRSSSTSVSXSYSZTCTDTFTGTHTJTKTLTMTNTOTRTTTVTW'
    'TZUAUGUMUSUYUZVAVCVEVGVIVNVUWFWSYEYTZAZMZW';

final Set<String> _isoAlpha2 = {
  for (var i = 0; i + 1 < _isoAlpha2Packed.length; i += 2)
    _isoAlpha2Packed.substring(i, i + 2),
};

/// Whether [code] is a two-letter ISO country code.
bool isIsoCountryCode(String code) => _isoAlpha2.contains(code);

/// The flag emoji for an ISO country [code], or the globe when the code
/// is not a real country code.
String countryFlagEmoji(String code) {
  final upper = code.toUpperCase();
  if (upper.length != 2 || !isIsoCountryCode(upper)) return '🌐';
  return String.fromCharCodes([
    upper.codeUnitAt(0) - 65 + 0x1F1E6,
    upper.codeUnitAt(1) - 65 + 0x1F1E6,
  ]);
}

/// Country name fragments (English and Chinese) mapped to ISO codes.
/// Longer fragments are matched first so that, for example, Indonesia
/// wins over India.
const _countryNameFragments = <String, String>{
  'united states': 'US',
  'america': 'US',
  '美国': 'US',
  'hong kong': 'HK',
  '香港': 'HK',
  'taiwan': 'TW',
  '台湾': 'TW',
  '台灣': 'TW',
  'japan': 'JP',
  '日本': 'JP',
  'korea': 'KR',
  '韩国': 'KR',
  '韓國': 'KR',
  'singapore': 'SG',
  '新加坡': 'SG',
  'united kingdom': 'GB',
  'britain': 'GB',
  '英国': 'GB',
  '英國': 'GB',
  'germany': 'DE',
  '德国': 'DE',
  '德國': 'DE',
  'france': 'FR',
  '法国': 'FR',
  '法國': 'FR',
  'canada': 'CA',
  '加拿大': 'CA',
  'australia': 'AU',
  '澳大利亚': 'AU',
  '澳洲': 'AU',
  'russia': 'RU',
  '俄罗斯': 'RU',
  '俄羅斯': 'RU',
  'indonesia': 'ID',
  '印度尼西亚': 'ID',
  '印尼': 'ID',
  'india': 'IN',
  '印度': 'IN',
  'netherlands': 'NL',
  '荷兰': 'NL',
  '荷蘭': 'NL',
  'turkey': 'TR',
  '土耳其': 'TR',
  'vietnam': 'VN',
  '越南': 'VN',
  'thailand': 'TH',
  '泰国': 'TH',
  '泰國': 'TH',
  'malaysia': 'MY',
  '马来西亚': 'MY',
  'philippines': 'PH',
  '菲律宾': 'PH',
  'brazil': 'BR',
  '巴西': 'BR',
  'argentina': 'AR',
  '阿根廷': 'AR',
  'mexico': 'MX',
  '墨西哥': 'MX',
  'spain': 'ES',
  '西班牙': 'ES',
  'italy': 'IT',
  '意大利': 'IT',
  '義大利': 'IT',
  'switzerland': 'CH',
  '瑞士': 'CH',
  'sweden': 'SE',
  '瑞典': 'SE',
  'norway': 'NO',
  '挪威': 'NO',
  'finland': 'FI',
  '芬兰': 'FI',
  '芬蘭': 'FI',
  'denmark': 'DK',
  '丹麦': 'DK',
  '丹麥': 'DK',
  'poland': 'PL',
  '波兰': 'PL',
  '波蘭': 'PL',
  'ukraine': 'UA',
  '乌克兰': 'UA',
  '烏克蘭': 'UA',
  'israel': 'IL',
  '以色列': 'IL',
  'egypt': 'EG',
  '埃及': 'EG',
  'nigeria': 'NG',
  '尼日利亚': 'NG',
  'south africa': 'ZA',
  '南非': 'ZA',
  'chile': 'CL',
  '智利': 'CL',
  'colombia': 'CO',
  '哥伦比亚': 'CO',
  'peru': 'PE',
  '秘鲁': 'PE',
  '秘魯': 'PE',
  'kazakhstan': 'KZ',
  '哈萨克斯坦': 'KZ',
  'pakistan': 'PK',
  '巴基斯坦': 'PK',
  'myanmar': 'MM',
  '缅甸': 'MM',
  '緬甸': 'MM',
  'cambodia': 'KH',
  '柬埔寨': 'KH',
  'laos': 'LA',
  '老挝': 'LA',
  'mongolia': 'MN',
  '蒙古': 'MN',
  'new zealand': 'NZ',
  '新西兰': 'NZ',
  'ireland': 'IE',
  '爱尔兰': 'IE',
  '愛爾蘭': 'IE',
  'austria': 'AT',
  '奥地利': 'AT',
  '奧地利': 'AT',
  'belgium': 'BE',
  '比利时': 'BE',
  'czech': 'CZ',
  '捷克': 'CZ',
  'hungary': 'HU',
  '匈牙利': 'HU',
  'romania': 'RO',
  '罗马尼亚': 'RO',
  'bulgaria': 'BG',
  '保加利亚': 'BG',
  'greece': 'GR',
  '希腊': 'GR',
  '希臘': 'GR',
  'portugal': 'PT',
  '葡萄牙': 'PT',
  'iceland': 'IS',
  '冰岛': 'IS',
  '冰島': 'IS',
  'iran': 'IR',
  '伊朗': 'IR',
  'saudi': 'SA',
  '沙特': 'SA',
  'emirates': 'AE',
  '阿联酋': 'AE',
  '阿聯酋': 'AE',
  'qatar': 'QA',
  '卡塔尔': 'QA',
  'cyprus': 'CY',
  '塞浦路斯': 'CY',
  'china': 'CN',
  '中国': 'CN',
  '中國': 'CN',
  'macau': 'MO',
  '澳门': 'MO',
  '澳門': 'MO',
};

final _nameFragmentsByLength = _countryNameFragments.entries.toList()
  ..sort((a, b) => b.key.length.compareTo(a.key.length));

/// The country code a node [name] itself declares: a flag emoji first,
/// then a known country name fragment, then a standalone two-letter
/// uppercase token that is a real ISO code (as in `US-01` or `[HK] x`).
String? countryCodeFromName(String name) {
  final runes = name.runes.toList();
  for (var i = 0; i + 1 < runes.length; i++) {
    final first = runes[i];
    final second = runes[i + 1];
    if (first >= 0x1F1E6 &&
        first <= 0x1F1FF &&
        second >= 0x1F1E6 &&
        second <= 0x1F1FF) {
      return String.fromCharCodes([
        first - 0x1F1E6 + 65,
        second - 0x1F1E6 + 65,
      ]);
    }
  }
  final lower = name.toLowerCase();
  for (final entry in _nameFragmentsByLength) {
    if (lower.contains(entry.key)) return entry.value;
  }
  for (final token in name.split(RegExp(r'[^A-Za-z]+'))) {
    if (token.length == 2 &&
        token == token.toUpperCase() &&
        isIsoCountryCode(token)) {
      return token;
    }
  }
  return null;
}

/// Parses a dotted-quad IPv4 literal into its 32-bit value, or null
/// when [host] is not one (hostnames, IPv6, malformed input).
int? ipv4ValueOf(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return null;
  var value = 0;
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) return null;
    final octet = int.tryParse(part);
    if (octet == null || octet < 0 || octet > 255) return null;
    value = value * 256 + octet;
  }
  return value;
}

/// The bundled offline IPv4 country range table. Binary format:
/// magic `LCIP`, one version byte, a little-endian u32 entry count,
/// then per entry a little-endian u32 start, u32 end and the two ASCII
/// letters of the ISO country code. Entries are sorted by start and do
/// not overlap, so a lookup is a binary search.
class GeoIpCountryDb {
  GeoIpCountryDb._(this._data, this._count);

  factory GeoIpCountryDb.parse(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    if (bytes.length < 9 ||
        bytes[0] != 0x4C || // L
        bytes[1] != 0x43 || // C
        bytes[2] != 0x49 || // I
        bytes[3] != 0x50 || // P
        bytes[4] != 1) {
      throw const FormatException('not a LinkChain GeoIP table');
    }
    final count = view.getUint32(5, Endian.little);
    if (bytes.length < 9 + count * 10) {
      throw const FormatException('truncated LinkChain GeoIP table');
    }
    return GeoIpCountryDb._(bytes, count);
  }

  static const assetPath = 'assets/data/linkchain_geoip.bin';

  final Uint8List _data;
  final int _count;

  int get entryCount => _count;

  int _startAt(int index) =>
      ByteData.sublistView(_data, 9 + index * 10).getUint32(0, Endian.little);

  int _endAt(int index) =>
      ByteData.sublistView(_data, 9 + index * 10 + 4)
          .getUint32(0, Endian.little);

  String _codeAt(int index) {
    final offset = 9 + index * 10 + 8;
    return String.fromCharCodes([_data[offset], _data[offset + 1]]);
  }

  /// The ISO country code owning [ip] (a dotted-quad literal), or null.
  /// Private, loopback, link-local and other non-routable addresses have
  /// no country even if a range table happened to cover them.
  String? lookup(String ip) {
    final value = ipv4ValueOf(ip);
    if (value == null || _isNonRoutableIpv4(value)) return null;
    var low = 0;
    var high = _count - 1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (value < _startAt(mid)) {
        high = mid - 1;
      } else if (value > _endAt(mid)) {
        low = mid + 1;
      } else {
        return _codeAt(mid);
      }
    }
    return null;
  }
}

Future<GeoIpCountryDb?>? _sharedDbLoad;

/// Loads the bundled GeoIP table once and shares it; concurrent callers
/// await the same load instead of reading a half-loaded null. Returns
/// null when the asset cannot be read (name-based resolution still
/// works).
Future<GeoIpCountryDb?> loadGeoIpCountryDb() {
  return _sharedDbLoad ??= () async {
    try {
      final data = await rootBundle.load(GeoIpCountryDb.assetPath);
      return GeoIpCountryDb.parse(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }();
}

bool _isNonRoutableIpv4(int value) {
  final a = value >> 24;
  final b = (value >> 16) & 0xFF;
  return a == 0 ||
      a == 10 ||
      a == 127 ||
      (a == 100 && b >= 64 && b <= 127) ||
      (a == 169 && b == 254) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      a >= 224;
}

/// The `name -> server` map of a profile config's own `proxies:` list.
/// A name carried by more than one entry is dropped entirely: the card
/// for that name cannot tell which entry it is, so it shows no GeoIP
/// country rather than a possibly wrong one. Proxy-provider nodes are
/// not in this list at all, so they never enter the map.
Map<String, String> proxyServerByName(Map<String, dynamic> config) {
  final proxies = config['proxies'];
  if (proxies is! List) return const {};
  final servers = <String, String>{};
  final ambiguous = <String>{};
  for (final entry in proxies) {
    if (entry is! Map) continue;
    final name = entry['name']?.toString() ?? '';
    final server = entry['server']?.toString().trim() ?? '';
    if (name.isEmpty || server.isEmpty) continue;
    if (servers.containsKey(name) || ambiguous.contains(name)) {
      servers.remove(name);
      ambiguous.add(name);
    } else {
      servers[name] = server;
    }
  }
  return servers;
}

/// The country code for a node card: what the [name] itself declares
/// wins; otherwise the offline GeoIP result for the node's server, when
/// [serverByName] (see [proxyServerByName]) knows it and it is an IPv4
/// literal. Null when neither knows.
String? countryCodeForNodeName(
  String name, {
  required Map<String, String> serverByName,
  GeoIpCountryDb? geoIp,
}) {
  final fromName = countryCodeFromName(name);
  if (fromName != null) return fromName;
  final server = serverByName[name];
  if (server == null || geoIp == null) return null;
  return geoIp.lookup(server);
}

/// The country code of a proxy definition: what its name declares, or
/// the offline GeoIP result for an IPv4 server. Null when neither knows.
String? countryCodeForProxy(
  Map<String, dynamic> proxy, {
  GeoIpCountryDb? geoIp,
}) {
  final fromName = countryCodeFromName(proxy['name']?.toString() ?? '');
  if (fromName != null) return fromName;
  final server = proxy['server']?.toString() ?? '';
  if (server.isEmpty || geoIp == null) return null;
  return geoIp.lookup(server);
}

/// Chinese display names for the codes node pools most often carry;
/// anything else falls back to the code itself.
const _countryDisplayNames = <String, String>{
  'US': '美国',
  'CN': '中国',
  'HK': '香港',
  'TW': '台湾',
  'MO': '澳门',
  'JP': '日本',
  'KR': '韩国',
  'SG': '新加坡',
  'GB': '英国',
  'DE': '德国',
  'FR': '法国',
  'CA': '加拿大',
  'AU': '澳大利亚',
  'RU': '俄罗斯',
  'IN': '印度',
  'ID': '印度尼西亚',
  'NL': '荷兰',
  'TR': '土耳其',
  'VN': '越南',
  'TH': '泰国',
  'MY': '马来西亚',
  'PH': '菲律宾',
  'BR': '巴西',
  'AR': '阿根廷',
  'MX': '墨西哥',
  'ES': '西班牙',
  'IT': '意大利',
  'CH': '瑞士',
  'SE': '瑞典',
  'NO': '挪威',
  'FI': '芬兰',
  'DK': '丹麦',
  'PL': '波兰',
  'UA': '乌克兰',
  'IL': '以色列',
  'EG': '埃及',
  'NG': '尼日利亚',
  'ZA': '南非',
  'CL': '智利',
  'CO': '哥伦比亚',
  'PE': '秘鲁',
  'KZ': '哈萨克斯坦',
  'PK': '巴基斯坦',
  'MM': '缅甸',
  'KH': '柬埔寨',
  'LA': '老挝',
  'MN': '蒙古',
  'NZ': '新西兰',
  'IE': '爱尔兰',
  'AT': '奥地利',
  'BE': '比利时',
  'CZ': '捷克',
  'HU': '匈牙利',
  'RO': '罗马尼亚',
  'BG': '保加利亚',
  'GR': '希腊',
  'PT': '葡萄牙',
  'IS': '冰岛',
  'IR': '伊朗',
  'SA': '沙特阿拉伯',
  'AE': '阿联酋',
  'QA': '卡塔尔',
  'CY': '塞浦路斯',
};

/// `🇯🇵 日本` style label for a country [code].
String countryLabel(String code) {
  final name = _countryDisplayNames[code.toUpperCase()];
  return name == null
      ? '${countryFlagEmoji(code)} ${code.toUpperCase()}'
      : '${countryFlagEmoji(code)} $name';
}
