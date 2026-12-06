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
        final separator = part.indexOf('=');
        if (separator <= 0) continue;
        options[part.substring(0, separator).trim()] =
            part.substring(separator + 1).trim();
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
    final normalizedBytes = normalizeSip008Subscription(bytes);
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
