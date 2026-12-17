import 'dart:io';

import 'package:flutter/services.dart';

class AndroidVpnStartResult {
  const AndroidVpnStartResult({required this.ok, this.error});
  final bool ok;
  final String? error;
}

/// Platform bridge for Android-only capabilities (app paths, VpnService L3 TUN, SAF file picker).
class AndroidBridge {
  static const _channel = MethodChannel('com.kazenlo.app/platform');
  static Future<String> launchCore(
    String path,
    String version,
    String secret,
  ) async {
    final state = await _channel.invokeMethod<String>('launchCore', {
      'path': path,
      'version': version,
      'secret': secret,
    });
    if (state == null) throw StateError('服务未返回内核状态');
    return state;
  }

  static Future<bool> lowRam() async =>
      await _channel.invokeMethod<bool>('lowRam') ?? false;
  static Future<int?> servicePid() => _channel.invokeMethod<int>('servicePid');
  static Future<List<String>> coreLogs() async =>
      await _channel.invokeListMethod<String>('coreLogs') ?? const [];

  static Future<String?> currentCore() =>
      _channel.invokeMethod<String>('currentCore');

  static Future<void> stopOwnedCore(int pid) async {
    if (await _channel.invokeMethod<bool>('stopOwnedCore', pid) != true) {
      throw StateError('内核身份已变化或未能退出。');
    }
  }

  static bool get isAndroid => Platform.isAndroid;

  static Future<Map<String, String>> getPaths() async {
    final res = await _channel.invokeMapMethod<String, dynamic>('getPaths');
    if (res == null) {
      throw const FormatException('无法获取 Android 应用目录。');
    }
    return {
      'filesDir': (res['filesDir'] as String?) ?? '',
      'nativeLibDir': (res['nativeLibDir'] as String?) ?? '',
    };
  }

  /// Request Android VPN permission (if needed), establish L3 TUN + unique SCM_RIGHTS socket,
  /// and acknowledge only when the service has verified the core handoff.
  static Future<AndroidVpnStartResult> startVpn(
    int mixedPort, {
    List<String> disallowedApps = const [],
    String appMode = 'exclude',
    int mtu = 1400,
    bool bypassLan = true,
    bool ipv6 = false,
  }) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('startVpn', {
      'mixedPort': mixedPort,
      'disallowedApps': disallowedApps,
      'appMode': appMode,
      'mtu': mtu,
      'bypassLan': bypassLan,
      'ipv6': ipv6,
    });
    if (res == null) {
      return const AndroidVpnStartResult(
        ok: false,
        error: '无法与 Android VPN 服务通信。',
      );
    }
    return AndroidVpnStartResult(
      ok: res['ok'] == true,
      error: res['error'] as String?,
    );
  }

  static Future<void> stopVpn() async {
    await _channel.invokeMethod<void>('stopVpn');
  }

  static Future<bool> isVpnRunning() async {
    final ok = await _channel.invokeMethod<bool>('isVpnRunning');
    return ok == true;
  }

  /// Hide or show Kazenlo from Android Recents (FlClash-style background protection).
  static Future<bool> setExcludeFromRecents(bool enabled) async {
    final ok = await _channel.invokeMethod<bool>('setExcludeFromRecents', {
      'enabled': enabled,
    });
    return ok == true;
  }

  /// List installed apps on Android for per-app VPN bypass / whitelist.
  static Future<List<Map<String, dynamic>>> getInstalledApps({
    bool includeSystem = false,
  }) async {
    final raw = await _channel.invokeListMethod<dynamic>('getInstalledApps', {
      'includeSystem': includeSystem,
    });
    if (raw == null) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is Map) {
        final pkg = item['packageName']?.toString() ?? '';
        final name = item['name']?.toString() ?? pkg;
        if (pkg.isNotEmpty) {
          out.add({
            'packageName': pkg,
            'name': name,
            'system': item['system'] == true,
          });
        }
      }
    }
    return out;
  }

  /// Launch Android's system package installer for a downloaded APK via FileProvider.
  static Future<bool> installApk(String filePath) async {
    final ok = await _channel.invokeMethod<bool>('installApk', {
      'path': filePath,
    });
    return ok == true;
  }

  /// Open a text config/backup file via Android Storage Access Framework.
  static Future<Map<String, String>?> pickOpenFileText() async {
    final res = await _channel.invokeMapMethod<String, dynamic>('pickOpenFile');
    if (res == null) return null;
    final text = res['text'] as String?;
    if (text == null) return null;
    return {'name': (res['name'] as String?) ?? 'imported.yaml', 'text': text};
  }

  /// Save text config/backup/diagnostics via Android Storage Access Framework.
  static Future<bool> saveFileText(String suggestedName, String text) async {
    final ok = await _channel.invokeMethod<bool>('saveFile', {
      'name': suggestedName,
      'text': text,
    });
    return ok == true;
  }
}
