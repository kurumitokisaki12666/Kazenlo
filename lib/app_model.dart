import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'android_bridge.dart';
import 'clash_api.dart';
import 'config.dart';
import 'core_process.dart';
import 'native.dart';
import 'subscription_fetcher.dart';

class CoreRelease {
  const CoreRelease(this.version, this.path);
  final String version;
  final String path;
}

class LogRevision extends ValueNotifier<int> {
  LogRevision() : super(0);
  bool get observed => hasListeners;
}

class AppReleaseUpdate {
  const AppReleaseUpdate({
    required this.version,
    required this.tagName,
    required this.assetName,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.notes,
  });

  final String version;
  final String tagName;
  final String assetName;
  final String downloadUrl;
  final int sizeBytes;
  final String notes;
}

class AppModel extends ChangeNotifier {
  AppModel._(
    this.native,
    this.data,
    this.bin,
    this.exampleYaml,
    this.exampleToml,
    this._instance,
  ) {
    saved = applied = draft = exampleYaml;
    core = CoreProcess(native, _onCoreChanged, _log);
  }

  static const appVersion = '0.5.1';
  static const baseline = '0.3.4';
  static const logLimit = 1500;
  static const defaultBypass =
      'localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;'
      '172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;'
      '172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>';
  final NativeCore native;
  final Directory data;
  final RandomAccessFile _instance;
  final String bin;
  final Profile exampleYaml;
  final Profile exampleToml;
  late final CoreProcess core;
  late Profile saved;
  late Profile draft;
  late Profile applied;
  List<StoredProfile> profiles = [];
  String? activeProfileId;
  final _selections = <String, Map<String, String>>{};
  Map<String, String> get selectedProxies =>
      _selections.putIfAbsent(activeProfileId ?? '', () => {});
  ThemeMode theme = ThemeMode.dark;
  final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.dark);
  var version = baseline;
  var busy = false;
  var checking = false;
  var systemProxy = false;
  var wantSystemProxy = false;
  var _restartingCore = false;
  var routeMode = 'rule';
  var autostartEnabled = false;
  var silentStart = false;
  var privacyMode = false;
  var allowLan = false;
  var proxyGuardEnabled = false;
  var excludeFromRecents = false;
  List<String> bypassApps = [];
  var bypassAppMode = 'exclude'; // 'exclude' | 'include'
  var vpnMtu = 9000;
  var vpnBypassLan = true;
  var vpnIpv6 = false;
  var smartTakeover = false;
  var showHealthScore = false;
  var autoStartCore = true;
  var liquidGlassBlur = true;
  var delayTestUrl = 'http://www.gstatic.com/generate_204';
  Map<String, dynamic> rewriteConfig = {
    'enabled': false,
    'url_rewrites': <Map<String, dynamic>>[],
    'header_rewrites': <Map<String, dynamic>>[],
    'map_locals': <Map<String, dynamic>>[],
    'scripts': <Map<String, dynamic>>[],
    'mitm': {
      'enabled': false,
      'hostnames': <String>[],
      'skip_server_cert_verify': false,
    },
  };
  var customBypass = '';
  var globalOverrideYaml = '';
  RulesSnapshot? rulesSnapshot;
  String? settingsMessage;
  int _guardTick = 0;
  var updateMessage = '启动后检查 GitHub 官方发布。';
  var checkingAppUpdate = false;
  var downloadingAppUpdate = false;
  double appUpdateProgress = 0;
  String? appUpdateStatus;
  AppReleaseUpdate? appUpdate;

  String? get effectiveBypass =>
      customBypass.trim().isEmpty ? null : customBypass.trim();

  String maskSensitive(String value) {
    if (!privacyMode) return value;
    var masked = value.replaceAllMapped(
      RegExp(r'https?://\S+'),
      (_) => 'https://***',
    );
    masked = masked.replaceAllMapped(
      RegExp(r'\b(\d{1,3}\.\d{1,3})\.\d{1,3}\.\d{1,3}\b'),
      (m) => '${m.group(1)}.*.*',
    );
    return masked;
  }
  String? configurationMessage;
  String? proxyMessage;
  String? applyFailure;
  String? _activeSecret;
  CoreRelease? update;
  Timer? _updateTimer;
  Timer? _pollTimer;

  Map<String, ProxyNodeInfo> proxies = const {};
  List<String> groupOrder = const [];
  Map<String, int?> liveDelays = {};
  Map<String, String> liveDelayErrors = {};
  var testingDelays = false;
  String? testingGroupName;
  final Set<String> testingNodes = {};
  TrafficSnapshot traffic = const TrafficSnapshot(
    uploadTotal: 0,
    downloadTotal: 0,
    activeConnections: 0,
  );
  PolicyStatsSnapshot policyStats = PolicyStatsSnapshot.empty;
  final List<double> downSpeedHistory = List<double>.filled(
    30,
    0,
    growable: true,
  );
  final List<double> upSpeedHistory = List<double>.filled(
    30,
    0,
    growable: true,
  );
  double downBytesPerSec = 0;
  double upBytesPerSec = 0;
  int _lastUpBytes = 0;
  int _lastDownBytes = 0;
  DateTime? _lastTrafficAt;
  int sampleRevision = 0;
  bool get sampled => _lastTrafficAt != null;
  int appMemoryBytes = 0;
  int coreMemoryBytes = 0;
  int get totalMemoryBytes => appMemoryBytes + coreMemoryBytes;

  final _history = ListQueue<CoreLog>();
  Timer? _logTimer;
  final logRevision = LogRevision();
  List<CoreLog> get history => _history.toList(growable: false);
  bool get dirty => draft != saved;
  bool get unapplied => draft != applied;
  bool get running => core.phase == CorePhase.running;
  bool get tunEnabled => running && core.tunDevice != null;
  Profile get example => exampleYaml;
  File get _settings => File(p.join(data.path, 'settings.json'));
  File get _corePidFile => File(p.join(data.path, 'core.pid'));
  File get _coreSessionFile => File(p.join(data.path, 'core_session.json'));

  Future<void> _saveAndroidCoreSession() async {
    if (!Platform.isAndroid || core.pid == null || core.apiUrl == null) return;
    try {
      await _corePidFile.writeAsString('${core.pid}', flush: true);
      await _coreSessionFile.writeAsString(
        jsonEncode({
          'pid': core.pid,
          'apiUrl': core.apiUrl,
          'mixed': core.mixed,
          'socks': core.socks,
          'http': core.http,
          'secret': _activeSecret,
          'version': version,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> _clearAndroidCoreSession() async {
    if (!Platform.isAndroid) return;
    try {
      if (await _corePidFile.exists()) await _corePidFile.delete();
    } catch (_) {}
    try {
      if (await _coreSessionFile.exists()) await _coreSessionFile.delete();
    } catch (_) {}
  }

  /// Attempt to seamlessly re-attach to an already-running resident AvenRoute
  /// core on Android after the OS destroyed and recreated our Flutter Activity.
  Future<bool> _tryReattachExistingAndroidCore() async {
    if (!Platform.isAndroid || running) return false;
    try {
      if (!await _coreSessionFile.exists()) return false;
      final raw = jsonDecode(await _coreSessionFile.readAsString());
      if (raw is! Map) return false;
      final savedPid = raw['pid'] is int ? raw['pid'] as int : null;
      final savedApiUrl = raw['apiUrl']?.toString().trim() ?? '';
      if (savedPid == null || savedPid <= 1 || savedApiUrl.isEmpty) {
        return false;
      }
      if (!native.alive(savedPid)) return false;

      final savedSecret = raw['secret']?.toString();
      final client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 1200)
        ..findProxy = (_) => 'DIRECT';
      try {
        final uri = Uri.parse(savedApiUrl).resolve('/version');
        final req = await client.getUrl(uri).timeout(
          const Duration(milliseconds: 1500),
        );
        if (savedSecret != null && savedSecret.isNotEmpty) {
          req.headers.set('Authorization', 'Bearer $savedSecret');
        }
        final resp = await req.close().timeout(
          const Duration(milliseconds: 1500),
        );
        await resp.drain<void>();
        if (resp.statusCode != 200) return false;
      } finally {
        client.close(force: true);
      }

      final vpnAlive = await AndroidBridge.isVpnRunning();
      _activeSecret = savedSecret;
      core.attachExisting(
        pid: savedPid,
        apiUrl: savedApiUrl,
        mixed: raw['mixed']?.toString(),
        socks: raw['socks']?.toString(),
        http: raw['http']?.toString(),
        tunDevice: vpnAlive ? 'android-vpn' : null,
      );
      systemProxy = vpnAlive;
      wantSystemProxy = vpnAlive;
      await refreshRuntimeState(restoreSelections: false);
      _log(
        LogSource.system,
        '已无缝接管后台常驻内核（PID $savedPid，零重启，VPN ${vpnAlive ? "保持连接" : "待机"}）。',
      );
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }
  String get _sysProxyBackupPath => p.join(data.path, 'sysproxy-backup.json');

  List<ProxyNodeInfo> get proxyGroups {
    final ordered = <ProxyNodeInfo>[];
    final seen = <String>{};
    for (final name in groupOrder) {
      final node = proxies[name];
      if (node != null && node.isGroup && seen.add(name)) {
        ordered.add(node);
      }
    }
    for (final node in proxies.values) {
      if (node.isGroup && seen.add(node.name)) {
        ordered.add(node);
      }
    }
    return ordered;
  }

  ClashApiClient? _controller;
  ClashApiClient? _batch;
  bool _compatibleReload = false;
  bool _polling = false;
  bool _pollingPaused = false;
  bool _disposed = false;
  ClashApiClient? get _api {
    final url = core.apiUrl;
    if (!running || url == null || _disposed) return null;
    return _controller ??= ClashApiClient(url, secret: _activeSecret);
  }

  void _resetSession() {
    _controller?.dispose();
    _controller = null;
    _compatibleReload = false;
    _stopBatch();
    proxies = const {};
    groupOrder = const [];
    rulesSnapshot = null;
    liveDelays.clear();
    liveDelayErrors.clear();
  }

  File _executable(String version) {
    if (Platform.isAndroid) {
      return File(p.join(bin, 'libavenroute.so'));
    }
    final exeName = Platform.isWindows ? 'AvenRoute.exe' : 'AvenRoute';
    return version == baseline
        ? File(p.join(bin, exeName))
        : File(p.join(data.path, 'kernels', version, exeName));
  }

  static int? _parsePort(String? address) {
    if (address == null) return null;
    final idx = address.lastIndexOf(':');
    if (idx < 0) return null;
    return int.tryParse(address.substring(idx + 1));
  }

  static Future<AppModel> load({
    String? bundledDirectory,
    Directory? profileDirectory,
  }) async {
    final native = NativeCore(bundledDirectory: bundledDirectory);
    final jobError = native.installJob();
    if (jobError != 0) throw StateError('无法创建 Windows 进程清理任务（$jobError）。');
    late final String bin;
    late final Directory data;
    if (Platform.isAndroid) {
      final paths = await AndroidBridge.getPaths();
      bin = bundledDirectory ?? paths['nativeLibDir']!;
      data = profileDirectory ?? Directory(paths['filesDir']!);
    } else {
      bin = bundledDirectory ?? p.dirname(Platform.resolvedExecutable);
      final override = Platform.environment['KAZENLO_DATA_DIR'];
      final portable = File(p.join(bin, 'portable.enabled')).existsSync();
      final local =
          Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
      data =
          profileDirectory ??
          Directory(
            override ??
                (portable ? p.join(bin, 'data') : p.join(local, 'Kazenlo')),
          );
    }
    await data.create(recursive: true);

    final tomlFile = File(p.join(bin, 'avenroute.example.toml'));
    final exampleToml = Profile(
      'avenroute.example.toml',
      await tomlFile.exists()
          ? await tomlFile.readAsString()
          : 'socks5 = "127.0.0.1:1080"\nhttp_connect = "127.0.0.1:8080"\ndefault_action = "direct"\n',
    );
    const exampleYaml = Profile(
      'default.yaml',
      'mixed-port: 7890\nallow-lan: false\nmode: rule\nexternal-controller: 127.0.0.1:9090\nrules:\n  - MATCH,DIRECT\n',
    );

    final instance = await File(
      p.join(data.path, 'session.lock'),
    ).open(mode: FileMode.append);
    try {
      await instance.lock(FileLock.exclusive);
    } on FileSystemException {
      await instance.close();
      throw StateError('此数据目录已由另一个 Kazenlo 窗口使用。');
    }

    final model = AppModel._(
      native,
      data,
      bin,
      exampleYaml,
      exampleToml,
      instance,
    );
    final settings = model._settings;
    if (await settings.exists()) {
      try {
        final json =
            jsonDecode(await settings.readAsString()) as Map<String, dynamic>;
        final saved = Profile.fromJson(json['saved'] as Map);
        final applied = Profile.fromJson(json['applied'] as Map);
        final mode = ThemeMode.values.byName(json['theme'] as String);
        final version = json['version'] as String;
        if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
          throw const FormatException('内核版本格式无效。');
        }
        model.saved = model.draft = saved;
        model.applied = applied;
        model.theme = mode;
        if (json['profiles'] is List) {
          model.profiles = (json['profiles'] as List)
              .whereType<Map>()
              .map(StoredProfile.fromJson)
              .toList();
        }
        model.activeProfileId = json['activeProfileId'] as String?;
        model.privacyMode = json['privacyMode'] == true;
        model.allowLan = json['allowLan'] == true;
        model.proxyGuardEnabled = json['proxyGuardEnabled'] == true;
        model.excludeFromRecents = json['excludeFromRecents'] == true;
        if (json['bypassApps'] is List) {
          model.bypassApps = (json['bypassApps'] as List)
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList();
        }
        if (json['bypassAppMode'] is String) {
          model.bypassAppMode = json['bypassAppMode'] as String;
        }
        if (json['vpnMtu'] is int) {
          model.vpnMtu = (json['vpnMtu'] as int).clamp(1280, 9000);
        }
        if (json['vpnBypassLan'] is bool) {
          model.vpnBypassLan = json['vpnBypassLan'] as bool;
        }
        if (json['vpnIpv6'] is bool) {
          model.vpnIpv6 = json['vpnIpv6'] as bool;
        }
        if (json['autoStartCore'] is bool) {
          model.autoStartCore = json['autoStartCore'] as bool;
        }
        if (json['liquidGlassBlur'] is bool) {
          model.liquidGlassBlur = json['liquidGlassBlur'] as bool;
        }
        if (json['smartTakeover'] is bool) {
          model.smartTakeover = json['smartTakeover'] as bool;
        }
        if (json['showHealthScore'] is bool) {
          model.showHealthScore = json['showHealthScore'] as bool;
        }
        if (json['delayTestUrl'] is String &&
            (json['delayTestUrl'] as String).trim().isNotEmpty) {
          model.delayTestUrl = (json['delayTestUrl'] as String).trim();
        }
        if (json['rewriteConfig'] is Map) {
          model.rewriteConfig = Map<String, dynamic>.from(
            json['rewriteConfig'] as Map,
          );
        }
        if (Platform.isAndroid && model.excludeFromRecents) {
          unawaited(AndroidBridge.setExcludeFromRecents(true));
        }
        if (json['customBypass'] is String) {
          model.customBypass = json['customBypass'] as String;
        }
        if (json['globalOverrideYaml'] is String) {
          model.globalOverrideYaml = json['globalOverrideYaml'] as String;
        }
        if (json['profileSelections'] is Map) {
          for (final entry in (json['profileSelections'] as Map).entries) {
            if (entry.value is Map) {
              model._selections[entry.key.toString()] =
                  Map<String, String>.from(entry.value as Map);
            }
          }
        } else if (json['selectedProxies'] is Map) {
          model._selections[model.activeProfileId ??
              ''] = (json['selectedProxies'] as Map).map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
        if (_compareSemver(version, baseline) >= 0 &&
            await model._executable(version).exists()) {
          model.version = version;
        } else {
          model.version = baseline;
          if (_compareSemver(version, baseline) > 0) {
            model.applyFailure = '已切换至随附内核 v$baseline（旧版本 $version 未找到）。';
          }
        }
      } catch (error) {
        final backup =
            'settings-invalid-${DateTime.now().millisecondsSinceEpoch}.json';
        await settings.rename(p.join(data.path, backup));
        model.applyFailure = '本地设置无法读取，已保留备份并使用示例配置。';
        model._log(LogSource.system, '$error');
      }
    }
    if (model.profiles.isEmpty && model.saved.name != 'default.yaml') {
      final migrated = StoredProfile(
        id: 'migrated-${DateTime.now().millisecondsSinceEpoch}',
        name: model.saved.name,
        text: model.saved.text,
        updatedAt: DateTime.now().toIso8601String(),
      );
      model.profiles = [migrated];
      model.activeProfileId = migrated.id;
      final legacy = model._selections.remove('');
      if (legacy != null) model._selections[migrated.id] = legacy;
    }
    try {
      final rec = native.recoverSystemProxy(model._sysProxyBackupPath);
      if (rec['recovered'] == true) {
        model._log(LogSource.system, '检测到上次异常退出残留的系统代理，已自动恢复原有 Windows 代理设置。');
      }
    } catch (error) {
      model._log(LogSource.system, '启动恢复系统代理检查失败：$error');
    }
    try {
      final auto = native.getAutostart();
      model.autostartEnabled = auto.enabled;
      model.silentStart = auto.silent;
    } catch (_) {}
    model.themeNotifier.value = model.theme;
    return model;
  }

  void _sampleMemory() {
    final appMem = native.processMemory(pid);
    if (appMem != null) {
      appMemoryBytes = appMem.workingSetBytes;
    }
    final corePid = core.pid;
    if (running && corePid != null) {
      final coreMem = native.processMemory(corePid);
      coreMemoryBytes = coreMem?.workingSetBytes ?? 0;
    } else {
      coreMemoryBytes = 0;
    }
  }

  void _onCoreChanged() {
    if (!running) {
      _resetSession();
      _lastTrafficAt = null;
      downBytesPerSec = upBytesPerSec = 0;
      sampleRevision++;
      downSpeedHistory.fillRange(0, downSpeedHistory.length, 0);
      upSpeedHistory.fillRange(0, upSpeedHistory.length, 0);
      coreMemoryBytes = 0;
      traffic = const TrafficSnapshot(
        uploadTotal: 0,
        downloadTotal: 0,
        activeConnections: 0,
      );
      if (systemProxy && !_restartingCore) {
        if (Platform.isAndroid) {
          unawaited(AndroidBridge.stopVpn());
        } else {
          try {
            native.setSystemProxy(enable: false, statePath: _sysProxyBackupPath);
          } catch (_) {}
        }
        systemProxy = false;
        wantSystemProxy = false;
      }
    }
    _sampleMemory();
    notifyListeners();
  }

  void setPollingPaused(bool paused) {
    _pollingPaused = paused;
    if (!paused && !_disposed) {
      unawaited(_pollRuntime());
    }
  }

  void trimMemory() {
    if (_disposed) return;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    native.trimMemory();
    _sampleMemory();
    notifyListeners();
  }

  void startUpdates() {
    _sampleMemory();
    Timer(const Duration(seconds: 4), () {
      if (!_disposed) trimMemory();
    });
    _updateTimer ??= Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(checkUpdates()),
    );
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_pollRuntime()),
    );
    unawaited(checkUpdates());
  }

  Future<void> autoStartOnLaunch() async {
    if (Platform.isAndroid) {
      // First, seamlessly re-attach if the resident AvenRoute core is ALREADY
      // alive in the background (e.g. Android recreated the UI Activity while
      // KazenloVpnService + libavenroute.so kept running) — ZERO restart!
      if (await _tryReattachExistingAndroidCore()) {
        return;
      }
      // Only if the background core is genuinely dead, clean up any orphaned
      // VpnService so the phone is never stuck in a dead TUN blackhole.
      try {
        if (await AndroidBridge.isVpnRunning() && !running) {
          await AndroidBridge.stopVpn();
        }
      } catch (_) {}
      if (!autoStartCore || running || busy || applied.text.trim().isEmpty) {
        return;
      }
      await _operation(() async {
        applyFailure = null;
        try {
          await _launch(applied, version, androidL3Tun: false);
          await refreshRuntimeState(restoreSelections: true);
        } catch (error) {
          applyFailure = _message(error);
        }
      });
      return;
    }
    if (running || busy || applied.text.trim().isEmpty) return;
    await toggleCore();
  }

  @override
  void dispose() {
    _disposed = true;
    _resetSession();
    _logTimer?.cancel();
    logRevision.dispose();
    _updateTimer?.cancel();
    _pollTimer?.cancel();
    themeNotifier.dispose();
    if (systemProxy) {
      if (Platform.isAndroid) {
        unawaited(AndroidBridge.stopVpn());
      } else {
        try {
          native.setSystemProxy(enable: false, statePath: _sysProxyBackupPath);
        } catch (_) {}
      }
    }
    unawaited(_instance.close());
    super.dispose();
  }

  void edit(String text) {
    if (busy) return;
    draft = Profile(draft.name, text);
    configurationMessage = null;
    notifyListeners();
  }

  void replace(Profile profile) {
    if (busy) return;
    draft = profile;
    configurationMessage = null;
    notifyListeners();
  }

  void _log(LogSource source, String text) {
    if (_history.length == logLimit) _history.removeFirst();
    _history.add(CoreLog(source, text));
    if (!_disposed && logRevision.observed) {
      _logTimer ??= Timer(const Duration(milliseconds: 150), () {
        _logTimer = null;
        logRevision.value++;
      });
    }
  }

  Future<void> _persist({
    Profile? saved,
    Profile? applied,
    ThemeMode? theme,
    String? version,
    List<StoredProfile>? profiles,
    String? activeProfileId,
    bool updateActiveId = false,
    bool? privacyMode,
    bool? allowLan,
    bool? proxyGuardEnabled,
    bool? excludeFromRecents,
    List<String>? bypassApps,
    String? bypassAppMode,
    int? vpnMtu,
    bool? vpnBypassLan,
    bool? vpnIpv6,
    bool? autoStartCore,
    bool? liquidGlassBlur,
    bool? smartTakeover,
    bool? showHealthScore,
    String? delayTestUrl,
    Map<String, dynamic>? rewriteConfig,
    String? customBypass,
    String? globalOverrideYaml,
  }) async {
    final temp = File(p.join(data.path, 'settings-$pid.tmp'));
    await temp.writeAsString(
      jsonEncode({
        'saved': (saved ?? this.saved).toJson(),
        'applied': (applied ?? this.applied).toJson(),
        'theme': (theme ?? this.theme).name,
        'version': version ?? this.version,
        'profiles': (profiles ?? this.profiles).map((e) => e.toJson()).toList(),
        'activeProfileId': updateActiveId
            ? activeProfileId
            : this.activeProfileId,
        'privacyMode': privacyMode ?? this.privacyMode,
        'allowLan': allowLan ?? this.allowLan,
        'proxyGuardEnabled': proxyGuardEnabled ?? this.proxyGuardEnabled,
        'excludeFromRecents': excludeFromRecents ?? this.excludeFromRecents,
        'bypassApps': bypassApps ?? this.bypassApps,
        'bypassAppMode': bypassAppMode ?? this.bypassAppMode,
        'vpnMtu': vpnMtu ?? this.vpnMtu,
        'vpnBypassLan': vpnBypassLan ?? this.vpnBypassLan,
        'vpnIpv6': vpnIpv6 ?? this.vpnIpv6,
        'autoStartCore': autoStartCore ?? this.autoStartCore,
        'liquidGlassBlur': liquidGlassBlur ?? this.liquidGlassBlur,
        'smartTakeover': smartTakeover ?? this.smartTakeover,
        'showHealthScore': showHealthScore ?? this.showHealthScore,
        'delayTestUrl': delayTestUrl ?? this.delayTestUrl,
        'rewriteConfig': rewriteConfig ?? this.rewriteConfig,
        'customBypass': customBypass ?? this.customBypass,
        'globalOverrideYaml': globalOverrideYaml ?? this.globalOverrideYaml,
        'profileSelections': {
          if (_selections.containsKey('')) '': _selections[''],
          for (final item in profiles ?? this.profiles)
            if (_selections.containsKey(item.id)) item.id: _selections[item.id],
        },
      }),
      flush: true,
    );
    await temp.rename(_settings.path);
  }

  Future<void> _operation(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      final msg = _message(error);
      configurationMessage = msg;
      proxyMessage = msg;
      settingsMessage = msg;
      _log(LogSource.system, msg);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final pb = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final len = max(pa.length, pb.length);
    for (var i = 0; i < len; i++) {
      final da = i < pa.length ? pa[i] : 0;
      final db = i < pb.length ? pb[i] : 0;
      if (da != db) return da.compareTo(db);
    }
    return 0;
  }

  static String _message(Object error) =>
      error is FormatException ? error.message : '$error';

  Future<void> save() => _operation(() async {
    final updatedProfiles = _syncActiveProfileText(draft);
    await _persist(saved: draft, profiles: updatedProfiles);
    profiles = updatedProfiles;
    saved = draft;
    configurationMessage = '已保存草稿。';
  });

  List<StoredProfile> _syncActiveProfileText(Profile profile) {
    if (activeProfileId == null) return profiles;
    return [
      for (final item in profiles)
        if (item.id == activeProfileId)
          item.copyWith(
            name: profile.name,
            text: profile.text,
            updatedAt: DateTime.now().toIso8601String(),
          )
        else
          item,
    ];
  }

  Future<void> setTheme(ThemeMode mode) async {
    if (_disposed) return;
    theme = mode;
    themeNotifier.value = mode;
    notifyListeners();
    try {
      await _persist(theme: mode);
    } catch (_) {}
  }

  Future<void> toggleCore() async {
    if (Platform.isAndroid) {
      return _operation(() async {
        applyFailure = null;
        if (core.hasProcess || systemProxy) {
          // Completely stop VPN + detach TUN + kill resident core + clear session
          // so every socket/port/service is 100% released.
          wantSystemProxy = false;
          systemProxy = false;
          try {
            await _api?.detachAndroidTun();
          } catch (_) {}
          core.tunDevice = null;
          await AndroidBridge.stopVpn();
          if (core.hasProcess) {
            await core.stop();
          }
          await _clearAndroidCoreSession();
          _log(LogSource.system, '已完全停止 Android VPN 与 AvenRoute 内核，释放全部端口与服务。');
          return;
        }
        try {
          await _launch(applied, version, androidL3Tun: false);
          await refreshRuntimeState(restoreSelections: true);
        } catch (error) {
          applyFailure = _message(error);
        }
      });
    }
    return _operation(() async {
      applyFailure = null;
      if (core.hasProcess) {
        wantSystemProxy = false;
        if (systemProxy) {
          try {
            native.setSystemProxy(enable: false, statePath: _sysProxyBackupPath);
            systemProxy = false;
          } catch (_) {}
        }
        await core.stop();
        return;
      }
      try {
        await _launch(applied, version);
        await refreshRuntimeState(restoreSelections: true);
      } catch (error) {
        applyFailure = _message(error);
      }
    });
  }

  Future<void> setSystemProxy(bool enable) => _operation(() async {
    if (Platform.isAndroid) {
      applyFailure = null;
      if (enable) {
        wantSystemProxy = true;
        // Ensure the resident core is running (starts once and stays resident).
        if (!running) {
          await _launch(applied, version, androidL3Tun: false);
          await refreshRuntimeState(restoreSelections: true);
        }
        final port = _parsePort(core.systemProxyAddress) ?? 17890;
        final vpnRes = await AndroidBridge.startVpn(
          port,
          disallowedApps: bypassApps,
          appMode: bypassAppMode,
          mtu: vpnMtu,
          bypassLan: vpnBypassLan,
          ipv6: vpnIpv6,
        );
        if (!vpnRes.ok || vpnRes.sockSpec == null) {
          wantSystemProxy = false;
          throw FormatException(vpnRes.error ?? '未授予 Android VPN 权限，已取消开启。');
        }
        try {
          // Synchronously verify SCM_RIGHTS TUN fd handoff inside the resident core!
          final api = _api;
          if (api == null) {
            throw const FormatException('内核控制接口未就绪。');
          }
          await api.attachAndroidTun(sock: vpnRes.sockSpec!, mtu: vpnMtu);
          core.tunDevice = 'android-vpn';
          core.tunError = null;
          systemProxy = true;
          _log(
            LogSource.system,
            '已热挂载 Android 全流量 L3 TUN VPN（MTU $vpnMtu，本地端口 $port，内核常驻零重启）',
          );
        } catch (err) {
          wantSystemProxy = false;
          systemProxy = false;
          core.tunDevice = null;
          await AndroidBridge.stopVpn();
          applyFailure = _message(err);
          rethrow;
        }
      } else {
        wantSystemProxy = false;
        systemProxy = false;
        try {
          await _api?.detachAndroidTun();
        } catch (_) {}
        core.tunDevice = null;
        await AndroidBridge.stopVpn();
        if (!autoStartCore && core.hasProcess) {
          await core.stop();
          await _clearAndroidCoreSession();
          _log(LogSource.system, '已断开 Android VPN 并停止内核，释放全部本地端口与系统路由。');
        } else {
          _log(LogSource.system, '已热断开 Android VPN（AvenRoute 内核保持常驻运行于隔离端口）。');
        }
      }
      return;
    }
    if (enable) {
      wantSystemProxy = true;
      if (!running) {
        await _launch(applied, version);
        await refreshRuntimeState(restoreSelections: true);
      }
      final server = core.systemProxyAddress;
      if (server == null) {
        wantSystemProxy = false;
        throw const FormatException('当前配置没有监听 HTTP 或 Mixed 端口，无法开启系统代理。');
      }
      native.setSystemProxy(
        enable: true,
        server: server,
        statePath: _sysProxyBackupPath,
        bypass: effectiveBypass,
      );
      systemProxy = true;
      _log(LogSource.system, '已开启 Windows 系统代理：$server');
    } else {
      wantSystemProxy = false;
      native.setSystemProxy(enable: false, statePath: _sysProxyBackupPath);
      systemProxy = false;
      _log(LogSource.system, '已关闭 Windows 系统代理并恢复原有系统设置。');
    }
  });

  static String _leadingIndent(String line) {
    final trimmedLen = line.trimLeft().length;
    return line.substring(0, line.length - trimmedLen);
  }

  static String _setYamlTunEnable(String yamlText, bool enable) {
    final lines = const LineSplitter().convert(yamlText);
    final out = <String>[];
    var inTun = false;
    var replacedEnable = false;
    var tunIndent = '  ';
    var sawTunChild = false;
    for (final line in lines) {
      final trimmed = line.trim();
      final isTopLevel =
          !line.startsWith(' ') &&
          !line.startsWith('\t') &&
          trimmed.isNotEmpty &&
          !trimmed.startsWith('#');
      if (isTopLevel) {
        if (inTun && !replacedEnable) {
          out.add('${tunIndent}enable: $enable');
          replacedEnable = true;
        }
        inTun = trimmed == 'tun:';
        if (inTun) {
          tunIndent = '  ';
          sawTunChild = false;
        }
      } else if (inTun && trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        final ind = _leadingIndent(line);
        if (!sawTunChild && ind.isNotEmpty) {
          tunIndent = ind;
          sawTunChild = true;
        }
        if (ind == tunIndent && trimmed.startsWith('enable:')) {
          out.add('${ind}enable: $enable');
          replacedEnable = true;
          continue;
        }
      }
      out.add(line);
    }
    if (inTun && !replacedEnable) {
      out.add('${tunIndent}enable: $enable');
      replacedEnable = true;
    }
    if (!replacedEnable) {
      out
        ..add('')
        ..add('tun:')
        ..add('  enable: $enable')
        ..add('  device: AvenRoute')
        ..add('  mtu: 1500')
        ..add('  auto-route: true')
        ..add('  dns-hijack:')
        ..add('    - any:53');
    }
    return '${out.join('\n')}\n';
  }

  Future<void> setTunMode(bool enable) {
    if (Platform.isAndroid) {
      return setSystemProxy(enable);
    }
    return _operation(() async {
      if (!draft.isYaml) {
        throw const FormatException(
          'TUN 模式需要 Mihomo YAML 配置。请先在「配置」页导入订阅或新建 YAML。',
        );
      }
      final next = Profile(draft.name, _setYamlTunEnable(draft.text, enable));
      await _applyProfileInternal(
        next,
        autoStart: enable,
        library: _syncActiveProfileText(next),
        targetId: activeProfileId,
        requestedTun: enable,
      );
      if (applyFailure == null) {
        configurationMessage = enable
            ? 'TUN 虚拟网卡已就绪（${core.tunDevice}）。'
            : '已关闭 TUN 虚拟网卡。';
        _log(LogSource.system, configurationMessage!);
      }
    });
  }

  Future<void> setRouteMode(String mode) async {
    final api = _api;
    if (api == null || !running) {
      routeMode = mode;
      notifyListeners();
      return;
    }
    try {
      await api.patchMode(mode);
      if (api != _controller) return;
      routeMode = mode;
      _log(LogSource.system, '已切换运行模式为：$mode');
      notifyListeners();
    } catch (error) {
      proxyMessage = '切换模式失败：${_message(error)}';
      notifyListeners();
    }
  }

  Future<void> selectProxy(String groupName, String memberName) async {
    final api = _api;
    if (api == null || !running || _disposed) return;
    final prevSelected = selectedProxies[groupName];
    final prevNode = proxies[groupName];
    // Optimistic UI update: instant feedback with zero global busy lock.
    selectedProxies[groupName] = memberName;
    if (prevNode != null) {
      proxies = {
        ...proxies,
        groupName: ProxyNodeInfo(
          name: prevNode.name,
          type: prevNode.type,
          delayMs: prevNode.delayMs,
          now: memberName,
          icon: prevNode.icon,
          all: prevNode.all,
        ),
      };
    }
    proxyMessage = '已将「$groupName」切换为「$memberName」。';
    notifyListeners();
    try {
      await api.selectProxy(groupName, memberName);
      unawaited(_persist());
    } catch (error) {
      if (prevSelected != null) {
        selectedProxies[groupName] = prevSelected;
      } else {
        selectedProxies.remove(groupName);
      }
      if (prevNode != null) {
        proxies = {...proxies, groupName: prevNode};
      }
      proxyMessage = '切换节点失败：${_message(error)}';
      notifyListeners();
    }
  }

  void _stopBatch() {
    _batch?.dispose();
    _batch = null;
    testingDelays = false;
    testingGroupName = null;
    testingNodes.clear();
  }

  void cancelDelayTests() {
    _stopBatch();
    proxyMessage = '已停止测速，保留已完成的结果。';
    notifyListeners();
  }

  Future<bool> testDelay(
    String proxyName, {
    bool notify = true,
    ClashApiClient? batch,
  }) async {
    final api = batch ?? _api;
    if (api == null || (busy && batch == null) || !running) return false;
    bool current() => batch != null ? batch == _batch : api == _controller;
    testingNodes.add(proxyName);
    if (notify) notifyListeners();
    try {
      final ms = await api.testDelay(
        proxyName,
        url: proxyName.trim().toUpperCase() == 'DIRECT' ? null : delayTestUrl,
        timeoutMs: 5000,
      );
      if (!current()) return false;
      liveDelays[proxyName] = ms;
      liveDelayErrors.remove(proxyName);
      return ms != null && ms >= 0;
    } catch (error) {
      if (!current()) return false;
      liveDelays[proxyName] = -1;
      liveDelayErrors[proxyName] = _message(error);
      return false;
    } finally {
      testingNodes.remove(proxyName);
      if (notify && current()) {
        notifyListeners();
        if (showHealthScore) {
          unawaited(refreshRuntimeState(restoreSelections: false));
        }
      }
    }
  }

  Future<void> testGroupDelays(String groupName) async {
    final group = proxies[groupName];
    final api = _api;
    if (group == null || testingDelays || busy || api == null) return;
    final targets = group.all.where((m) => m != 'REJECT').toSet().toList();
    if (targets.isEmpty) return;
    final batch = _batch = ClashApiClient(api.baseUrl, secret: api.secret);
    testingDelays = true;
    testingGroupName = groupName;
    testingNodes.addAll(targets);
    proxyMessage = '正在并发测速「$groupName」（共 ${targets.length} 节点）…';
    notifyListeners();

    try {
      // Use AvenRoute's native 16-way Tokio concurrent group delay endpoint
      // (completes 50 nodes in ~1-2s and updates 10-sample health history & Smart selection!).
      final results = await batch.testGroupDelay(
        groupName,
        url: delayTestUrl,
        timeoutMs: 5000,
      );
      if (batch != _batch) return;
      var ok = 0;
      for (final target in targets) {
        final ms = results[target];
        if (ms != null && ms > 0) {
          liveDelays[target] = ms;
          liveDelayErrors.remove(target);
          ok++;
        } else {
          liveDelays[target] = -1;
        }
      }
      await refreshRuntimeState(restoreSelections: false);
      if (batch == _batch) {
        proxyMessage = '「$groupName」测速完成，连通 $ok / ${targets.length}。';
      }
    } catch (err) {
      if (batch == _batch) {
        proxyMessage = '测速失败：${_message(err)}';
      }
    } finally {
      if (_batch == batch) {
        _stopBatch();
        notifyListeners();
      }
    }
  }

  Future<void> setSmartTakeover(bool enabled) async {
    if (_disposed) return;
    smartTakeover = enabled;
    settingsMessage = enabled
        ? '已开启 Smart 智能接管模式（稳定与可用率优先，减少频繁切换）。'
        : '已关闭 Smart 智能接管模式（恢复常规最低延迟策略）。';
    notifyListeners();
    try {
      await _persist(smartTakeover: enabled);
    } catch (_) {}
    try {
      await _api?.patchSmartTakeover(enabled);
    } catch (_) {}
  }

  Future<void> setShowHealthScore(bool enabled) async {
    if (_disposed) return;
    showHealthScore = enabled;
    settingsMessage = enabled
        ? '已开启节点历史健康度（基于近 10 次测速记录评估稳定度，支持按健康度排序）。'
        : '已关闭节点历史健康度显示。';
    notifyListeners();
    try {
      await _persist(showHealthScore: enabled);
    } catch (_) {}
  }

  Future<void> updateProfileMetadata(
    String id, {
    required String name,
    String? sourceUrl,
  }) async {
    final idx = profiles.indexWhere((item) => item.id == id);
    if (idx < 0) return;
    final cleanName = name.trim().isEmpty ? profiles[idx].name : name.trim();
    final cleanUrl = (sourceUrl ?? '').trim().isEmpty
        ? null
        : SubscriptionFetcher.normalizeSubscriptionUrl(sourceUrl!);
    final updated = profiles[idx].copyWith(
      name: cleanName,
      sourceUrl: cleanUrl,
      updatedAt: DateTime.now().toIso8601String(),
    );
    final nextList = [...profiles];
    nextList[idx] = updated;
    profiles = nextList;
    if (activeProfileId == id) {
      draft = Profile(cleanName, draft.text);
      saved = Profile(cleanName, saved.text);
      applied = Profile(cleanName, applied.text);
    }
    configurationMessage = '已保存订阅信息「$cleanName」。';
    notifyListeners();
    await _persist(
      profiles: nextList,
      saved: activeProfileId == id ? saved : null,
      applied: activeProfileId == id ? applied : null,
    );
  }

  Future<void> switchProfile(String id) => _operation(() async {
    final target = profiles.firstWhere(
      (item) => item.id == id,
      orElse: () => throw const FormatException('找不到目标配置。'),
    );
    final next = target.toProfile();
    if (activeProfileId == id && running && next == applied && !dirty) return;
    configurationMessage = '正在切换到「${target.name}」…';
    notifyListeners();
    await _applyProfileInternal(
      next,
      autoStart: true,
      library: profiles,
      targetId: id,
    );
    if (applyFailure == null) {
      configurationMessage = '已切换并应用配置「${target.name}」。';
    }
  });

  Future<void> refreshProfile(String id) => _operation(() async {
    final index = profiles.indexWhere((item) => item.id == id);
    if (index < 0) throw const FormatException('找不到要刷新的订阅配置。');
    final existing = profiles[index];
    final url = existing.sourceUrl;
    if (url == null || url.trim().isEmpty) {
      throw const FormatException('此配置不是远程订阅，无法在线刷新。');
    }
    configurationMessage = '正在刷新订阅「${existing.name}」…';
    notifyListeners();

    // Fetch & parse first; on any failure, existing profile stays untouched!
    final localPort = running ? _parsePort(core.systemProxyAddress) : null;
    final fetched = await SubscriptionFetcher.fetchWithMeta(
      url,
      localProxyPort: localPort,
    );
    final res = native.importNodes(fetched.text, existingYaml: null);
    final yaml = res['yaml'] as String;
    final added = (res['added'] as int?) ?? 0;
    final updated = existing.copyWith(
      text: yaml,
      updatedAt: DateTime.now().toIso8601String(),
      userinfo: fetched.userinfo ?? existing.userinfo,
    );
    final nextList = [...profiles];
    nextList[index] = updated;
    if (activeProfileId == updated.id) {
      await _applyProfileInternal(
        updated.toProfile(),
        library: nextList,
        targetId: updated.id,
      );
      if (applyFailure != null) return;
    } else {
      await _persist(profiles: nextList);
      profiles = nextList;
    }
    configurationMessage = '订阅「${updated.name}」刷新成功（共 $added 个节点）。';
  });

  Future<void> deleteProfile(String id) => _operation(() async {
    final nextList = profiles.where((item) => item.id != id).toList();
    if (activeProfileId == id) {
      final fallback = nextList.firstOrNull;
      if (fallback == null && Platform.isAndroid && systemProxy) {
        // No subscriptions left: disconnect VPN cleanly so the phone returns to
        // normal direct internet instead of sitting on a 0-node default.yaml VPN.
        wantSystemProxy = false;
        systemProxy = false;
        try {
          await _api?.detachAndroidTun();
        } catch (_) {}
        core.tunDevice = null;
        await AndroidBridge.stopVpn();
      }
      await _applyProfileInternal(
        fallback?.toProfile() ?? exampleYaml,
        library: nextList,
        targetId: fallback?.id,
      );
      if (applyFailure != null) return;
      _selections.remove(id);
      configurationMessage = fallback == null
          ? '已删除最后一个订阅，已自动断开 VPN（请导入新订阅后再开启）。'
          : '已删除配置并自动切换至「${fallback.name}」。';
      return;
    } else {
      await _persist(profiles: nextList);
      profiles = nextList;
    }
    _selections.remove(id);
    configurationMessage = '已删除配置。';
  });

  Future<void> importNodes(
    String raw, {
    String? profileName,
    bool applyNow = true,
  }) => _operation(() async {
    final existing = (profileName == null && draft.isYaml) ? draft.text : null;
    final res = native.importNodes(raw, existingYaml: existing);
    final yaml = res['yaml'] as String;
    final added = (res['added'] as int?) ?? 0;
    final warnings = ((res['warnings'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toList();
    final name =
        profileName ??
        (draft.isYaml && draft.name != 'default.yaml'
            ? draft.name
            : 'imported-mihomo.yaml');
    final now = DateTime.now().toIso8601String();
    final id = 'local-${DateTime.now().millisecondsSinceEpoch}';
    final stored = StoredProfile(
      id: id,
      name: name,
      text: yaml,
      updatedAt: now,
    );
    final nextProfiles = [stored, ...profiles];
    final next = stored.toProfile();
    if (applyNow) {
      await _applyProfileInternal(
        next,
        autoStart: !Platform.isAndroid || running,
        library: nextProfiles,
        targetId: stored.id,
      );
      if (applyFailure != null) return;
    } else {
      await _persist(
        saved: next,
        profiles: nextProfiles,
        activeProfileId: stored.id,
        updateActiveId: true,
      );
      profiles = nextProfiles;
      activeProfileId = stored.id;
      draft = saved = next;
    }
    final warnSuffix = warnings.isEmpty ? '' : '\n${warnings.join('\n')}';
    proxyMessage = '成功导入 $added 个节点。$warnSuffix';
    configurationMessage = proxyMessage;
  });

  Future<void> importSubscriptionUrl(
    String url, {
    String? customName,
    bool applyNow = true,
  }) => _operation(() async {
    final trimmed = SubscriptionFetcher.normalizeSubscriptionUrl(url);
    configurationMessage = '正在拉取订阅…';
    proxyMessage = configurationMessage;
    notifyListeners();
    final localPort = running ? _parsePort(core.systemProxyAddress) : null;
    final fetched = await SubscriptionFetcher.fetchWithMeta(
      trimmed,
      localProxyPort: localPort,
    );
    final res = native.importNodes(fetched.text, existingYaml: null);
    final yaml = res['yaml'] as String;
    final added = (res['added'] as int?) ?? 0;
    final warnings = ((res['warnings'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toList();
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host.isNotEmpty == true ? uri!.host : 'subscription';
    final name = (customName != null && customName.trim().isNotEmpty)
        ? customName.trim()
        : '$host.yaml';
    final now = DateTime.now().toIso8601String();

    final existingIdx = profiles.indexWhere((p) => p.sourceUrl == trimmed);
    late final StoredProfile stored;
    late final List<StoredProfile> nextProfiles;
    if (existingIdx >= 0) {
      stored = profiles[existingIdx].copyWith(
        name: name,
        text: yaml,
        updatedAt: now,
        userinfo: fetched.userinfo ?? profiles[existingIdx].userinfo,
      );
      nextProfiles = [...profiles];
      nextProfiles[existingIdx] = stored;
    } else {
      stored = StoredProfile(
        id: 'sub-${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        text: yaml,
        sourceUrl: trimmed,
        updatedAt: now,
        userinfo: fetched.userinfo,
      );
      nextProfiles = [stored, ...profiles];
    }

    final next = stored.toProfile();
    if (applyNow) {
      await _applyProfileInternal(
        next,
        autoStart: !Platform.isAndroid || running,
        library: nextProfiles,
        targetId: stored.id,
      );
      if (applyFailure != null) return;
    } else {
      await _persist(
        saved: next,
        profiles: nextProfiles,
        activeProfileId: stored.id,
        updateActiveId: true,
      );
      profiles = nextProfiles;
      activeProfileId = stored.id;
      draft = saved = next;
    }
    final warnSuffix = warnings.isEmpty ? '' : '\n${warnings.join('\n')}';
    configurationMessage = '已从订阅导入「$name」（共 $added 个节点）。$warnSuffix';
    proxyMessage = configurationMessage;
  });

  Future<void> refreshRuntimeState({bool restoreSelections = false}) async {
    final api = _api;
    if (api == null || !running) return;
    try {
      final (cfg, payload) = await (api.getConfigs(), api.getProxies()).wait;
      if (_controller != api) return;
      _compatibleReload = cfg['compatible-reload'] == true;
      if (cfg['mode'] is String) {
        routeMode = cfg['mode'] as String;
      }
      proxies = payload.proxies;
      groupOrder = payload.groupOrder;
      if (restoreSelections && selectedProxies.isNotEmpty) {
        var restoredAny = false;
        for (final entry in selectedProxies.entries) {
          if (_controller != api) return;
          final group = proxies[entry.key];
          if (group != null &&
              group.isGroup &&
              group.all.contains(entry.value) &&
              group.now != entry.value) {
            try {
              await api.selectProxy(entry.key, entry.value);
              restoredAny = true;
            } catch (_) {}
          }
        }
        if (restoredAny) {
          final updated = await api.getProxies();
          if (_controller != api) return;
          proxies = updated.proxies;
          groupOrder = updated.groupOrder;
        }
      }
      if (_controller == api) notifyListeners();
    } catch (error) {
      if (_controller == api) {
        proxyMessage = '读取运行状态失败：${_message(error)}';
        notifyListeners();
      }
    }
  }

  void _recordTrafficSample(TrafficSnapshot next) {
    final now = DateTime.now();
    if (_lastTrafficAt != null) {
      final secs = now.difference(_lastTrafficAt!).inMilliseconds / 1000.0;
      if (secs > 0.1) {
        final dDown = (next.downloadTotal - _lastDownBytes).clamp(0, 1 << 40);
        final dUp = (next.uploadTotal - _lastUpBytes).clamp(0, 1 << 40);
        downBytesPerSec = dDown / secs;
        upBytesPerSec = dUp / secs;
        downSpeedHistory
          ..removeAt(0)
          ..add(downBytesPerSec);
        upSpeedHistory
          ..removeAt(0)
          ..add(upBytesPerSec);
      }
    }
    _lastDownBytes = next.downloadTotal;
    _lastUpBytes = next.uploadTotal;
    sampleRevision++;
    _lastTrafficAt = now;
    traffic = next;
  }

  Future<void> closeAllConnections() async {
    final api = _api;
    if (api == null || !running) return;
    try {
      await api.closeAllConnections();
      _log(LogSource.system, '已断开全部活跃连接（DELETE /connections）。');
      await _pollRuntime();
    } catch (error) {
      _log(LogSource.system, '断开连接失败：${_message(error)}');
    }
  }

  Future<void> _pollRuntime() async {
    if (_polling || _pollingPaused || _disposed || _restartingCore) return;
    if (Platform.isAndroid && !core.checkAttachedAlive()) {
      return;
    }
    final prevAppMem = appMemoryBytes;
    final prevCoreMem = coreMemoryBytes;
    _sampleMemory();
    final memChanged =
        (appMemoryBytes - prevAppMem).abs() >= (1 << 20) ||
        (coreMemoryBytes - prevCoreMem).abs() >= (512 << 10);
    final api = _api;
    if (api == null) {
      if (memChanged) notifyListeners();
      return;
    }
    _polling = true;
    try {
      final prevDown = downBytesPerSec;
      final prevUp = upBytesPerSec;
      final prevTotalDown = traffic.downloadTotal;
      final prevTotalUp = traffic.uploadTotal;
      final prevConns = traffic.activeConnections;
      final next = await api.getConnections();
      if (_controller != api) return;
      _recordTrafficSample(next);
      if (_guardTick % 2 == 0) {
        try {
          final stats = await api.fetchPolicyStats();
          if (_controller == api) policyStats = stats;
        } catch (_) {}
      }
      if (proxies.isEmpty) await refreshRuntimeState();
      _guardTick++;
      if (_guardTick % 30 == 0 &&
          downBytesPerSec == 0 &&
          upBytesPerSec == 0) {
        native.trimMemory();
        _sampleMemory();
      }
      if (Platform.isAndroid && systemProxy) {
        try {
          final vpnAlive = await AndroidBridge.isVpnRunning();
          if (!vpnAlive && systemProxy) {
            systemProxy = false;
            wantSystemProxy = false;
            core.tunDevice = null;
            try {
              await api.detachAndroidTun();
            } catch (_) {}
            _log(LogSource.system, 'Android VPN 已断开或被其他代理应用接管，已自动释放 TUN 通道。');
            notifyListeners();
          }
        } catch (_) {}
      }
      if (proxyGuardEnabled &&
          !Platform.isAndroid &&
          systemProxy &&
          running &&
          core.systemProxyAddress != null &&
          _guardTick % 10 == 0) {
        try {
          final guard = native.guardSystemProxy(
            core.systemProxyAddress!,
            bypass: effectiveBypass,
          );
          if (guard['repaired'] == true) {
            _log(
              LogSource.system,
              '系统代理守卫检测到外部修改，已自动恢复为 ${core.systemProxyAddress}。',
            );
          }
        } catch (_) {}
      }
      final trafficChanged =
          downBytesPerSec != prevDown ||
          upBytesPerSec != prevUp ||
          traffic.downloadTotal != prevTotalDown ||
          traffic.uploadTotal != prevTotalUp ||
          traffic.activeConnections != prevConns ||
          traffic.activeConnections > 0 ||
          downBytesPerSec > 0 ||
          upBytesPerSec > 0;
      if (_controller == api && (trafficChanged || memChanged)) {
        notifyListeners();
      }
    } catch (_) {
      if (_controller == api) {
        _lastTrafficAt = null;
        downBytesPerSec = upBytesPerSec = 0;
        notifyListeners();
      }
    } finally {
      _polling = false;
    }
  }

  Future<int> _allocateFreePort() async {
    final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = sock.port;
    await sock.close();
    return port;
  }

  static String _generateApiSecret() {
    final rng = Random.secure();
    return List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<String> _prepareYamlForLaunch(
    String text,
    ParsedConfig parsed, {
    bool reload = false,
  }) async {
    var updated = text.startsWith('\uFEFF') ? text.substring(1) : text;
    if (globalOverrideYaml.trim().isNotEmpty) {
      try {
        updated = native.mergeYaml(updated, globalOverrideYaml);
      } catch (error) {
        _log(LogSource.system, '应用全局 YAML 覆写失败（已忽略本次覆写）：${_message(error)}');
      }
    }
    if (allowLan) {
      if (RegExp(r'^allow-lan\s*:.*$', multiLine: true).hasMatch(updated)) {
        updated = updated.replaceFirst(
          RegExp(r'^allow-lan\s*:.*$', multiLine: true),
          'allow-lan: true',
        );
      } else {
        updated = 'allow-lan: true\n$updated';
      }
    }
    final effectiveAllowLan = parsed.allowLan || allowLan;
    final bindHost = effectiveAllowLan ? '0.0.0.0' : '127.0.0.1';
    final active = reload
        ? ParsedConfig.fromMap(native.parse(applied.text))
        : null;
    if (reload &&
        parsed.mixedPort > 0 &&
        parsed.mixedPort == active?.mixedPort &&
        core.mixed != null) {
      updated = updated.replaceFirst(
        RegExp(r'^mixed-port\s*:.*$', multiLine: true),
        'mixed-port: ${core.mixed!.split(':').last}',
      );
    } else if (!reload && parsed.mixedPort > 0) {
      final err = native.portError('$bindHost:${parsed.mixedPort}');
      if (err == 10048 || err == 10013) {
        final free = await _allocateFreePort();
        _log(
          LogSource.system,
          'Mixed 端口 ${parsed.mixedPort} 已被其他软件占用，本次运行自动改用 $free。',
        );
        updated = updated.replaceFirst(
          RegExp(r'^mixed-port\s*:.*$', multiLine: true),
          'mixed-port: $free',
        );
      }
    }
    if (parsed.externalController != null) {
      final ctrl = parsed.externalController!.trim();
      final colonIdx = ctrl.lastIndexOf(':');
      final rawHost = colonIdx > 0 ? ctrl.substring(0, colonIdx) : '127.0.0.1';
      var port = colonIdx >= 0
          ? (int.tryParse(ctrl.substring(colonIdx + 1)) ?? 9090)
          : 9090;
      var changedCtrl = rawHost != '127.0.0.1' && rawHost != 'localhost';
      if (reload && ctrl == active?.externalController && core.apiUrl != null) {
        port = Uri.parse(core.apiUrl!).port;
        changedCtrl = true;
      } else if (!reload && port > 0) {
        final err = native.portError('127.0.0.1:$port');
        if (err == 10048 || err == 10013) {
          final free = await _allocateFreePort();
          _log(
            LogSource.system,
            'API 端口 $port 已被其他软件占用，本次运行自动改用 127.0.0.1:$free。',
          );
          port = free;
          changedCtrl = true;
        }
      }
      if (changedCtrl) {
        updated = updated.replaceFirst(
          RegExp(r'^external-controller\s*:.*$', multiLine: true),
          'external-controller: 127.0.0.1:$port',
        );
      }
      // Enforce loopback-only + per-session random secret if config omits one
      if (parsed.secret == null || parsed.secret!.isEmpty) {
        final generated = reload
            ? (_activeSecret ?? _generateApiSecret())
            : _generateApiSecret();
        if (!reload) _activeSecret = generated;
        if (RegExp(r'^secret\s*:.*$', multiLine: true).hasMatch(updated)) {
          updated = updated.replaceFirst(
            RegExp(r'^secret\s*:.*$', multiLine: true),
            'secret: "$generated"',
          );
        } else {
          updated = 'secret: "$generated"\n$updated';
        }
      }
    }
    return updated;
  }

  Future<void> _launch(
    Profile profile,
    String version, {
    bool? androidL3Tun,
  }) async {
    final parsed = ParsedConfig.fromMap(native.parse(profile.text));
    _activeSecret = parsed.secret;
    routeMode = parsed.mode;
    final ext = parsed.isYaml ? 'yaml' : 'toml';
    var launchText = parsed.isYaml
        ? await _prepareYamlForLaunch(profile.text, parsed)
        : profile.text;
    // On Android, L3 TUN is ALWAYS attached dynamically via POST /tun/attach
    // with KazenloVpnService's unique per-session abstract socket, so never
    // enable static startup TUN or legacy @kazenlo_tun_fd during _launch().
    if (Platform.isAndroid && parsed.isYaml) {
      launchText = _prepareAndroidRuntimeYaml(
        launchText,
        enableTun: false,
      );
    }
    var effectiveParsed = parsed;
    if (Platform.isAndroid) {
      await _cleanupStaleAndroidCore();
      if (parsed.isYaml) {
        launchText = await _ensureFreeAndroidPorts(launchText);
        effectiveParsed = ParsedConfig.fromMap(native.parse(launchText));
      }
    }
    final snapshot = File(p.join(data.path, 'running-$pid.$ext'));
    await snapshot.writeAsString(launchText, flush: true);
    try {
      await core.launch(
        _executable(version),
        snapshot,
        version,
        effectiveParsed,
      );
      if (Platform.isAndroid && core.pid != null) {
        await _saveAndroidCoreSession();
      }
      if (rewriteConfig['enabled'] == true) {
        unawaited(_api?.updateRewriteConfig(rewriteConfig));
      }
      if (smartTakeover) {
        unawaited(_api?.patchSmartTakeover(true));
      }
    } finally {
      try {
        await snapshot.delete();
      } on FileSystemException catch (error) {
        _log(LogSource.system, '无法删除临时配置。$error');
      }
    }
  }

  Future<bool> _reload(Profile candidate, ParsedConfig parsed) async {
    final api = _api;
    if (api == null || !parsed.isYaml || !applied.isYaml) {
      return false;
    }
    if (!Platform.isAndroid && !_compatibleReload) {
      return false;
    }
    final snapshot = File(p.join(data.path, 'switch-$pid.yaml'));
    var text = await _prepareYamlForLaunch(
      candidate.text,
      parsed,
      reload: true,
    );
    if (Platform.isAndroid) {
      text = _prepareAndroidRuntimeYaml(text, enableTun: false);
    }
    try {
      await snapshot.writeAsString(text, flush: true);
      if (Platform.isAndroid) {
        // On Android, keep the core resident and hot-swap the router in-place
        // (ignores port/redir differences instead of killing/restarting the core).
        try {
          await api.reloadHot(snapshot.path);
          if (api != _controller) throw StateError('切换期间内核已退出。');
          return true;
        } catch (err) {
          final msg = _message(err).toLowerCase();
          if (msg.contains('requires a restart')) {
            _log(LogSource.system, '热重载提示需要重启内核（${_message(err)}），正在自动平滑重启切换…');
            return false;
          }
          rethrow;
        }
      }
      final switched = await api.reloadCompatible(snapshot.path);
      if (api != _controller) throw StateError('切换期间内核已退出。');
      return switched;
    } finally {
      try {
        await snapshot.delete();
      } on FileSystemException {
        _log(LogSource.system, '无法删除切换临时文件。');
      }
    }
  }

  Future<void> _applyProfileInternal(
    Profile candidate, {
    bool autoStart = false,
    bool? requestedTun,
    List<StoredProfile>? library,
    String? targetId,
  }) async {
    final previous = applied;
    final wasRunning = running;
    final keepSysProxy = wantSystemProxy;
    _restartingCore = true;
    _stopBatch();
    proxyMessage = null;
    bool changed = false;
    try {
      final parsed = ParsedConfig.fromMap(native.parse(candidate.text));
      final hot = requestedTun == null && await _reload(candidate, parsed);
      changed = true;
      if (hot) {
        _resetSession();
        _log(LogSource.system, '已热切换配置，保留当前连接。');
      } else {
        if (core.hasProcess) await core.stop();
        await _launch(candidate, version);
        if (requestedTun == true && !await core.waitForTunReady()) {
          throw FormatException(
            core.tunError ?? 'TUN 未就绪，请检查管理员权限和 wintun.dll。',
          );
        }
        if (requestedTun == false && tunEnabled) {
          throw const FormatException('TUN 仍处于启用状态。');
        }
        if (!wasRunning && !autoStart) await core.stop();
      }
      if (!hot && keepSysProxy && running) {
        if (Platform.isAndroid) {
          systemProxy = true;
          await _reapplyAndroidVpnIfActive('内核重载后恢复 TUN');
        } else {
          _restoreSystemProxy();
        }
      }
      await _persist(
        applied: candidate,
        saved: library == null ? null : candidate,
        profiles: library,
        activeProfileId: targetId,
        updateActiveId: library != null,
      );
      if (library != null) {
        profiles = library;
        activeProfileId = targetId;
        draft = saved = candidate;
      }
      applied = candidate;
      applyFailure = null;
      configurationMessage = '已应用配置。';
      proxyMessage = null;
      if (running) await refreshRuntimeState(restoreSelections: true);
    } catch (error) {
      final action = requestedTun == null ? '应用' : '切换 TUN';
      applyFailure = '$action失败。${_message(error)}';
      // A lost reply may follow a successful swap. Re-establish the last
      // committed policy, but leave an explicitly rejected reload untouched.
      if (changed || error is IOException || error is TimeoutException) {
        if (!wasRunning && core.hasProcess) await core.stop();
        await _restore(previous, version, wasRunning);
      }
      configurationMessage = applyFailure;
      proxyMessage = applyFailure;
    } finally {
      _restartingCore = false;
      if (!running && systemProxy) _onCoreChanged();
    }
  }

  void _restoreSystemProxy() {
    if (Platform.isAndroid) {
      systemProxy = wantSystemProxy;
      return;
    }
    final address = core.systemProxyAddress;
    if (address == null) throw const FormatException('系统代理需要 HTTP 或 Mixed 入口。');
    native.setSystemProxy(
      enable: true,
      server: address,
      statePath: _sysProxyBackupPath,
      bypass: effectiveBypass,
    );
    systemProxy = true;
  }

  Future<void> apply() => _operation(() async {
    configurationMessage = null;
    final candidate = draft;
    try {
      native.parse(candidate.text);
    } catch (error) {
      final reason = _message(error);
      configurationMessage = '配置校验失败。\n$reason';
      applyFailure = configurationMessage;
      _log(LogSource.system, configurationMessage!);
      return;
    }
    await _applyProfileInternal(candidate, autoStart: false);
  });

  Future<void> _restore(
    Profile previous,
    String previousVersion,
    bool wasRunning,
  ) async {
    if (!wasRunning) return;
    try {
      if (core.hasProcess) await core.stop();
      await _launch(previous, previousVersion);
      if (wantSystemProxy) _restoreSystemProxy();
      await refreshRuntimeState(restoreSelections: true);
      applyFailure = '$applyFailure\n已恢复上一份可用配置和内核。';
    } catch (error) {
      applyFailure = '$applyFailure\n恢复失败。${_message(error)}';
    }
    _log(LogSource.system, applyFailure!);
  }

  Future<void> checkAppUpdate({bool silent = false}) async {
    if (!Platform.isAndroid || checkingAppUpdate || _disposed) return;
    checkingAppUpdate = true;
    if (!silent) {
      appUpdateStatus = '正在检查 GitHub 最新版本…';
      notifyListeners();
    }
    final proxyAddr = running ? core.systemProxyAddress : null;
    final candidates = <String?>[
      if (proxyAddr != null && proxyAddr.isNotEmpty) proxyAddr,
      null,
    ];
    Object? lastErr;
    for (final proxy in candidates) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10)
        ..findProxy = (_) => proxy != null ? 'PROXY $proxy' : 'DIRECT';
      try {
        final req = await client
            .getUrl(
              Uri.parse(
                'https://api.github.com/repos/kurumitokisaki12666/Kazenlo/releases/latest',
              ),
            )
            .timeout(const Duration(seconds: 12));
        req.headers.set('Accept', 'application/vnd.github+json');
        req.headers.set('User-Agent', 'Kazenlo/$appVersion');
        final resp = await req.close().timeout(const Duration(seconds: 12));
        if (resp.statusCode != 200) {
          throw FormatException('GitHub API 返回 HTTP ${resp.statusCode}');
        }
        final body = await resp.transform(utf8.decoder).join();
        final raw = jsonDecode(body) as Map<String, dynamic>;
        final tag = (raw['tag_name'] ?? '').toString().trim();
        final remoteVer = tag.startsWith('v') || tag.startsWith('V')
            ? tag.substring(1)
            : tag;
        final notes = (raw['body'] ?? '').toString().trim();
        final assets = (raw['assets'] as List?) ?? const [];
        Map<String, dynamic>? apkAsset;
        for (final item in assets) {
          if (item is Map<String, dynamic>) {
            final name = (item['name'] ?? '').toString().toLowerCase();
            if (name.endsWith('.apk') && name.contains('arm64')) {
              apkAsset = item;
              break;
            }
          }
        }
        apkAsset ??= assets
            .whereType<Map<String, dynamic>>()
            .cast<Map<String, dynamic>?>()
            .firstWhere(
              (a) => (a?['name'] ?? '').toString().toLowerCase().endsWith('.apk'),
              orElse: () => null,
            );
        if (remoteVer.isNotEmpty &&
            _compareSemver(remoteVer, appVersion) > 0 &&
            apkAsset != null) {
          appUpdate = AppReleaseUpdate(
            version: remoteVer,
            tagName: tag,
            assetName: (apkAsset['name'] ?? 'Kazenlo-$remoteVer.apk').toString(),
            downloadUrl: (apkAsset['browser_download_url'] ?? '').toString(),
            sizeBytes: (apkAsset['size'] as int?) ?? 0,
            notes: notes,
          );
          appUpdateStatus = '发现新版本 v$remoteVer（点击下方按钮直接下载安装）。';
        } else {
          appUpdate = null;
          appUpdateStatus = '当前已是最新版本（v$appVersion）。';
        }
        lastErr = null;
        break;
      } catch (err) {
        lastErr = err;
      } finally {
        client.close(force: true);
      }
    }
    if (lastErr != null && !silent) {
      appUpdateStatus = '检查更新失败：${_message(lastErr)}';
    }
    checkingAppUpdate = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> downloadAndInstallAppUpdate() async {
    final rel = appUpdate;
    if (!Platform.isAndroid || rel == null || downloadingAppUpdate || _disposed) {
      return;
    }
    downloadingAppUpdate = true;
    appUpdateProgress = 0;
    appUpdateStatus = '正在下载 ${rel.assetName}…';
    notifyListeners();

    final updateDir = Directory(p.join(data.path, 'updates'));
    if (!await updateDir.exists()) {
      await updateDir.create(recursive: true);
    }
    final apkFile = File(p.join(updateDir.path, rel.assetName));
    final tmpFile = File('${apkFile.path}.part');
    final proxyAddr = running ? core.systemProxyAddress : null;
    final candidates = <String?>[
      if (proxyAddr != null && proxyAddr.isNotEmpty) proxyAddr,
      null,
    ];
    Object? lastErr;
    for (final proxy in candidates) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15)
        ..findProxy = (_) => proxy != null ? 'PROXY $proxy' : 'DIRECT';
      IOSink? sink;
      try {
        final req = await client
            .getUrl(Uri.parse(rel.downloadUrl))
            .timeout(const Duration(seconds: 20));
        req.headers.set('User-Agent', 'Kazenlo/$appVersion');
        final resp = await req.close().timeout(const Duration(seconds: 20));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw FormatException('下载失败（HTTP ${resp.statusCode}）');
        }
        final total = resp.contentLength > 0 ? resp.contentLength : rel.sizeBytes;
        sink = tmpFile.openWrite();
        var received = 0;
        var lastNotify = 0;
        await for (final chunk in resp) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            appUpdateProgress = (received / total).clamp(0.0, 1.0);
          }
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastNotify >= 150) {
            lastNotify = now;
            final mb = (received / (1024 * 1024)).toStringAsFixed(1);
            final totMb = total > 0
                ? '/ ${(total / (1024 * 1024)).toStringAsFixed(1)} MB'
                : 'MB';
            appUpdateStatus = '正在下载 ${rel.assetName}（$mb $totMb）…';
            if (!_disposed) notifyListeners();
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (await apkFile.exists()) await apkFile.delete();
        await tmpFile.rename(apkFile.path);
        appUpdateProgress = 1.0;
        appUpdateStatus = '下载完成，正在调起系统安装器…';
        if (!_disposed) notifyListeners();
        await AndroidBridge.installApk(apkFile.path);
        lastErr = null;
        break;
      } catch (err) {
        lastErr = err;
        try {
          await sink?.close();
        } catch (_) {}
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      } finally {
        client.close(force: true);
      }
    }
    if (lastErr != null) {
      appUpdateStatus = '下载或安装失败：${_message(lastErr)}';
    }
    downloadingAppUpdate = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> checkUpdates() async {
    if (Platform.isAndroid) {
      update = null;
      updateMessage = 'Android 随附原生 AvenRoute v$baseline（含全流量 L3 TUN）。';
      notifyListeners();
      return;
    }
    if (checking) return;
    checking = true;
    updateMessage = '正在检查官方发布…';
    notifyListeners();
    final current = version;
    try {
      final result = await NativeCore.stage(
        current,
        p.join(data.path, 'kernels'),
      );
      if (_disposed || version != current) return;
      if (result['available'] == true) {
        update = CoreRelease(
          result['version'] as String,
          result['path'] as String,
        );
        updateMessage = 'v${update!.version} 已下载并通过 SHA-256 校验。';
      } else {
        update = null;
        updateMessage = 'v$current 已是最新版本。';
      }
    } catch (error) {
      updateMessage = '暂时无法检查内核更新。请重试或查看日志。';
      _log(LogSource.system, '检查更新失败。${_message(error)}');
    } finally {
      checking = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> installUpdate() => _operation(() async {
    final candidate = update;
    if (candidate == null || checking) return;
    final previous = version;
    final wasRunning = running;
    if (!await File(candidate.path).exists()) {
      updateMessage = '找不到下载的内核，请重新检查更新。';
      return;
    }
    try {
      if (core.hasProcess) await core.stop();
      await _launch(applied, candidate.version);
      if (!wasRunning) await core.stop();
      await _persist(version: candidate.version);
      version = candidate.version;
      update = null;
      applyFailure = null;
      updateMessage = '已安装内核 v$version。';
    } catch (error) {
      applyFailure = '内核更新失败。${_message(error)}';
      updateMessage = applyFailure!;
      await _restore(applied, previous, wasRunning);
      _log(LogSource.system, updateMessage);
    }
  });

  Future<void> refreshPolicyStats() async {
    final api = _api;
    if (api == null) return;
    try {
      final stats = await api.fetchPolicyStats();
      if (_controller == api) {
        policyStats = stats;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> resetPolicyStats() async {
    final api = _api;
    if (api == null) return;
    try {
      await api.resetPolicyStats();
      if (_controller == api) {
        policyStats = await api.fetchPolicyStats();
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Ensures Android runtime YAML has clean TUN + DNS hijack configuration:
  /// - When VPN is off (`enableTun == false`), forces `tun.enable: false` so
  ///   imported templates with `tun: enable: true` never crash on Android.
  /// - When VPN is on (`enableTun == true`), forces `tun.enable: true`,
  ///   `auto-route: false`, `dns-hijack: ['any:53']`, and ensures `dns.enable: true`
  ///   so Android games and raw TCP/UDP apps resolve DNS reliably through AvenRoute.
  static String _prepareAndroidRuntimeYaml(
    String yamlText, {
    required bool enableTun,
  }) {
    // Strip Linux-only transparent proxy ports that are unsupported on Android,
    // and ensure DNS is enabled so dynamically-attached Android TUN resolves DNS reliably.
    var out = _setYamlTunEnable(yamlText, enableTun);
    final lines = const LineSplitter().convert(out);
    final result = <String>[];
    var inTun = false;
    var tunIndent = '  ';
    var sawTunChild = false;
    var hasDnsHijack = false;
    var hasAutoRoute = false;
    var hasDnsSection = false;
    var inDns = false;
    var dnsIndent = '  ';
    var sawDnsChild = false;
    var hasDnsEnable = false;

    void flushTunDefaults() {
      if (!enableTun) return;
      if (!hasAutoRoute) result.add('${tunIndent}auto-route: false');
      if (!hasDnsHijack) result.add('${tunIndent}dns-hijack: ["any:53"]');
    }

    void flushDnsDefaults() {
      if (!hasDnsEnable) result.add('${dnsIndent}enable: true');
    }

    for (final line in lines) {
      final trimmed = line.trim();
      final isTopLevel =
          !line.startsWith(' ') &&
          !line.startsWith('\t') &&
          trimmed.isNotEmpty &&
          !trimmed.startsWith('#');
      if (isTopLevel) {
        if (inTun) flushTunDefaults();
        if (inDns) flushDnsDefaults();
        if (trimmed.startsWith('redir-port:') ||
            trimmed.startsWith('tproxy-port:')) {
          inTun = false;
          inDns = false;
          continue;
        }
        if (trimmed.startsWith('external-controller:')) {
          final rewritten = line
              .replaceAll('0.0.0.0:', '127.0.0.1:')
              .replaceAll('[::]:', '127.0.0.1:');
          result.add(rewritten);
          inTun = false;
          inDns = false;
          continue;
        }
        inTun = trimmed == 'tun:';
        if (inTun) {
          tunIndent = '  ';
          sawTunChild = false;
        }
        inDns = trimmed == 'dns:';
        if (inDns) {
          hasDnsSection = true;
          dnsIndent = '  ';
          sawDnsChild = false;
        }
        result.add(line);
        continue;
      }
      if (inTun && trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        final ind = _leadingIndent(line);
        if (!sawTunChild && ind.isNotEmpty) {
          tunIndent = ind;
          sawTunChild = true;
        }
        if (enableTun && ind == tunIndent) {
          if (trimmed.startsWith('auto-route:')) {
            result.add('${ind}auto-route: false');
            hasAutoRoute = true;
            continue;
          }
          if (trimmed.startsWith('dns-hijack:')) {
            hasDnsHijack = true;
          }
        }
      }
      if (inDns && trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        final ind = _leadingIndent(line);
        if (!sawDnsChild && ind.isNotEmpty) {
          dnsIndent = ind;
          sawDnsChild = true;
        }
        if (ind == dnsIndent && trimmed.startsWith('enable:')) {
          result.add('${ind}enable: true');
          hasDnsEnable = true;
          continue;
        }
        if (ind == dnsIndent && trimmed.startsWith('listen:')) {
          final rewritten = line
              .replaceAll('0.0.0.0:', '127.0.0.1:')
              .replaceAll('[::]:', '127.0.0.1:');
          result.add(rewritten);
          continue;
        }
      }
      result.add(line);
    }
    if (inTun) flushTunDefaults();
    if (inDns) flushDnsDefaults();

    if (!hasDnsSection) {
      result
        ..add('')
        ..add('dns:')
        ..add('  enable: true')
        ..add('  enhanced-mode: fake-ip')
        ..add('  fake-ip-filter:')
        ..add('    - "*.lan"')
        ..add('    - "*.local"')
        ..add('    - "localhost.ptlogin2.qq.com"')
        ..add('    - "+.stun.*.*"')
        ..add('    - "+.stun.*.*.*"')
        ..add('    - "+.stun.*.*.*.*"')
        ..add('    - "stun.*.*"')
        ..add('    - "stun.*.*.*"')
        ..add('    - "time.*.com"')
        ..add('    - "ntp.*.com"')
        ..add('    - "+.ntp.org.cn"')
        ..add('    - "*.msftconnecttest.com"')
        ..add('    - "*.msftncsi.com"')
        ..add('    - "+.srv.nintendo.net"')
        ..add('    - "+.stun.playstation.net"')
        ..add('    - "xbox.*.microsoft.com"')
        ..add('    - "+.battlenet.com.cn"')
        ..add('    - "*.mcdn.bilivideo.cn"')
        ..add('  nameserver:')
        ..add('    - 223.5.5.5')
        ..add('    - 119.29.29.29')
        ..add('  fallback:')
        ..add('    - 1.1.1.1')
        ..add('    - 8.8.8.8');
    }
    return result.join('\n');
  }

  static Future<bool> _isLoopbackPortFree(int port, {bool checkUdp = false}) async {
    if (port <= 0) return true;
    try {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      await s.close();
      if (checkUdp) {
        final u = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, port);
        u.close();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// On Android, keep Kazenlo on its own dedicated loopback ports (17890/19090/11053+)
  /// instead of Clash's default 7890/7891/7892/9090/1053/5353 so Kazenlo NEVER collides
  /// with or blocks FlClash / Clash Meta / other proxy apps on the same phone!
  Future<String> _ensureFreeAndroidPorts(String yamlText) async {
    final used = <int>{};
    Future<int> pickFree(int desired, String label, {bool checkUdp = false}) async {
      // Shift standard Clash/FlClash ports (+10000) on Android to guarantee zero
      // port contention with FlClash or other proxy clients (including DNS 1053/5353).
      var target = desired;
      if (target == 7890 ||
          target == 7891 ||
          target == 7892 ||
          target == 9090 ||
          target == 1053 ||
          target == 5353) {
        target = desired + 10000;
      } else if (target == 53) {
        target = 11053;
      }
      if (target > 0 &&
          !used.contains(target) &&
          await _isLoopbackPortFree(target, checkUdp: checkUdp)) {
        used.add(target);
        return target;
      }
      var free = await _allocateFreePort();
      while (used.contains(free)) {
        free = await _allocateFreePort();
      }
      used.add(free);
      _log(
        LogSource.system,
        '$label 端口 $desired 已切换至独立空闲端口 $free（不与其他代理软件冲突）。',
      );
      return free;
    }

    final lines = const LineSplitter().convert(yamlText);
    final out = <String>[];
    var inDns = false;
    for (final line in lines) {
      final trimmed = line.trim();
      final isTopLevel =
          !line.startsWith(' ') &&
          !line.startsWith('\t') &&
          trimmed.isNotEmpty &&
          !trimmed.startsWith('#');
      if (isTopLevel) {
        inDns = trimmed == 'dns:';
        final portMatch = RegExp(
          r'^(mixed-port|socks-port|port)\s*:\s*(\d+)',
        ).firstMatch(trimmed);
        if (portMatch != null) {
          final key = portMatch.group(1)!;
          final current = int.tryParse(portMatch.group(2)!) ?? 0;
          if (current > 0) {
            final nextPort = await pickFree(current, key);
            out.add('$key: $nextPort');
            continue;
          }
        }
        final ctrlMatch = RegExp(
          r'^external-controller\s*:\s*["\x27]?([^"\x27#\s]+)["\x27]?',
        ).firstMatch(trimmed);
        if (ctrlMatch != null) {
          final rawAddr = ctrlMatch.group(1)!;
          final colon = rawAddr.lastIndexOf(':');
          final current = colon >= 0
              ? (int.tryParse(rawAddr.substring(colon + 1)) ?? 9090)
              : 9090;
          final nextPort = await pickFree(current, 'external-controller');
          out.add('external-controller: 127.0.0.1:$nextPort');
          continue;
        }
      } else if (inDns && trimmed.startsWith('listen:')) {
        final ind = _leadingIndent(line);
        final listenMatch = RegExp(
          r'^listen\s*:\s*["\x27]?([^"\x27#\s]+)["\x27]?',
        ).firstMatch(trimmed);
        if (listenMatch != null) {
          final rawAddr = listenMatch.group(1)!;
          final colon = rawAddr.lastIndexOf(':');
          final current = colon >= 0
              ? (int.tryParse(rawAddr.substring(colon + 1)) ?? 1053)
              : 1053;
          final nextPort = await pickFree(current, 'dns.listen', checkUdp: true);
          out.add('${ind}listen: 127.0.0.1:$nextPort');
          continue;
        }
      }
      out.add(line);
    }
    return out.join('\n');
  }

  Future<void> _cleanupStaleAndroidCore() async {
    try {
      if (!await _corePidFile.exists()) return;
      final raw = (await _corePidFile.readAsString()).trim();
      final oldPid = int.tryParse(raw);
      if (oldPid == null || oldPid <= 1 || oldPid == pid || oldPid == core.pid) {
        return;
      }
      if (native.alive(oldPid)) {
        Process.killPid(oldPid, ProcessSignal.sigterm);
        await Future<void>.delayed(const Duration(milliseconds: 140));
        if (native.alive(oldPid)) {
          Process.killPid(oldPid, ProcessSignal.sigkill);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        _log(LogSource.system, '已清理残留内核进程 PID $oldPid，释放本地代理端口。');
      }
    } catch (_) {}
  }

  Future<void> updateRewriteConfig(Map<String, dynamic> next) async {
    if (_disposed) return;
    rewriteConfig = next;
    notifyListeners();
    try {
      await _persist(rewriteConfig: next);
    } catch (_) {}
    try {
      await _api?.updateRewriteConfig(next);
    } catch (_) {}
  }

  Future<void> setExcludeFromRecents(bool enabled) async {
    if (_disposed) return;
    excludeFromRecents = enabled;
    settingsMessage = enabled
        ? '已开启后台隐藏（最近任务中隐藏卡片，防止误划杀死内核）。'
        : '已关闭后台隐藏（恢复在最近任务中显示卡片）。';
    notifyListeners();
    if (Platform.isAndroid) {
      unawaited(AndroidBridge.setExcludeFromRecents(enabled));
    }
    try {
      await _persist(excludeFromRecents: enabled);
    } catch (_) {}
  }

  Future<void> _reapplyAndroidVpnIfActive(String reason) async {
    if (!Platform.isAndroid || !systemProxy) return;
    final port = _parsePort(core.systemProxyAddress) ?? 17890;
    try {
      await _api?.detachAndroidTun();
      final res = await AndroidBridge.startVpn(
        port,
        disallowedApps: bypassApps,
        appMode: bypassAppMode,
        mtu: vpnMtu,
        bypassLan: vpnBypassLan,
        ipv6: vpnIpv6,
      );
      if (res.ok && res.sockSpec != null) {
        await _api?.attachAndroidTun(sock: res.sockSpec!, mtu: vpnMtu);
        _log(LogSource.system, '已热更新 Android VPN（$reason，内核零重启）。');
      }
    } catch (err) {
      _log(LogSource.system, '更新 Android VPN 失败：${_message(err)}');
    }
  }

  Future<void> setBypassApps(List<String> packages, {String? mode}) async {
    if (_disposed) return;
    bypassApps = [...packages];
    if (mode != null) bypassAppMode = mode;
    settingsMessage = bypassAppMode == 'include'
        ? '已切换为白名单模式（仅代理 ${bypassApps.length} 个应用）。'
        : '已更新分应用绕过 VPN 列表（共 ${bypassApps.length} 个应用直连）。';
    notifyListeners();
    try {
      await _persist(bypassApps: bypassApps, bypassAppMode: bypassAppMode);
    } catch (_) {}
    await _reapplyAndroidVpnIfActive('分应用规则');
  }

  Future<void> setVpnNetworkOptions({
    int? mtu,
    bool? bypassLan,
    bool? ipv6,
  }) async {
    if (_disposed) return;
    if (mtu != null) vpnMtu = mtu.clamp(1280, 9000);
    if (bypassLan != null) vpnBypassLan = bypassLan;
    if (ipv6 != null) vpnIpv6 = ipv6;
    settingsMessage =
        '已更新 VPN 网络参数（MTU $vpnMtu · 绕过局域网 ${vpnBypassLan ? "开" : "关"} · IPv6 ${vpnIpv6 ? "开" : "关"}）。';
    notifyListeners();
    try {
      await _persist(
        vpnMtu: vpnMtu,
        vpnBypassLan: vpnBypassLan,
        vpnIpv6: vpnIpv6,
      );
    } catch (_) {}
    await _reapplyAndroidVpnIfActive('VPN 网络参数');
  }

  Future<void> setAutoStartCore(bool enabled) async {
    if (_disposed) return;
    autoStartCore = enabled;
    settingsMessage = enabled
        ? '已开启启动时自动运行常驻内核。'
        : '已关闭启动时自动运行内核，并已释放本地常驻进程与 VPN。';
    notifyListeners();
    try {
      await _persist(autoStartCore: enabled);
    } catch (_) {}
    // Clean rollback when user disables auto-start: stop VPN & resident core
    // so zero sockets or VPN services linger when switching to other proxy apps.
    if (Platform.isAndroid && !enabled) {
      wantSystemProxy = false;
      systemProxy = false;
      try {
        await _api?.detachAndroidTun();
      } catch (_) {}
      try {
        await AndroidBridge.stopVpn();
      } catch (_) {}
      if (core.hasProcess) {
        try {
          await core.stop();
        } catch (_) {}
      }
      await _clearAndroidCoreSession();
      notifyListeners();
    }
  }

  Future<void> setLiquidGlassBlur(bool enabled) async {
    if (_disposed) return;
    liquidGlassBlur = enabled;
    settingsMessage = enabled ? '已开启底部栏真液态玻璃磨砂。' : '已切换为省电半透明模式。';
    notifyListeners();
    try {
      await _persist(liquidGlassBlur: enabled);
    } catch (_) {}
  }

  Future<void> setDelayTestUrl(String url) async {
    final trimmed = url.trim();
    if (_disposed || trimmed.isEmpty) return;
    delayTestUrl = trimmed;
    settingsMessage = '已更新测速地址为 $trimmed。';
    notifyListeners();
    try {
      await _persist(delayTestUrl: trimmed);
    } catch (_) {}
  }

  Future<void> restartResidentCore() => _operation(() async {
    final wasVpn = systemProxy;
    if (Platform.isAndroid && wasVpn) {
      try {
        await _api?.detachAndroidTun();
      } catch (_) {}
      await AndroidBridge.stopVpn();
      systemProxy = false;
    }
    if (core.hasProcess) await core.stop();
    await _launch(applied, version, androidL3Tun: false);
    await refreshRuntimeState(restoreSelections: true);
    if (Platform.isAndroid && wasVpn) {
      final port = _parsePort(core.systemProxyAddress) ?? 7890;
      final res = await AndroidBridge.startVpn(
        port,
        disallowedApps: bypassApps,
        appMode: bypassAppMode,
        mtu: vpnMtu,
        bypassLan: vpnBypassLan,
        ipv6: vpnIpv6,
      );
      if (res.ok && res.sockSpec != null) {
        await _api?.attachAndroidTun(sock: res.sockSpec!, mtu: vpnMtu);
        core.tunDevice = 'android-vpn';
        systemProxy = true;
      }
    }
    settingsMessage = '常驻内核已重启就绪。';
  });

  Future<void> setPrivacyMode(bool enabled) async {
    if (_disposed) return;
    privacyMode = enabled;
    settingsMessage = enabled ? '已开启隐私脱敏打码模式。' : '已关闭隐私脱敏打码模式。';
    notifyListeners();
    try {
      await _persist(privacyMode: enabled);
    } catch (_) {}
  }

  Future<void> setAutostart({
    required bool enabled,
    required bool silent,
  }) => _operation(() async {
    final res = native.setAutostart(enabled: enabled, silent: silent);
    autostartEnabled = res.enabled;
    silentStart = res.silent;
    settingsMessage = res.enabled
        ? (res.silent ? '已开启开机自启（静默最小化到系统托盘）。' : '已开启开机自启。')
        : '已关闭开机自启。';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> setProxyGuard(bool enabled) => _operation(() async {
    await _persist(proxyGuardEnabled: enabled);
    proxyGuardEnabled = enabled;
    settingsMessage = enabled
        ? '已开启系统代理守卫（每 20 秒巡检并自动修复外部篡改）。'
        : '已关闭系统代理守卫。';
  });

  Future<void> setAllowLan(bool enabled) => _operation(() async {
    await _persist(allowLan: enabled);
    allowLan = enabled;
    if (running && applied.isYaml) {
      await _applyProfileInternal(applied, autoStart: true);
      if (applyFailure != null) return;
    }
    settingsMessage = enabled
        ? '已开启局域网接入（代理监听 0.0.0.0；控制 API 仍仅限本机回环）。'
        : '已关闭局域网接入（恢复仅本机 127.0.0.1 监听）。';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> setCustomBypass(String value) => _operation(() async {
    final normalized = value.trim();
    await _persist(customBypass: normalized);
    customBypass = normalized;
    if (systemProxy && running && core.systemProxyAddress != null) {
      native.setSystemProxy(
        enable: true,
        server: core.systemProxyAddress,
        statePath: _sysProxyBackupPath,
        bypass: effectiveBypass,
      );
    }
    settingsMessage = normalized.isEmpty
        ? '已恢复 Windows 默认系统代理绕过列表。'
        : '已更新系统代理绕过列表。';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> setGlobalOverrideYaml(String yaml) => _operation(() async {
    final trimmed = yaml.trim();
    if (trimmed.isNotEmpty) {
      native.mergeYaml('rules: []\n', trimmed);
    }
    await _persist(globalOverrideYaml: trimmed);
    globalOverrideYaml = trimmed;
    if (running && applied.isYaml) {
      await _applyProfileInternal(applied, autoStart: true);
      if (applyFailure != null) return;
    }
    settingsMessage = trimmed.isEmpty
        ? '已清空全局声明式 YAML 覆写。'
        : '已校验并应用全局声明式 YAML 覆写（订阅刷新后自动保留）。';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> refreshRules() async {
    final api = _api;
    if (api == null || !running) return;
    try {
      final snap = await api.getRules();
      if (_controller != api) return;
      rulesSnapshot = snap;
      notifyListeners();
    } catch (error) {
      _log(LogSource.system, '读取生效规则失败：${_message(error)}');
    }
  }

  Future<RuleDiagnoseResult?> diagnoseRule(
    String host, {
    int port = 443,
    String network = 'tcp',
  }) async {
    final api = _api;
    if (api == null || !running) {
      throw const FormatException('内核未运行，请先启动 AvenRoute 内核。');
    }
    if (host.trim().isEmpty) {
      throw const FormatException('请输入要诊断的域名或 IP 地址。');
    }
    return api.diagnoseRule(host.trim(), port: port, network: network);
  }

  Future<void> exportSanitizedDiagnostics() => _operation(() async {
    final lines = _history
        .map((e) => '[${e.source.label}] ${e.text}')
        .toList(growable: false);
    if (Platform.isAndroid) {
      final tmp = File(p.join(data.path, 'diag-$pid.txt'));
      try {
        native.sanitizeDiagnostics(
          configText: applied.text,
          logs: lines,
          outputPath: tmp.path,
          version: 'Kazenlo v$appVersion / AvenRoute v$version',
        );
        final text = await tmp.readAsString();
        final ok = await AndroidBridge.saveFileText(
          'kazenlo-diagnostics.txt',
          text,
        );
        if (ok) {
          settingsMessage = '已导出脱敏诊断报告（已自动隐藏密钥、密码、UUID 与订阅链接）。';
          _log(LogSource.system, settingsMessage!);
        }
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
      return;
    }
    final target = await NativeCore.chooseFile(saveAs: 'kazenlo-diagnostics.txt');
    if (target == null) return;
    native.sanitizeDiagnostics(
      configText: applied.text,
      logs: lines,
      outputPath: target,
      version: 'Kazenlo v$appVersion / AvenRoute v$version',
    );
    settingsMessage = '已导出脱敏诊断报告：$target（已自动隐藏密钥、密码、UUID 与订阅链接）。';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> exportBackup() => _operation(() async {
    await _persist();
    if (Platform.isAndroid) {
      final text = await _settings.readAsString();
      final ok = await AndroidBridge.saveFileText('kazenlo-backup.json', text);
      if (ok) {
        settingsMessage = '已导出全部配置与设置备份。';
        _log(LogSource.system, settingsMessage!);
      }
      return;
    }
    final target = await NativeCore.chooseFile(saveAs: 'kazenlo-backup.json');
    if (target == null) return;
    native.exportBackup(_settings.path, target);
    settingsMessage = '已导出全部配置与设置备份：$target';
    _log(LogSource.system, settingsMessage!);
  });

  Future<void> importBackup() => _operation(() async {
    if (Platform.isAndroid) {
      final picked = await AndroidBridge.pickOpenFileText();
      if (picked == null) return;
      final tmp = File(p.join(data.path, 'import-backup-$pid.json'));
      try {
        await tmp.writeAsString(picked['text']!, flush: true);
        native.importBackup(tmp.path, _settings.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    } else {
      final source = await NativeCore.chooseFile();
      if (source == null) return;
      native.importBackup(source, _settings.path);
    }
    final raw = jsonDecode(await _settings.readAsString()) as Map<String, dynamic>;
    if (raw['saved'] is Map) saved = draft = Profile.fromJson(raw['saved'] as Map);
    if (raw['applied'] is Map) applied = Profile.fromJson(raw['applied'] as Map);
    if (raw['theme'] is String) {
      theme = ThemeMode.values.byName(raw['theme'] as String);
      themeNotifier.value = theme;
    }
    if (raw['profiles'] is List) {
      profiles = (raw['profiles'] as List)
          .whereType<Map>()
          .map(StoredProfile.fromJson)
          .toList();
    }
    activeProfileId = raw['activeProfileId'] as String?;
    privacyMode = raw['privacyMode'] == true;
    allowLan = raw['allowLan'] == true;
    proxyGuardEnabled = raw['proxyGuardEnabled'] == true;
    customBypass = (raw['customBypass'] as String?) ?? '';
    globalOverrideYaml = (raw['globalOverrideYaml'] as String?) ?? '';
    if (running) {
      await _applyProfileInternal(applied, autoStart: true);
    }
    settingsMessage = '已成功从备份恢复配置与设置。';
    _log(LogSource.system, settingsMessage!);
  });
}
