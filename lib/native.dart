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
    : _library = DynamicLibrary.open(
        p.join(
          bundledDirectory ?? p.dirname(Platform.resolvedExecutable),
          'kazenlo_native.dll',
        ),
      );

  final DynamicLibrary _library;

  int installJob() => _library.lookupFunction<Int32 Function(), int Function()>(
    'kazenlo_install_job',
  )();

  bool alive(int pid) =>
      _library.lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'kazenlo_alive',
      )(pid) ==
      1;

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

  Map<String, dynamic> importNodes(String raw, {String? existingYaml}) => _call(
    'kazenlo_import_nodes',
    jsonEncode({'raw': raw, 'existing_yaml': existingYaml}),
  );

  void setSystemProxy({
    required bool enable,
    String? server,
    String? statePath,
  }) {
    _call(
      'kazenlo_sysproxy',
      jsonEncode({
        'enable': enable,
        'server': server,
        'state_path': statePath,
      }),
    );
  }

  Map<String, dynamic> recoverSystemProxy(String statePath) => _call(
    'kazenlo_sysproxy_recover',
    jsonEncode({'state_path': statePath}),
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
    final function = _library.lookupFunction<_JsonNative, _JsonNative>(symbol);
    final free = _library
        .lookupFunction<_FreeNative, void Function(Pointer<Utf8>)>(
          'kazenlo_free',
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
        free(result);
      }
    } finally {
      malloc.free(input);
    }
  }
}
