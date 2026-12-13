import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rust_api/link.dart';

import 'constant.dart';
import 'print.dart';
import 'protocol.dart';
import 'string.dart';

/// The importable text a QR code carries: a subscription URL, one share
/// link, a whole list of them (one per line, `CRLF` and blank lines
/// tolerated), the base64 form such a list is usually shipped in, or an
/// install-config link wrapping a URL. Lists come back normalized to one
/// link per line so the caller can hand the result straight to the same
/// import path a pasted link takes. Anything else is not a profile code.
String? profileUrlFromQrCodes(Iterable<String?> values) {
  for (final value in values) {
    final text = value?.trim();
    if (text == null || text.isEmpty) {
      continue;
    }
    final lines = _importableLines(text);
    if (lines != null) {
      return lines.join('\n');
    }
    final decoded = _decodeBase64List(text);
    if (decoded != null) {
      return decoded.join('\n');
    }
    final uri = Uri.tryParse(text);
    if (uri == null || !protocolSchemes.contains(uri.scheme)) {
      continue;
    }
    final url = _installConfigUrl(uri);
    if (url != null && url.isUrl) {
      return url;
    }
  }
  return null;
}

/// The non-blank lines of [text] when every one of them is a share link
/// or a subscription URL and at least one is a share link (or there is a
/// single URL); otherwise null, so prose around a link stays rejected
/// instead of being silently dropped.
List<String>? _importableLines(String text) {
  final lines = [
    for (final line in text.split(RegExp(r'\r\n|\r|\n')))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) {
    return null;
  }
  if (lines.length == 1 && lines.single.isUrl) {
    return lines;
  }
  final importable = lines.every((line) => line.isShareLink || line.isUrl);
  final hasShareLink = lines.any((line) => line.isShareLink);
  return importable && hasShareLink ? lines : null;
}

/// A base64 blob (standard or URL-safe alphabet, padding optional,
/// whitespace anywhere) holding an importable list, or null when [text]
/// is not one. The decoded text must pass the same line check as a plain
/// list, so arbitrary base64 that happens to decode is still rejected.
List<String>? _decodeBase64List(String text) {
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  if (compact.length < 8 ||
      !RegExp(r'^[A-Za-z0-9+/\-_]+={0,2}$').hasMatch(compact)) {
    return null;
  }
  try {
    final normalized = base64.normalize(
      compact.replaceAll('-', '+').replaceAll('_', '/'),
    );
    return _importableLines(utf8.decode(base64.decode(normalized)));
  } on FormatException {
    return null;
  }
}

String? _installConfigUrl(Uri uri) {
  if (uri.host != 'install-config') {
    return null;
  }
  final url = uri.queryParameters['url']?.trim();
  return url == null || url.isEmpty ? null : url;
}

const _linkChannel = MethodChannel('$packageName/link');

/// The links Android hands MainActivity. The plugin holds those that come
/// before `takeLinks` and pushes the rest, holding again any nobody takes.
@visibleForTesting
Stream<Uri> androidLinks([MethodChannel channel = _linkChannel]) {
  late final StreamController<Uri> controller;
  void add(Object? link) {
    final uri = link is String ? Uri.tryParse(link) : null;
    if (uri != null) {
      controller.add(uri);
    }
  }

  controller = StreamController<Uri>(
    onListen: () async {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'link') {
          throw MissingPluginException();
        }
        add(call.arguments);
      });
      final pending = await channel.invokeListMethod<String>('takeLinks');
      pending?.forEach(add);
    },
    onCancel: () {
      channel.setMethodCallHandler(null);
      return controller.close();
    },
  );
  return controller.stream;
}

class LinkManager {
  static LinkManager? _instance;
  StreamSubscription? subscription;

  LinkManager._internal();

  @visibleForTesting
  Stream<Uri> Function() uriLinkStream = () =>
      Platform.isAndroid ? androidLinks() : desktopLinks();

  Future<void> initAppLinksListen(
    Function(String url) installConfigCallBack,
  ) async {
    destroy();
    subscription = uriLinkStream().listen((uri) {
      _handle(uri, installConfigCallBack);
    });
  }

  void _handle(Uri uri, Function(String url) installConfigCallBack) {
    if (!protocolSchemes.contains(uri.scheme)) {
      return;
    }
    commonPrint.log('onAppLink: $uri');
    final url = _installConfigUrl(uri);
    if (url != null) {
      installConfigCallBack(url);
    }
  }

  void destroy() {
    if (subscription != null) {
      subscription?.cancel();
      subscription = null;
    }
  }

  factory LinkManager() {
    _instance ??= LinkManager._internal();
    return _instance!;
  }
}

final linkManager = LinkManager();
