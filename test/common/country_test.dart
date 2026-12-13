import 'dart:typed_data';

import 'package:fl_clash/common/country.dart';
import 'package:test/test.dart';

Uint8List buildDb(List<(int, int, String)> entries) {
  final bytes = BytesBuilder();
  bytes.add([0x4C, 0x43, 0x49, 0x50, 1]);
  final count = ByteData(4)..setUint32(0, entries.length, Endian.little);
  bytes.add(count.buffer.asUint8List());
  for (final (start, end, code) in entries) {
    final entry = ByteData(10)
      ..setUint32(0, start, Endian.little)
      ..setUint32(4, end, Endian.little)
      ..setUint8(8, code.codeUnitAt(0))
      ..setUint8(9, code.codeUnitAt(1));
    bytes.add(entry.buffer.asUint8List());
  }
  return bytes.toBytes();
}

int ip(String text) => ipv4ValueOf(text)!;

void main() {
  group('countryCodeFromName', () {
    test('reads a flag emoji', () {
      expect(countryCodeFromName('🇯🇵 日本东京 01'), 'JP');
      expect(countryCodeFromName('xx 🇺🇸 US'), 'US');
    });

    test('reads English and Chinese country names', () {
      expect(countryCodeFromName('Tokyo Japan'), 'JP');
      expect(countryCodeFromName('香港 01'), 'HK');
      expect(countryCodeFromName('United States Los Angeles'), 'US');
      expect(countryCodeFromName('新加坡 SG'), 'SG');
    });

    test('prefers Indonesia over India', () {
      expect(countryCodeFromName('Indonesia Jakarta'), 'ID');
      expect(countryCodeFromName('India Mumbai'), 'IN');
    });

    test('reads a standalone uppercase code token', () {
      expect(countryCodeFromName('US-01'), 'US');
      expect(countryCodeFromName('[HK] premium'), 'HK');
      expect(countryCodeFromName('node-123'), isNull);
      expect(countryCodeFromName('Premium Line'), isNull);
    });
  });

  group('countryFlagEmoji and countryLabel', () {
    test('builds flags from codes', () {
      expect(countryFlagEmoji('JP'), '🇯🇵');
      expect(countryFlagEmoji('us'), '🇺🇸');
      expect(countryFlagEmoji('XX'), '🌐');
      expect(countryFlagEmoji(''), '🌐');
    });

    test('labels known codes with Chinese names', () {
      expect(countryLabel('JP'), '🇯🇵 日本');
      expect(countryLabel('AQ'), '🇦🇶 AQ');
    });
  });

  group('ipv4ValueOf', () {
    test('parses dotted quads', () {
      expect(ipv4ValueOf('0.0.0.0'), 0);
      expect(ipv4ValueOf('255.255.255.255'), 4294967295);
      expect(ipv4ValueOf('8.8.8.8'), 134744072);
    });

    test('rejects non-literals', () {
      expect(ipv4ValueOf('example.com'), isNull);
      expect(ipv4ValueOf('1.2.3'), isNull);
      expect(ipv4ValueOf('1.2.3.256'), isNull);
      expect(ipv4ValueOf('::1'), isNull);
    });
  });

  group('GeoIpCountryDb', () {
    final db = GeoIpCountryDb.parse(
      buildDb([
        (ip('1.0.0.0'), ip('1.0.0.255'), 'AU'),
        (ip('8.8.8.0'), ip('8.8.8.255'), 'US'),
        (ip('223.5.5.0'), ip('223.5.5.255'), 'CN'),
      ]),
    );

    test('looks up range members including the edges', () {
      expect(db.entryCount, 3);
      expect(db.lookup('1.0.0.0'), 'AU');
      expect(db.lookup('1.0.0.200'), 'AU');
      expect(db.lookup('8.8.8.8'), 'US');
      expect(db.lookup('223.5.5.5'), 'CN');
    });

    test('misses outside the ranges and for hostnames', () {
      expect(db.lookup('2.0.0.1'), isNull);
      expect(db.lookup('example.com'), isNull);
    });

    test('rejects foreign or truncated data', () {
      expect(() => GeoIpCountryDb.parse(Uint8List(0)), throwsFormatException);
      expect(
        () => GeoIpCountryDb.parse(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
    });
  });

  group('countryCodeForProxy', () {
    final db = GeoIpCountryDb.parse(
      buildDb([(ip('8.8.8.0'), ip('8.8.8.255'), 'US')]),
    );

    test('the name wins over GeoIP', () {
      expect(
        countryCodeForProxy(
          {'name': '🇯🇵 东京', 'server': '8.8.8.8'},
          geoIp: db,
        ),
        'JP',
      );
    });

    test('falls back to GeoIP for unnamed IP nodes', () {
      expect(
        countryCodeForProxy({'name': 'node-1', 'server': '8.8.8.8'}, geoIp: db),
        'US',
      );
    });

    test('returns null for domain servers without a name hint', () {
      expect(
        countryCodeForProxy(
          {'name': 'node-1', 'server': 'cdn.example.com'},
          geoIp: db,
        ),
        isNull,
      );
    });
  });

  group('proxyServerByName and countryCodeForNodeName', () {
    final db = GeoIpCountryDb.parse(
      buildDb([
        (ip('8.8.8.0'), ip('8.8.8.255'), 'US'),
        (ip('1.0.0.0'), ip('1.0.0.255'), 'AU'),
        (ip('192.168.0.0'), ip('192.168.255.255'), 'CN'),
      ]),
    );
    final config = <String, dynamic>{
      'proxies': [
        {'name': 'node-1', 'type': 'ss', 'server': '8.8.8.8'},
        {'name': '🇯🇵 东京', 'type': 'ss', 'server': '8.8.8.8'},
        {'name': 'dup', 'type': 'ss', 'server': '8.8.8.8'},
        {'name': 'dup', 'type': 'trojan', 'server': '1.0.0.1'},
        {'name': 'lan', 'type': 'ss', 'server': '192.168.1.1'},
        {'name': 'v6', 'type': 'ss', 'server': '2001:db8::1'},
        {'name': 'domain', 'type': 'ss', 'server': 'cdn.example.com'},
        {'name': '', 'type': 'ss', 'server': '8.8.8.8'},
        {'name': 'no-server', 'type': 'ss'},
        'not-a-map',
      ],
      'proxy-providers': {
        'sub': {'type': 'http', 'url': 'https://example.com/sub'},
      },
    };

    test('maps own proxies by name and drops ambiguous duplicates', () {
      final map = proxyServerByName(config);
      expect(map['node-1'], '8.8.8.8');
      expect(map.containsKey('dup'), isFalse);
      expect(map.containsKey(''), isFalse);
      expect(map.containsKey('no-server'), isFalse);
      expect(proxyServerByName(const {}), isEmpty);
      expect(proxyServerByName(const {'proxies': 'nope'}), isEmpty);
    });

    test('pure-IP node gets its GeoIP country', () {
      expect(
        countryCodeForNodeName(
          'node-1',
          serverByName: proxyServerByName(config),
          geoIp: db,
        ),
        'US',
      );
    });

    test('a country in the name is never overridden by GeoIP', () {
      expect(
        countryCodeForNodeName(
          '🇯🇵 东京',
          serverByName: proxyServerByName(config),
          geoIp: db,
        ),
        'JP',
      );
    });

    test('duplicate, private, IPv6, domain and unknown nodes stay blank', () {
      final map = proxyServerByName(config);
      for (final name in ['dup', 'lan', 'v6', 'domain', 'missing']) {
        expect(
          countryCodeForNodeName(name, serverByName: map, geoIp: db),
          isNull,
          reason: name,
        );
      }
      expect(db.lookup('192.168.1.1'), isNull);
      expect(db.lookup('10.0.0.1'), isNull);
      expect(db.lookup('127.0.0.1'), isNull);
    });
  });
}
