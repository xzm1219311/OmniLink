import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart';

/// Every [CoreHandlerInterface] method passes through unless redeclared here.
extension type CoreController._(CoreHandlerInterface _interface)
    implements CoreHandlerInterface {
  static CoreController? _instance;

  factory CoreController() {
    return _instance ??= CoreController._(
      system.isAndroid ? coreLib! : coreService!,
    );
  }

  @visibleForTesting
  factory CoreController.test(CoreHandlerInterface interface) {
    return _instance = CoreController._(interface);
  }

  @visibleForTesting
  CoreController.scoped(this._interface);

  @visibleForTesting
  static void resetInstance() {
    _instance = null;
  }

  /// Accounting of the most recent [validateProfile] call that had to
  /// fall back to the core share-link converter (a URI-list
  /// subscription): which lines imported, which were skipped, and which
  /// recognized protocols the core cannot run. Validation paths that did
  /// not convert anything reset it to null, so a stale summary can never
  /// be attributed to a later import.
  static UriImportSummary? _lastUriImportSummary;

  /// Returns the recorded URI import accounting and clears it, so each
  /// conversion is reported at most once.
  static UriImportSummary? takeUriImportSummary() {
    final summary = _lastUriImportSummary;
    _lastUriImportSummary = null;
    return summary;
  }

  static Future<void> ensureHomeDir() async {
    final homePath = await appPath.homeDirPath;
    final homeDir = Directory(homePath);
    final isExists = await homeDir.exists();
    if (!isExists) {
      await homeDir.create(recursive: true);
    }
    await system.grantHomeDirAccess(homePath);
  }

  static Future<void> initGeo() async {
    final homePath = await appPath.homeDirPath;
    const geoFileNameList = [MMDB, GEOIP, GEOSITE, ASN];
    try {
      // LinkChain: refresh the bundled geo data once per app version.
      // Overlay installs keep the home directory, so without this the
      // geo files extracted by the first install would stay forever
      // (only the runtime auto-update would ever replace them).
      final markerFile = File(join(homePath, '.geo-bundle-version'));
      final bundledVersion = await markerFile.exists()
          ? int.tryParse((await markerFile.readAsString()).trim()) ?? 0
          : 0;
      // Bump this stamp whenever the bundled geo assets are replaced.
      const geoBundleStamp = 20261211;
      final refreshBundled = geoBundleStamp > bundledVersion;
      for (final geoFileName in geoFileNameList) {
        final geoFile = File(join(homePath, geoFileName));
        final isExists = await geoFile.exists();
        if (isExists && !refreshBundled) {
          continue;
        }
        final asset = 'assets/data/$geoFileName';
        // rootBundle inflates the asset on the platform thread, which Android
        // shares with the UI: the four files stall frames for over 100 ms.
        if (app case final app?) {
          await app.extractAsset(asset, geoFile.path);
          continue;
        }
        final data = await rootBundle.load(asset);
        final List<int> bytes = data.buffer.asUint8List();
        await geoFile.writeAsBytes(bytes, flush: true);
      }
      if (refreshBundled) {
        await markerFile.writeAsString('$geoBundleStamp', flush: true);
      }
    } catch (e) {
      commonPrint.log(
        'Failed to initialize geo data: $e',
        logLevel: LogLevel.error,
      );
      rethrow;
    }
  }

  Future<void> init(int version) async {
    await ensureHomeDir();
    await initGeo();
    final homeDirPath = await appPath.homeDirPath;
    await _interface.init(InitParams(homeDir: homeDirPath, version: version));
  }

  /// An age-encrypted config is rewritten in place into its plaintext, and a
  /// share-link list into a config of its proxies.
  Future<String?> validateProfile(
    String path, [
    String ageSecretKey = '',
  ]) async {
    _lastUriImportSummary = null;
    final file = File(path);
    if (await file.isAgeEncrypted) {
      if (ageSecretKey.isEmpty) {
        throw const AgeSecretKeyRequiredException();
      }
      await file.safeWriteAsString(
        await _interface.decryptConfig(path, ageSecretKey),
      );
    }
    final issue = await _interface.validateConfig(path);
    if (issue == null) {
      return null;
    }
    final List<Map<String, dynamic>> proxies;
    try {
      proxies = await _interface.convertProxies(path);
    } on Exception {
      return issue;
    }
    if (proxies.isEmpty) {
      return issue;
    }
    await _recordUriImportSummary(file, proxies.length);
    await file.safeWriteAsString(await encodeYamlTask({'proxies': proxies}));
    return _interface.validateConfig(path);
  }

  /// Best-effort per-line accounting for a file the core converter just
  /// turned into [convertedCount] proxies. The converter is re-run per
  /// line through the same core API so skipped lines and core-unsupported
  /// protocols can be named; any failure, or a count that disagrees with
  /// the whole-file conversion, simply leaves no summary — accounting
  /// must never break validation.
  Future<void> _recordUriImportSummary(
    File file,
    int convertedCount,
  ) async {
    try {
      final lines = extractUriListLines(await file.readAsString());
      if (lines == null) {
        return;
      }
      final analysis = await analyzeUriImport(
        lines,
        _interface.decodeShareLinks,
      );
      if (uriImportTotal(analysis.summary) != convertedCount) {
        return;
      }
      _lastUriImportSummary = analysis.summary;
    } on Exception {
      _lastUriImportSummary = null;
    }
  }

  Future<Map<int, String>> validateProxies(List<Map<String, dynamic>> proxies) {
    if (proxies.isEmpty) {
      return Future.value(const {});
    }
    return _interface.validateProxies(proxies);
  }

  Future<Map<int, String>> validateFilters(List<String> filters) {
    if (filters.isEmpty) {
      return Future.value(const {});
    }
    return _interface.validateFilters(filters);
  }

  Future<List<String>> encodeShareLinks(List<Map<String, dynamic>> proxies) {
    if (proxies.isEmpty) {
      return Future.value(const []);
    }
    return _interface.encodeShareLinks(proxies);
  }

  Future<List<List<Map<String, dynamic>>>> decodeShareLinks(
    List<String> lines,
  ) {
    if (lines.isEmpty) {
      return Future.value(const []);
    }
    return _interface.decodeShareLinks(lines);
  }

  Future<String?> validateConfigWithData(List<int> data) async {
    final path = await appPath.tempFilePath;
    final file = File(path);
    await file.safeWriteAsBytes(data);
    try {
      return await _interface.validateConfig(path);
    } finally {
      await file.safeDelete();
    }
  }

  Future<void> setupConfig({
    required SetupParams params,
    Future<void> Function()? preloadInvoke,
  }) async {
    if (preloadInvoke == null) {
      return _interface.setupConfig(params);
    }
    await (_interface.setupConfig(params), preloadInvoke()).wait;
  }

  Future<List<Group>> getProxiesGroups({
    required ProxiesSortType sortType,
    required DelayMap delayMap,
    required Map<String, String> selectedMap,
    required String defaultTestUrl,
  }) async {
    final proxiesData = await _interface.getProxies();
    return toGroupsTask(
      ComputeGroupsState(
        proxiesData: proxiesData,
        sortType: sortType,
        delayMap: delayMap,
        selectedMap: selectedMap,
        defaultTestUrl: defaultTestUrl,
      ),
    );
  }

  Future<Map<String, dynamic>> readConfig(int id) async {
    final path = await appPath.getProfilePath(id.toString());
    final data = await _interface.readConfig(path);
    data['rules'] = data['rule'];
    data.remove('rule');
    return data;
  }

  Future<Map<String, dynamic>> getProfileOutbounds(int id) async {
    return _interface.getProfileOutbounds(
      await appPath.getProfilePath(id.toString()),
    );
  }

  Future<String> buildProfile(SetupBase base) async {
    return readSpilledText(await _interface.buildProfile(base));
  }

  Future<String?> getProfileMatchTarget(int id) async {
    final path = await appPath.getProfilePath(id.toString());
    return lastMatchTarget((await _interface.getProfileBase(path)).matchRules);
  }

  Future<({ProfileBase base, String path})> getProfileBase(int id) async {
    final path = await appPath.getProfilePath(id.toString());
    final base = await _interface.getProfileBase(path);
    final config = Map<String, dynamic>.from(base.config)..remove('rule');
    return (base: base.copyWith(config: config), path: path);
  }
}

final coreController = CoreController();
