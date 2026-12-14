import 'dart:io';

import 'package:flutter/services.dart';

/// Platform bridge for Android-only capabilities (app paths, VpnService L3 TUN, SAF file picker).
class AndroidBridge {
  static const _channel = MethodChannel('com.kazenlo.app/platform');
  static const tunFdSocketSpec = '@kazenlo_tun_fd';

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

  /// Request Android VPN permission (if needed) and start KazenloVpnService (L3 TUN + HTTP proxy).
  static Future<bool> startVpn(
    int mixedPort, {
    List<String> disallowedApps = const [],
  }) async {
    final ok = await _channel.invokeMethod<bool>('startVpn', {
      'mixedPort': mixedPort,
      'disallowedApps': disallowedApps,
    });
    return ok == true;
  }

  /// Hide or show Kazenlo from Android Recents (FlClash-style background protection).
  static Future<bool> setExcludeFromRecents(bool enabled) async {
    final ok = await _channel.invokeMethod<bool>('setExcludeFromRecents', {
      'enabled': enabled,
    });
    return ok == true;
  }

  /// List launchable installed apps on Android for per-app VPN bypass (e.g. games).
  static Future<List<Map<String, String>>> getInstalledApps() async {
    final raw = await _channel.invokeListMethod<dynamic>('getInstalledApps');
    if (raw == null) return const [];
    final out = <Map<String, String>>[];
    for (final item in raw) {
      if (item is Map) {
        final pkg = item['packageName']?.toString() ?? '';
        final name = item['name']?.toString() ?? pkg;
        if (pkg.isNotEmpty) {
          out.add({'packageName': pkg, 'name': name});
        }
      }
    }
    return out;
  }

  static Future<void> stopVpn() async {
    await _channel.invokeMethod<void>('stopVpn');
  }

  static Future<bool> isVpnRunning() async {
    final ok = await _channel.invokeMethod<bool>('isVpnRunning');
    return ok == true;
  }

  /// Open a text config/backup file via Android Storage Access Framework.
  static Future<Map<String, String>?> pickOpenFileText() async {
    final res = await _channel.invokeMapMethod<String, dynamic>('pickOpenFile');
    if (res == null) return null;
    final text = res['text'] as String?;
    if (text == null) return null;
    return {
      'name': (res['name'] as String?) ?? 'imported.yaml',
      'text': text,
    };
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
