import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

typedef _JsonNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeNative = Void Function(Pointer<Utf8>);

class ProcessMemory {
  const ProcessMemory(this.workingSetBytes, this.privateBytes);
  final int workingSetBytes;
  final int privateBytes;
}

class NativeCore {
  NativeCore({String? bundledDirectory})
    : _library = _openLibrary(bundledDirectory);

  static DynamicLibrary _openLibrary(String? bundledDirectory) {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libkazenlo_native.so');
    }
    final dir = bundledDirectory ?? p.dirname(Platform.resolvedExecutable);
    final fileName = Platform.isWindows
        ? 'kazenlo_native.dll'
        : 'libkazenlo_native.so';
    return DynamicLibrary.open(p.join(dir, fileName));
  }

  final DynamicLibrary _library;
  final Map<String, _JsonNative> _jsonFns = {};
  late final void Function(Pointer<Utf8>) _freeFn = _library
      .lookupFunction<_FreeNative, void Function(Pointer<Utf8>)>(
        'kazenlo_free',
      );
  late final int Function(int) _aliveFn = _library
      .lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'kazenlo_alive',
      );
  late final int Function() _trimMemFn = _library
      .lookupFunction<Int32 Function(), int Function()>('kazenlo_trim_memory');

  int installJob() => _library.lookupFunction<Int32 Function(), int Function()>(
    'kazenlo_install_job',
  )();

  bool alive(int pid) => _aliveFn(pid) == 1;

  Map<String, dynamic> parse(String text) => _call('kazenlo_parse', text);

  int? portError(String endpoint) =>
      _call('kazenlo_port', endpoint)['error_code'] as int?;

  ProcessMemory? processMemory(int pid) {
    try {
      final map = _call('kazenlo_memory', jsonEncode({'pid': pid}));
      return ProcessMemory(
        (map['working_set_bytes'] as num?)?.toInt() ?? 0,
        (map['private_bytes'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  bool trimMemory() {
    try {
      return _trimMemFn() == 1;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> importNodes(String raw, {String? existingYaml}) => _call(
    'kazenlo_import_nodes',
    jsonEncode({'raw': raw, 'existing_yaml': existingYaml}),
  );

  void setSystemProxy({
    required bool enable,
    String? server,
    String? statePath,
    String? bypass,
  }) {
    _call(
      'kazenlo_sysproxy',
      jsonEncode({
        'enable': enable,
        'server': server,
        'state_path': statePath,
        'bypass': bypass,
      }),
    );
  }

  Map<String, dynamic> recoverSystemProxy(String statePath) =>
      _call('kazenlo_sysproxy_recover', jsonEncode({'state_path': statePath}));

  Map<String, dynamic> guardSystemProxy(String server, {String? bypass}) =>
      _call(
        'kazenlo_sysproxy_guard',
        jsonEncode({'server': server, 'bypass': bypass}),
      );

  ({bool enabled, bool silent}) getAutostart() {
    final map = _call('kazenlo_autostart', jsonEncode({'action': 'get'}));
    return (enabled: map['enabled'] == true, silent: map['silent'] == true);
  }

  ({bool enabled, bool silent}) setAutostart({
    required bool enabled,
    bool silent = false,
  }) {
    final map = _call(
      'kazenlo_autostart',
      jsonEncode({'action': 'set', 'enabled': enabled, 'silent': silent}),
    );
    return (enabled: map['enabled'] == true, silent: map['silent'] == true);
  }

  String mergeYaml(String baseYaml, String overrideYaml) =>
      _call(
            'kazenlo_merge_yaml',
            jsonEncode({'base_yaml': baseYaml, 'override_yaml': overrideYaml}),
          )['yaml']
          as String;

  Map<String, dynamic> sanitizeDiagnostics({
    required String configText,
    required List<String> logs,
    String? outputPath,
    String? version,
  }) => _call(
    'kazenlo_sanitize_diag',
    jsonEncode({
      'config_text': configText,
      'logs': logs,
      'output_path': outputPath,
      'version': version,
    }),
  );

  Map<String, dynamic> exportBackup(String sourcePath, String targetPath) =>
      _call(
        'kazenlo_backup_export',
        jsonEncode({'source_path': sourcePath, 'target_path': targetPath}),
      );

  Map<String, dynamic> importBackup(String backupPath, String targetPath) =>
      _call(
        'kazenlo_backup_import',
        jsonEncode({'backup_path': backupPath, 'target_path': targetPath}),
      );

  static Future<Map<String, dynamic>> parseAsync(
    String text,
    String directory,
  ) => Isolate.run(() => NativeCore(bundledDirectory: directory).parse(text));

  static Future<Map<String, dynamic>> importAsync(
    String raw,
    String directory, {
    String? existingYaml,
  }) => Isolate.run(
    () => NativeCore(
      bundledDirectory: directory,
    ).importNodes(raw, existingYaml: existingYaml),
  );

  static Future<Map<String, dynamic>> fetchSubscription(
    String url, {
    String? existingYaml,
    String? bundledDirectory,
  }) => Isolate.run(
    () => NativeCore(bundledDirectory: bundledDirectory)._call(
      'kazenlo_fetch_sub',
      jsonEncode({'url': url, 'existing_yaml': existingYaml}),
    ),
  );

  static Future<String?> chooseFile({String? saveAs}) => Isolate.run(
    () =>
        NativeCore()._call('kazenlo_dialog', saveAs ?? 'open')['path']
            as String?,
  );

  static Future<Map<String, dynamic>> stage(String version, String directory) {
    return Isolate.run(
      () => NativeCore()._call(
        'kazenlo_release',
        jsonEncode({'version': version, 'directory': directory}),
      ),
    );
  }

  Map<String, dynamic> _call(String symbol, String text) {
    if (text.contains('\u0000')) {
      throw const FormatException('配置不能包含 NUL 字符。');
    }
    final input = text.toNativeUtf8();
    final function = _jsonFns.putIfAbsent(
      symbol,
      () => _library.lookupFunction<_JsonNative, _JsonNative>(symbol),
    );
    try {
      final result = function(input);
      try {
        final envelope =
            jsonDecode(result.toDartString()) as Map<String, dynamic>;
        if (envelope['error'] case final String error) {
          throw FormatException(error.trim());
        }
        return envelope['value'] as Map<String, dynamic>;
      } finally {
        _freeFn(result);
      }
    } finally {
      malloc.free(input);
    }
  }
}
