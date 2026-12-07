import 'dart:async';

import 'package:fl_clash/models/throughput.dart';
import 'package:test/test.dart';

void main() {
  group('summarizeThroughput', () {
    test('computes the rate between the first and last sample', () {
      final result = summarizeThroughput([
        (totalBytes: 0, elapsed: Duration.zero),
        (totalBytes: 500000, elapsed: const Duration(milliseconds: 500)),
        (totalBytes: 2000000, elapsed: const Duration(seconds: 1)),
      ]);
      expect(result, isNotNull);
      expect(result!.totalBytes, 2000000);
      expect(result.duration, const Duration(seconds: 1));
      expect(result.bytesPerSecond, 2000000);
      expect(result.megabytesPerSecond, 2.0);
      expect(result.megabitsPerSecond, 16.0);
      expect(result.label, '2.00 MB/s');
    });

    test('excludes the setup baseline sample', () {
      final result = summarizeThroughput([
        (totalBytes: 1000, elapsed: const Duration(seconds: 2)),
        (totalBytes: 3001000, elapsed: const Duration(seconds: 3)),
      ]);
      expect(result!.totalBytes, 3000000);
      expect(result.bytesPerSecond, 3000000);
    });

    test('returns null when a rate cannot be supported', () {
      expect(summarizeThroughput(const []), isNull);
      expect(
        summarizeThroughput([(totalBytes: 10, elapsed: Duration.zero)]),
        isNull,
      );
      expect(
        summarizeThroughput([
          (totalBytes: 10, elapsed: Duration.zero),
          (totalBytes: 10, elapsed: const Duration(seconds: 1)),
        ]),
        isNull,
      );
      expect(
        summarizeThroughput([
          (totalBytes: 10, elapsed: Duration.zero),
          (totalBytes: 20, elapsed: Duration.zero),
        ]),
        isNull,
      );
    });
  });

  group('measureDownloadThroughput', () {
    test('measures an injected stream', () async {
      final result = await measureDownloadThroughput(
        url: Uri.parse('https://speed.example/__down'),
        proxyPort: 7890,
        open: (_) => Stream.fromIterable([
          List<int>.filled(100000, 1),
          List<int>.filled(100000, 1),
          List<int>.filled(100000, 1),
        ]),
      );
      expect(result, isNotNull);
      expect(result!.totalBytes, greaterThan(0));
      expect(result.totalBytes, lessThanOrEqualTo(300000));
    });

    test('returns null for an empty stream', () async {
      final result = await measureDownloadThroughput(
        url: Uri.parse('https://speed.example/__down'),
        proxyPort: 7890,
        open: (_) => const Stream<List<int>>.empty(),
      );
      expect(result, isNull);
    });
  });

  group('throughputTestUrl', () {
    test('targets the Cloudflare download endpoint', () {
      final url = throughputTestUrl(bytes: 1234);
      expect(url.host, 'speed.cloudflare.com');
      expect(url.path, '/__down');
      expect(url.queryParameters['bytes'], '1234');
    });
  });
}
