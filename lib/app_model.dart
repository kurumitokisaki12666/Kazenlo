import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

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

  static const baseline = '0.3.0';
  static const logLimit = 1500;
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
  Map<String, String> selectedProxies = {};
  ThemeMode theme = ThemeMode.dark;
  final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.dark);
  var version = baseline;
  var busy = false;
  var checking = false;
  var systemProxy = false;
  var wantSystemProxy = false;
  var _restartingCore = false;
  var routeMode = 'rule';
  var updateMessage = '启动后检查 GitHub 官方发布。';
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
  TrafficSnapshot traffic = const TrafficSnapshot(
    uploadTotal: 0,
    downloadTotal: 0,
    activeConnections: 0,
  );
  final List<double> downSpeedHistory = List<double>.filled(30, 0, growable: true);
  final List<double> upSpeedHistory = List<double>.filled(30, 0, growable: true);
  double downBytesPerSec = 0;
  double upBytesPerSec = 0;
  int _lastUpBytes = 0;
  int _lastDownBytes = 0;
  DateTime? _lastTrafficAt;
  int appMemoryBytes = 0;
  int coreMemoryBytes = 0;
  int get totalMemoryBytes => appMemoryBytes + coreMemoryBytes;

  final _history = ListQueue<CoreLog>();
  List<CoreLog> get history => _history.toList(growable: false);
  bool get dirty => draft != saved;
  bool get unapplied => draft != applied;
  bool get running => core.phase == CorePhase.running;
  bool get tunEnabled => running && core.tunDevice != null;
  Profile get example => exampleYaml;
  File get _settings => File(p.join(data.path, 'settings.json'));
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

  ClashApiClient? get _api => core.apiUrl == null
      ? null
      : ClashApiClient(core.apiUrl!, secret: _activeSecret);

  File _executable(String version) => version == baseline
      ? File(p.join(bin, 'AvenRoute.exe'))
      : File(p.join(data.path, 'kernels', version, 'AvenRoute.exe'));

  static Future<AppModel> load({
    String? bundledDirectory,
    Directory? profileDirectory,
  }) async {
    final native = NativeCore(bundledDirectory: bundledDirectory);
    final jobError = native.installJob();
    if (jobError != 0) throw StateError('无法创建 Windows 进程清理任务（$jobError）。');
    final bin = bundledDirectory ?? p.dirname(Platform.resolvedExecutable);
    final override = Platform.environment['KAZENLO_DATA_DIR'];
    final portable = File(p.join(bin, 'portable.enabled')).existsSync();
    final local =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final data =
        profileDirectory ??
        Directory(
          override ??
              (portable ? p.join(bin, 'data') : p.join(local, 'Kazenlo')),
        );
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
        if (json['selectedProxies'] is Map) {
          model.selectedProxies = (json['selectedProxies'] as Map).map(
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
    }
    try {
      final rec = native.recoverSystemProxy(model._sysProxyBackupPath);
      if (rec['recovered'] == true) {
        model._log(
          LogSource.system,
          '检测到上次异常退出残留的系统代理，已自动恢复原有 Windows 代理设置。',
        );
      }
    } catch (error) {
      model._log(LogSource.system, '启动恢复系统代理检查失败：$error');
    }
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
      proxies = const {};
      coreMemoryBytes = 0;
      traffic = const TrafficSnapshot(
        uploadTotal: 0,
        downloadTotal: 0,
        activeConnections: 0,
      );
      if (systemProxy && !_restartingCore) {
        try {
          native.setSystemProxy(
            enable: false,
            statePath: _sysProxyBackupPath,
          );
        } catch (_) {}
        systemProxy = false;
        wantSystemProxy = false;
      }
    }
    _sampleMemory();
    notifyListeners();
  }

  void startUpdates() {
    _sampleMemory();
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
    if (running || busy || applied.text.trim().isEmpty) return;
    await toggleCore();
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    _pollTimer?.cancel();
    themeNotifier.dispose();
    if (systemProxy) {
      try {
        native.setSystemProxy(enable: false, statePath: _sysProxyBackupPath);
      } catch (_) {}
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
    notifyListeners();
  }

  Future<void> _persist({
    Profile? saved,
    Profile? applied,
    ThemeMode? theme,
    String? version,
    List<StoredProfile>? profiles,
    String? activeProfileId,
    bool updateActiveId = false,
    Map<String, String>? selectedProxies,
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
        'selectedProxies': selectedProxies ?? this.selectedProxies,
      }),
      flush: true,
    );
    await temp.rename(_settings.path);
  }

  Future<void> _operation(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      final msg = _message(error);
      configurationMessage = msg;
      proxyMessage = msg;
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

  Future<void> setTheme(ThemeMode mode) => _operation(() async {
    await _persist(theme: mode);
    theme = mode;
    themeNotifier.value = mode;
  });

  Future<void> toggleCore() => _operation(() async {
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

  Future<void> setSystemProxy(bool enable) => _operation(() async {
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

  static String _setYamlTunEnable(String yamlText, bool enable) {
    final lines = const LineSplitter().convert(yamlText);
    final out = <String>[];
    var inTun = false;
    var replacedEnable = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (!line.startsWith(' ') && !line.startsWith('\t') && trimmed.isNotEmpty) {
        if (inTun && !replacedEnable) {
          out.add('  enable: $enable');
          replacedEnable = true;
        }
        inTun = trimmed == 'tun:';
      }
      if (inTun && trimmed.startsWith('enable:')) {
        out.add('  enable: $enable');
        replacedEnable = true;
        continue;
      }
      out.add(line);
    }
    if (inTun && !replacedEnable) {
      out.add('  enable: $enable');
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

  Future<void> setTunMode(bool enable) => _operation(() async {
    if (!draft.isYaml) {
      throw const FormatException('TUN 模式需要 Mihomo YAML 配置。请先在「配置」页导入订阅或新建 YAML。');
    }
    final previousDraft = draft;
    final previousApplied = applied;
    final wasRunning = running;
    final next = Profile(draft.name, _setYamlTunEnable(draft.text, enable));

    if (!enable) {
      draft = next;
      final updatedProfiles = _syncActiveProfileText(next);
      await _persist(saved: next, profiles: updatedProfiles);
      profiles = updatedProfiles;
      saved = next;
      await _applyProfileInternal(next, autoStart: wasRunning);
      configurationMessage = '已关闭 TUN 虚拟网卡。';
      return;
    }

    // Attempt to start core with TUN enabled and verify actual adapter readiness
    applyFailure = null;
    if (core.hasProcess) await core.stop();
    try {
      await _launch(next, version);
    } catch (error) {
      applyFailure = 'TUN 启动失败：${_message(error)}';
      configurationMessage = applyFailure;
      await _restore(previousApplied, version, wasRunning);
      return;
    }

    final ready = await core.waitForTunReady();
    if (!ready) {
      final reason =
          core.tunError ?? '虚拟网卡未就绪（请确认程序目录存在 wintun.dll 并以管理员身份运行）。';
      applyFailure = 'TUN 虚拟网卡启动失败：$reason';
      configurationMessage = applyFailure;
      _log(LogSource.system, applyFailure!);
      // Roll back to non-TUN profile so regular proxy remains usable
      final rollback = Profile(
        previousDraft.name,
        _setYamlTunEnable(previousDraft.text, false),
      );
      draft = rollback;
      saved = rollback;
      applied = rollback;
      await _persist(saved: rollback, applied: rollback);
      if (core.hasProcess) await core.stop();
      if (wasRunning) {
        try {
          await _launch(rollback, version);
          await refreshRuntimeState(restoreSelections: true);
        } catch (_) {}
      }
      return;
    }

    draft = next;
    final updatedProfiles = _syncActiveProfileText(next);
    await _persist(saved: next, applied: next, profiles: updatedProfiles);
    profiles = updatedProfiles;
    saved = next;
    applied = next;
    await refreshRuntimeState(restoreSelections: true);
    configurationMessage = 'TUN 虚拟网卡已就绪（${core.tunDevice}）。';
    _log(LogSource.system, configurationMessage!);
  });

  Future<void> setRouteMode(String mode) async {
    final api = _api;
    if (api == null || !running) {
      routeMode = mode;
      notifyListeners();
      return;
    }
    try {
      await api.patchMode(mode);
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
    if (api == null || !running) return;
    try {
      await api.selectProxy(groupName, memberName);
      selectedProxies[groupName] = memberName;
      unawaited(_persist(selectedProxies: selectedProxies));
      proxyMessage = '已将「$groupName」切换为「$memberName」。';
      await refreshRuntimeState();
    } catch (error) {
      proxyMessage = '切换节点失败：${_message(error)}';
      notifyListeners();
    }
  }

  Future<bool> testDelay(String proxyName, {bool notify = true}) async {
    final api = _api;
    if (api == null || !running) return false;
    try {
      final ms = await api.testDelay(proxyName);
      liveDelays[proxyName] = ms;
      liveDelayErrors.remove(proxyName);
      if (notify) notifyListeners();
      return ms != null && ms >= 0;
    } catch (error) {
      liveDelays[proxyName] = -1;
      liveDelayErrors[proxyName] = _message(error);
      if (notify) notifyListeners();
      return false;
    }
  }

  Future<void> testGroupDelays(String groupName) async {
    final group = proxies[groupName];
    if (group == null || testingDelays || !running) return;
    testingDelays = true;
    proxyMessage = '正在测速「$groupName」…';
    notifyListeners();
    try {
      final targets = group.all.where((m) => m != 'REJECT').toList();
      var okCount = 0;
      var failCount = 0;
      var cursor = 0;
      var lastNotify = DateTime.now();

      void maybeNotify() {
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds >= 150) {
          lastNotify = now;
          notifyListeners();
        }
      }

      final workerCount = min(12, targets.length);
      Future<void> worker() async {
        while (cursor < targets.length && running) {
          final target = targets[cursor++];
          final ok = await testDelay(target, notify: false);
          if (ok) {
            okCount++;
          } else {
            failCount++;
          }
          maybeNotify();
        }
      }

      await Future.wait(List.generate(workerCount, (_) => worker()));
      proxyMessage =
          '「$groupName」测速完成：成功 $okCount / 失败 $failCount（悬停失败卡片可查看原因）。';
    } finally {
      testingDelays = false;
      notifyListeners();
    }
  }

  Future<void> switchProfile(String id) => _operation(() async {
    final target = profiles.firstWhere(
      (item) => item.id == id,
      orElse: () => throw const FormatException('找不到目标配置。'),
    );
    final previousDraft = draft;
    final previousSaved = saved;
    final previousActiveId = activeProfileId;
    final next = target.toProfile();
    await _applyProfileInternal(next, autoStart: true);
    if (applyFailure == null) {
      draft = next;
      saved = next;
      activeProfileId = target.id;
      await _persist(
        saved: next,
        applied: next,
        activeProfileId: target.id,
        updateActiveId: true,
      );
      configurationMessage = '已切换并应用配置「${target.name}」。';
    } else {
      draft = previousDraft;
      saved = previousSaved;
      activeProfileId = previousActiveId;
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
    final rawText = await SubscriptionFetcher.fetch(url);
    final res = native.importNodes(rawText, existingYaml: null);
    final yaml = res['yaml'] as String;
    final added = (res['added'] as int?) ?? 0;
    final updated = existing.copyWith(
      text: yaml,
      updatedAt: DateTime.now().toIso8601String(),
    );
    final nextList = [...profiles];
    nextList[index] = updated;
    profiles = nextList;

    if (activeProfileId == updated.id) {
      final nextProfile = updated.toProfile();
      draft = nextProfile;
      saved = nextProfile;
      await _persist(saved: nextProfile, profiles: nextList);
      await _applyProfileInternal(nextProfile, autoStart: running);
    } else {
      await _persist(profiles: nextList);
    }
    configurationMessage = '订阅「${updated.name}」刷新成功（共 $added 个节点）。';
  });

  Future<void> deleteProfile(String id) => _operation(() async {
    final nextList = profiles.where((item) => item.id != id).toList();
    profiles = nextList;
    if (activeProfileId == id) {
      if (nextList.isNotEmpty) {
        final fallback = nextList.first;
        activeProfileId = fallback.id;
        draft = fallback.toProfile();
        saved = draft;
        await _persist(
          saved: draft,
          profiles: nextList,
          activeProfileId: fallback.id,
          updateActiveId: true,
        );
        await _applyProfileInternal(draft, autoStart: running);
      } else {
        activeProfileId = null;
        draft = exampleYaml;
        saved = exampleYaml;
        await _persist(
          saved: exampleYaml,
          profiles: nextList,
          activeProfileId: null,
          updateActiveId: true,
        );
      }
    } else {
      await _persist(profiles: nextList);
    }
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
    profiles = nextProfiles;
    activeProfileId = stored.id;
    draft = next;
    await _persist(
      saved: next,
      profiles: nextProfiles,
      activeProfileId: stored.id,
      updateActiveId: true,
    );
    saved = next;
    final warnSuffix = warnings.isEmpty ? '' : '\n${warnings.join('\n')}';
    proxyMessage = '成功导入 $added 个节点。$warnSuffix';
    configurationMessage = proxyMessage;
    if (applyNow) {
      await _applyProfileInternal(next, autoStart: true);
    }
  });

  Future<void> importSubscriptionUrl(
    String url, {
    String? customName,
    bool applyNow = true,
  }) => _operation(() async {
    final trimmed = url.trim();
    configurationMessage = '正在拉取订阅…';
    proxyMessage = configurationMessage;
    notifyListeners();
    final rawText = await SubscriptionFetcher.fetch(trimmed);
    final res = native.importNodes(rawText, existingYaml: null);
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
      );
      nextProfiles = [stored, ...profiles];
    }

    final next = stored.toProfile();
    profiles = nextProfiles;
    activeProfileId = stored.id;
    draft = next;
    await _persist(
      saved: next,
      profiles: nextProfiles,
      activeProfileId: stored.id,
      updateActiveId: true,
    );
    saved = next;
    final warnSuffix = warnings.isEmpty ? '' : '\n${warnings.join('\n')}';
    configurationMessage = '已从订阅导入「$name」（共 $added 个节点）。$warnSuffix';
    proxyMessage = configurationMessage;
    if (applyNow) {
      await _applyProfileInternal(next, autoStart: true);
    }
  });

  Future<void> refreshRuntimeState({bool restoreSelections = false}) async {
    final api = _api;
    if (api == null || !running) return;
    try {
      final cfg = await api.getConfigs();
      if (cfg['mode'] is String) {
        routeMode = cfg['mode'] as String;
      }
      final payload = await api.getProxies();
      proxies = payload.proxies;
      groupOrder = payload.groupOrder;
      if (restoreSelections && selectedProxies.isNotEmpty) {
        var restoredAny = false;
        for (final entry in selectedProxies.entries) {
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
          proxies = updated.proxies;
          groupOrder = updated.groupOrder;
        }
      }
      traffic = await api.getConnections();
      notifyListeners();
    } catch (_) {}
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
    _sampleMemory();
    final api = _api;
    if (api == null || !running) {
      notifyListeners();
      return;
    }
    try {
      _recordTrafficSample(await api.getConnections());
      if (proxies.isEmpty) {
        final payload = await api.getProxies();
        proxies = payload.proxies;
        groupOrder = payload.groupOrder;
      }
      notifyListeners();
    } catch (_) {
      notifyListeners();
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

  Future<String> _prepareYamlForLaunch(String text, ParsedConfig parsed) async {
    var updated = text.startsWith('\uFEFF') ? text.substring(1) : text;
    final bindHost = parsed.allowLan ? '0.0.0.0' : '127.0.0.1';
    if (parsed.mixedPort > 0) {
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
      if (port > 0) {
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
        final generated = _generateApiSecret();
        _activeSecret = generated;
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

  Future<void> _launch(Profile profile, String version) async {
    final parsed = ParsedConfig.fromMap(native.parse(profile.text));
    _activeSecret = parsed.secret;
    routeMode = parsed.mode;
    final ext = parsed.isYaml ? 'yaml' : 'toml';
    final launchText = parsed.isYaml
        ? await _prepareYamlForLaunch(profile.text, parsed)
        : profile.text;
    final snapshot = File(p.join(data.path, 'running-$pid.$ext'));
    await snapshot.writeAsString(launchText, flush: true);
    try {
      await core.launch(_executable(version), snapshot, version, parsed);
    } finally {
      try {
        await snapshot.delete();
      } on FileSystemException catch (error) {
        _log(LogSource.system, '无法删除临时配置。$error');
      }
    }
  }

  Future<void> _applyProfileInternal(
    Profile candidate, {
    bool autoStart = false,
  }) async {
    final previous = applied;
    final wasRunning = running || autoStart;
    final keepSysProxy = wantSystemProxy;
    _restartingCore = true;
    try {
      if (core.hasProcess) await core.stop();
      liveDelays.clear();
      liveDelayErrors.clear();
      await _launch(candidate, version);
      if (!wasRunning) {
        await core.stop();
      } else {
        await refreshRuntimeState(restoreSelections: true);
      }
      await _persist(applied: candidate);
      applied = candidate;
      applyFailure = null;
      configurationMessage = '已应用配置。';
      if (keepSysProxy && running && core.systemProxyAddress != null) {
        native.setSystemProxy(
          enable: true,
          server: core.systemProxyAddress,
          statePath: _sysProxyBackupPath,
        );
        systemProxy = true;
      }
    } catch (error) {
      applyFailure = '应用失败。${_message(error)}';
      await _restore(previous, version, wasRunning);
      configurationMessage = applyFailure;
      proxyMessage = applyFailure;
    } finally {
      _restartingCore = false;
    }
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
      applyFailure = '$applyFailure\n已恢复上一份可用配置和内核。';
    } catch (error) {
      applyFailure = '$applyFailure\n恢复失败。${_message(error)}';
    }
    _log(LogSource.system, applyFailure!);
  }

  Future<void> checkUpdates() async {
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
      if (version != current) return;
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
      notifyListeners();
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
}
