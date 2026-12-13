import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('extractUriListLines', () {
    test('splits a plain URI list and drops blank lines', () {
      final lines = extractUriListLines(
        'ss://a@one.example:8388#one\n\n  vless://u@two.example:443#two  \n',
      );
      expect(lines, [
        'ss://a@one.example:8388#one',
        'vless://u@two.example:443#two',
      ]);
    });

    test('decodes a base64 subscription body', () {
      const plain =
          'ss://a@one.example:8388#one\ntrojan://p@two.example:443#two';
      final encoded = base64.encode(utf8.encode(plain));
      expect(extractUriListLines(encoded), [
        'ss://a@one.example:8388#one',
        'trojan://p@two.example:443#two',
      ]);
    });

    test('decodes base64 wrapped in newlines without padding', () {
      const plain = 'ss://a@one.example:8388#one';
      final encoded = base64.encode(utf8.encode(plain)).replaceAll('=', '');
      final wrapped = '${encoded.substring(0, 8)}\n${encoded.substring(8)}';
      expect(extractUriListLines(wrapped), [plain]);
    });

    test('handles CRLF, blank lines and surrounding whitespace', () {
      expect(
        extractUriListLines(
          '  ss://a@one.example:8388#one\r\n\r\n'
          'vless://u@two.example:443#two  \r\n',
        ),
        ['ss://a@one.example:8388#one', 'vless://u@two.example:443#two'],
      );
      expect(extractUriListLines('   \r\n  '), isNull);
    });

    test('decodes a URL-safe base64 body without padding', () {
      const plain =
          'ss://a@one.example:8388#one\ntrojan://p@two.example:443#two';
      final encoded = base64Url.encode(utf8.encode(plain)).replaceAll('=', '');
      expect(extractUriListLines(encoded), [
        'ss://a@one.example:8388#one',
        'trojan://p@two.example:443#two',
      ]);
    });

    test('returns null for content that is not a URI list', () {
      expect(extractUriListLines(''), isNull);
      expect(extractUriListLines('proxies: []'), isNull);
      expect(extractUriListLines('{"hello":"world"}'), isNull);
      expect(extractUriListLines('just some words'), isNull);
    });
  });

  group('analyzeUriImport', () {
    Future<List<List<Map<String, dynamic>>>> decodeByLine(
      List<String> lines,
    ) async {
      return [
        for (final line in lines)
          if (line.startsWith('vless://'))
            [
              {'name': 'V', 'type': 'vless'},
            ]
          else if (line.startsWith('ss://'))
            [
              {'name': 'S', 'type': 'ss'},
            ]
          else
            const <Map<String, dynamic>>[],
      ];
    }

    test('accounts mixed success, failure and unsupported entries', () async {
      final analysis = await analyzeUriImport([
        'vless://u@a.example:443#A',
        'vmess://not-base64',
        'sstp://vpn.example.com',
        'not a link',
        'ss://a@b.example:8388#B',
      ], decodeByLine);

      final summary = analysis.summary;
      expect(summary.importedByType, {'vless': 1, 'ss': 1});
      expect(summary.unsupportedByType, {'sstp': 1});
      expect(summary.skipped, [
        (item: 'vmess://not-base64', reason: '无法解析出节点'),
        (item: 'not a link', reason: '不是节点链接'),
      ]);
      expect(
        analysis.imported.map((entry) => entry.line),
        ['vless://u@a.example:443#A', 'ss://a@b.example:8388#B'],
      );
      expect(uriImportTotal(summary), 2);
      expect(uriImportHasIssues(summary), isTrue);
      expect(
        describeUriImportSummary(summary),
        '成功导入 2 个节点（vless ×1、ss ×1）；'
        '跳过 2 条：vmess://not-base64（无法解析出节点）；not a link（不是节点链接）；'
        '已识别但内核不支持：SSTP ×1，未写入配置',
      );
    });

    test('never sends unsupported or schemeless lines to the converter',
        () async {
      final seen = <String>[];
      await analyzeUriImport(['sstp://vpn.example.com', 'junk', ''], (
        lines,
      ) async {
        seen.addAll(lines);
        return const [];
      });
      expect(seen, isEmpty);
    });

    test('a fully successful import has no issues', () async {
      final analysis = await analyzeUriImport([
        'vless://u@a.example:443#A',
      ], decodeByLine);
      expect(uriImportHasIssues(analysis.summary), isFalse);
      expect(
        describeUriImportSummary(analysis.summary),
        '成功导入 1 个节点（vless ×1）',
      );
    });

    test('a wholly undecodable list imports nothing', () async {
      final analysis = await analyzeUriImport([
        'vmess://not-base64',
        'trojan://broken',
      ], decodeByLine);
      expect(analysis.imported, isEmpty);
      expect(uriImportTotal(analysis.summary), 0);
      expect(analysis.summary.skipped, hasLength(2));
    });
  });

  group('shadowTlsPluginError', () {
    const user = 'YWVzLTEyOC1nY206cGFzcw';
    String link(String plugin) => 'ss://$user@a.example:443'
        '?plugin=${Uri.encodeQueryComponent(plugin)}#node';

    test('accepts the multi-parameter URL-encoded form', () {
      expect(
        shadowTlsPluginError(
          link('shadow-tls;host=cdn.example;password=secret;version=3'),
        ),
        isNull,
      );
      expect(
        shadowTlsPluginError(link('shadow-tls;host=cdn.example;password=s')),
        isNull,
      );
    });

    test('accepts the raw semicolon form and escaped values', () {
      expect(
        shadowTlsPluginError(
          'ss://$user@a.example:443'
          '?plugin=shadow-tls;host=cdn.example;password=p\\;ss\\=word;version=2#node',
        ),
        isNull,
      );
    });

    test('ignores other plugins and non-ss links', () {
      expect(shadowTlsPluginError(link('obfs-local;obfs=tls')), isNull);
      expect(
        shadowTlsPluginError('vless://u@a.example:443?plugin=shadow-tls'),
        isNull,
      );
      expect(shadowTlsPluginError('ss://$user@a.example:443#node'), isNull);
    });

    test('names what a malformed shadow-tls plugin is missing', () {
      expect(
        shadowTlsPluginError(link('shadow-tls;host=cdn.example')),
        contains('password'),
      );
      expect(
        shadowTlsPluginError(link('shadow-tls;password=secret')),
        contains('host'),
      );
      expect(shadowTlsPluginError(link('shadow-tls')), contains('host'));
      expect(
        shadowTlsPluginError(
          link('shadow-tls;host=cdn.example;password=s;version=9'),
        ),
        contains('version'),
      );
      expect(
        shadowTlsPluginError(
          link('shadow-tls;host=cdn.example;password=s;strict=true'),
        ),
        contains('strict'),
      );
      expect(
        shadowTlsPluginError(link('shadow-tls;host;password=s')),
        contains('格式错误'),
      );
    });

    test('analyzeUriImport skips malformed shadow-tls with its reason',
        () async {
      final seen = <String>[];
      final analysis = await analyzeUriImport([
        link('shadow-tls;host=cdn.example'),
        'vless://u@a.example:443#A',
      ], (lines) async {
        seen.addAll(lines);
        return [
          [
            {'name': 'A', 'type': 'vless'},
          ],
        ];
      });
      expect(seen, ['vless://u@a.example:443#A']);
      expect(analysis.summary.skipped.single.reason, contains('password'));
      expect(uriImportTotal(analysis.summary), 1);
    });
  });

  group('isInsecureHttpUrl', () {
    test('flags plaintext http subscription URLs only', () {
      expect(isInsecureHttpUrl('http://sub.example.com/feed'), isTrue);
      expect(isInsecureHttpUrl('http://127.0.0.1:8080/sub'), isTrue);
      expect(isInsecureHttpUrl('https://sub.example.com/feed'), isFalse);
      expect(isInsecureHttpUrl('ss://a@b.example:8388'), isFalse);
      expect(isInsecureHttpUrl(''), isFalse);
    });
  });
}
