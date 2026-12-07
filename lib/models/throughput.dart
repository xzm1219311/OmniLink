import 'dart:async';
import 'dart:io';

/// LinkChain stage 4: real download throughput measurement.
///
/// The measurement downloads a test payload through the running core's
/// mixed port, so the bytes travel the same outbound path the user's
/// traffic takes (for a chain profile that is the whole chain). The
/// pure summarizer is separate from the IO so the math is testable.

/// The outcome of one throughput measurement.
class ThroughputResult {
  const ThroughputResult({
    required this.totalBytes,
    required this.duration,
    required this.bytesPerSecond,
  });

  final int totalBytes;
  final Duration duration;
  final double bytesPerSecond;

  /// Megabits per second, the unit speed tests are usually read in.
  double get megabitsPerSecond => bytesPerSecond * 8 / 1000000;

  /// Megabytes per second, the unit node lists annotate.
  double get megabytesPerSecond => bytesPerSecond / 1000000;

  String get label => '${megabytesPerSecond.toStringAsFixed(2)} MB/s';
}

/// One cumulative progress point of a download: [totalBytes] received
/// after [elapsed].
typedef ThroughputSample = ({int totalBytes, Duration elapsed});

/// Summarizes cumulative [samples] into a rate. The first sample is the
/// baseline (connection setup is excluded); the rate is the byte delta
/// over the time delta between the first and last sample. Returns null
/// when the samples cannot support a rate (too few, no time passed, no
/// bytes moved).
ThroughputResult? summarizeThroughput(List<ThroughputSample> samples) {
  if (samples.length < 2) return null;
  final first = samples.first;
  final last = samples.last;
  final bytes = last.totalBytes - first.totalBytes;
  final elapsed = last.elapsed - first.elapsed;
  if (bytes <= 0 || elapsed <= Duration.zero) return null;
  return ThroughputResult(
    totalBytes: bytes,
    duration: elapsed,
    bytesPerSecond: bytes / elapsed.inMicroseconds * 1000000,
  );
}

/// Downloads [url] through the HTTP proxy at [proxyHost]:[proxyPort]
/// (the running core's mixed port) and measures the sustained rate.
/// [open] is injectable for tests; by default a real [HttpClient] with
/// the proxy configured is used. Throws on transport errors; returns
/// null when the transfer moved too little to measure.
Future<ThroughputResult?> measureDownloadThroughput({
  required Uri url,
  required int proxyPort,
  String proxyHost = '127.0.0.1',
  Duration maxDuration = const Duration(seconds: 15),
  Stream<List<int>> Function(Uri url)? open,
}) async {
  Stream<List<int>> stream;
  void Function()? cleanup;
  if (open != null) {
    stream = open(url);
  } else {
    final opened = await _openThroughProxy(url, proxyHost, proxyPort);
    stream = opened.stream;
    cleanup = opened.close;
  }
  final stopwatch = Stopwatch()..start();
  final samples = <ThroughputSample>[(totalBytes: 0, elapsed: Duration.zero)];
  var total = 0;
  try {
    await for (final chunk in stream.timeout(maxDuration)) {
      total += chunk.length;
      samples.add((totalBytes: total, elapsed: stopwatch.elapsed));
    }
  } finally {
    stopwatch.stop();
    cleanup?.call();
  }
  return summarizeThroughput(samples);
}

Future<({Stream<List<int>> stream, void Function() close})> _openThroughProxy(
  Uri url,
  String proxyHost,
  int proxyPort,
) async {
  final client = HttpClient();
  client.findProxy = (_) => 'PROXY $proxyHost:$proxyPort';
  client.connectionTimeout = const Duration(seconds: 10);
  final request = await client.getUrl(url);
  final response = await request.close();
  if (response.statusCode < 200 || response.statusCode >= 300) {
    client.close(force: true);
    throw HttpException('测速下载返回 HTTP ${response.statusCode}', uri: url);
  }
  return (stream: response, close: () => client.close(force: true));
}

/// The default payload: Cloudflare's speed test download endpoint,
/// which serves an exact number of bytes.
Uri throughputTestUrl({int bytes = 10000000}) {
  return Uri.https('speed.cloudflare.com', '/__down', {'bytes': '$bytes'});
}
