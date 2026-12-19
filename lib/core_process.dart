import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'android_bridge.dart';
import 'config.dart';
import 'native.dart';

enum CorePhase {
  stopped('已停止'),
  starting('启动中'),
  running('运行中'),
  stopping('停止中'),
  failed('失败');

  const CorePhase(this.label);
  final String label;
}

enum LogSource {
  stdout('stdout'),
  stderr('stderr'),
  system('进程');

  const LogSource(this.label);
  final String label;
}

class CoreLog {
  CoreLog(this.source, this.text) : time = DateTime.now();
  final LogSource source;
  final String text;
  final DateTime time;

  String get clock => time.toIso8601String().substring(11, 23);
  String get line => '$clock  [${source.label}]  $text';
}


class CoreProcess {
  CoreProcess(this.native, this.changed, this.log);

  final NativeCore native;
  final void Function() changed;
  final void Function(LogSource, String) log;
  CorePhase phase = CorePhase.stopped;
  String? mixed;
  String? socks;
  String? http;
  String? apiUrl;
  String? tunDevice;
  String? tunError;
  String? error;
  _CoreRun? _current;
  int? _attachedPid;
  bool get hasProcess => _current != null || _attachedPid != null;
  int? get pid => _current?.process.pid ?? _attachedPid;

  /// Re-attach to a resident AvenRoute core that stayed alive in the background
  /// after Android reclaimed the Flutter UI Activity (zero restart, zero drop).
  void attachExisting({
    required int pid,
    required String? apiUrl,
    String? mixed,
    String? socks,
    String? http,
    String? tunDevice,
  }) {
    _current = null;
    _attachedPid = pid;
    this.apiUrl = apiUrl;
    this.mixed = mixed;
    this.socks = socks;
    this.http = http;
    this.tunDevice = tunDevice;
    tunError = null;
    error = null;
    phase = CorePhase.running;
    changed();
  }

  /// Verify an externally re-attached core PID is still alive; if it exited,
  /// cleanly transition back to stopped so the UI stays in sync.
  bool checkAttachedAlive() {
    final extPid = _attachedPid;
    if (extPid == null) return true;
    if (native.alive(extPid)) return true;
    _attachedPid = null;
    mixed = null;
    socks = null;
    http = null;
    apiUrl = null;
    tunDevice = null;
    tunError = null;
    phase = CorePhase.stopped;
    log(LogSource.system, '后台接管的内核进程（PID $extPid）已退出。');
    changed();
    return false;
  }

  /// Best local HTTP/Mixed proxy endpoint for Windows System Proxy.
  String? get systemProxyAddress {
    final raw = mixed ?? http;
    if (raw == null) return null;
    if (raw.startsWith('0.0.0.0:')) {
      return '127.0.0.1:${raw.substring(8)}';
    }
    return raw;
  }

  /// Wait until the core confirms TUN adapter readiness or reports TUN disabled.
  Future<bool> waitForTunReady({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final run = _current;
    if (run == null || phase != CorePhase.running) return false;
    if (run.tunDevice != null) return true;
    if (run.tunError != null) return false;
    try {
      await Future.any<void>([
        run.tunSettled.future,
        run.exited.future,
      ]).timeout(timeout);
    } on TimeoutException {
      // Timed out waiting for TUN adapter startup
    }
    if (_current != run) return false;
    tunDevice = run.tunDevice;
    tunError = run.tunError;
    changed();
    return run.tunDevice != null;
  }

  Future<void> launch(
    File executable,
    File snapshot,
    String version,
    ParsedConfig config, {
    Map<String, String>? extraEnvironment,
  }) async {
    if (_current != null || _attachedPid != null) {
      throw StateError('上一个内核尚未退出。');
    }
    phase = CorePhase.starting;
    tunDevice = null;
    tunError = null;
    error = null;
    changed();
    _CoreRun? run;
    try {
      if (Platform.isAndroid) {
        final raw = await AndroidBridge.launchCore(snapshot.path, version, config.secret ?? '');
        final state = jsonDecode(raw) as Map<String, dynamic>;
        attachExisting(
          pid: state['pid'] as int, apiUrl: state['apiUrl'] as String?,
          mixed: state['mixed'] as String?, socks: state['socks'] as String?,
          http: state['http'] as String?,
        );
        return;
      }
      final stopFile = File(
        '${snapshot.path}.${DateTime.now().microsecondsSinceEpoch}.stop',
      );
      final process = await Process.start(
        executable.path,
        [snapshot.path],
        workingDirectory: executable.parent.path,
        environment: {
          'AVENROUTE_STOP_FILE': stopFile.path,
          ...?extraEnvironment,
        },
      );
      run = _CoreRun(
        process,
        stopFile,
        expectApi: config.externalController != null,
      );
      _current = run;
      log(LogSource.system, '已启动内核进程 PID ${process.pid}');
      unawaited(_read(process.stdout, LogSource.stdout, run));
      unawaited(_read(process.stderr, LogSource.stderr, run));
      unawaited(_watch(run));
      await Future.any<void>([
        run.ready.future,
        run.exited.future.then<void>(
          (_) => throw const FormatException('内核启动后退出。'),
        ),
      ]).timeout(const Duration(seconds: 35));
      // Give AvenRoute a brief moment to emit all listener lines (MIXED/SOCKS5/HTTP/API/TUN)
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (_current != run || !native.alive(process.pid)) {
        throw const FormatException('内核未能保持运行。');
      }
      if (run.banner != 'AvenRoute $version') {
        throw FormatException('内核版本与预期不符（${run.banner ?? "无版本信息"}）。');
      }
      mixed = run.mixed;
      socks = run.socks;
      http = run.http;
      apiUrl = run.apiUrl;
      tunDevice = run.tunDevice;
      tunError = run.tunError;
      phase = CorePhase.running;
      changed();
    } catch (failure) {
      if (run != null && _current == run) {
        run.expectedExit = true;
        await _terminate(run);
      }
      final occupied =
          run?.stderr.any(
            (line) =>
                line.contains('10048') ||
                line.contains('Address already in use') ||
                line.contains('os error 98'),
          ) ??
          false;
      final fatalStderr =
          run?.stderr
              .where(
                (line) =>
                    !line.trimLeft().startsWith('[warn]') &&
                    !line.trimLeft().startsWith('[info]') &&
                    !line.trimLeft().startsWith('[tun]'),
              )
              .toList(growable: false) ??
          const <String>[];
      error = occupied
          ? _portError(config)
          : fatalStderr.isNotEmpty
          ? fatalStderr.join('\n')
          : failure is TimeoutException
          ? '等待内核启动超时（35 秒，可能是远程规则集下载缓慢或被阻断）。'
          : failure is FormatException
          ? failure.message
          : '无法启动内核。$failure';
      phase = CorePhase.failed;
      log(LogSource.system, error!);
      changed();
      throw FormatException(error!);
    }
  }

  Future<void> _read(
    Stream<List<int>> stream,
    LogSource source,
    _CoreRun run,
  ) async {
    try {
      await for (final line
          in stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        log(source, line);
        if (source == LogSource.stderr) {
          if (run.stderr.length == 20) run.stderr.removeAt(0);
          run.stderr.add(line);
          const tunMarker = 'TUN disabled:';
          final markerIndex = line.indexOf(tunMarker);
          if (markerIndex >= 0) {
            run.tunError = line
                .substring(markerIndex + tunMarker.length)
                .trim();
            if (_current == run) {
              tunError = run.tunError;
              tunDevice = null;
              changed();
            }
            if (!run.tunSettled.isCompleted) run.tunSettled.complete();
          }
          continue;
        }
        if (line.startsWith('AvenRoute ')) run.banner = line;
        if (line.startsWith('MIXED ')) run.mixed = line.substring(6).trim();
        if (line.startsWith('SOCKS5 ')) run.socks = line.substring(7).trim();
        if (line.startsWith('HTTP CONNECT ')) {
          run.http = line.substring(13).trim();
        }
        if (line.startsWith('API ')) run.apiUrl = line.substring(4).trim();
        if (line == 'TUN-OFF') {
          run.tunDevice = null;
          if (_current == run) {
            tunDevice = null;
            tunError = null;
          }
        }
        if (line.startsWith('TUN ')) {
          run.tunDevice = line.substring(4).trim();
          if (_current == run) {
            tunDevice = run.tunDevice;
            tunError = null;
            changed();
          }
          if (!run.tunSettled.isCompleted) run.tunSettled.complete();
        }
        final hasInbound =
            run.mixed != null || run.socks != null || run.http != null;
        final apiReady = !run.expectApi || run.apiUrl != null;
        if (run.banner != null &&
            hasInbound &&
            apiReady &&
            !run.ready.isCompleted) {
          run.ready.complete();
        }
      }
    } catch (error) {
      log(LogSource.system, '读取 ${source.label} 失败。$error');
    } finally {
      (source == LogSource.stdout ? run.stdoutDone : run.stderrDone).complete();
    }
  }

  Future<void> _watch(_CoreRun run) async {
    final code = await run.process.exitCode;
    await Future.wait<void>([run.stdoutDone.future, run.stderrDone.future]);
    log(LogSource.system, '内核退出码 $code');
    if (_current == run) {
      _current = null;
      mixed = null;
      socks = null;
      http = null;
      apiUrl = null;
      tunDevice = null;
      tunError = null;
      if (phase == CorePhase.running && !run.expectedExit) {
        phase = CorePhase.failed;
        error = '内核意外退出（退出码 $code）。';
        log(LogSource.system, error!);
        changed();
      }
    }
    if (!run.tunSettled.isCompleted) run.tunSettled.complete();
    run.exited.complete();
  }

  Future<void> _terminate(_CoreRun run) async {
    if (!run.exited.isCompleted && run.ready.isCompleted) {
      try {
        await run.stopFile.writeAsString('stop');
        await run.exited.future.timeout(const Duration(seconds: 2));
        return;
      } on TimeoutException {
        log(LogSource.system, '内核未响应停止请求，正在强制退出。');
      } on FileSystemException catch (error) {
        log(LogSource.system, '无法发送停止请求：$error');
      } finally {
        try {
          await run.stopFile.delete();
        } on FileSystemException {
          /* already gone */
        }
      }
    }
    run.process.kill();
    await run.exited.future.timeout(const Duration(seconds: 5));
  }

  Future<void> stop() async {
    final run = _current;
    if (run != null) {
      phase = CorePhase.stopping;
      run.expectedExit = true;
      changed();
      try {
        await _terminate(run);
      } on TimeoutException {
        run.expectedExit = false;
        phase = CorePhase.failed;
        error = '内核尚未退出，请重试停止或关闭客户端。';
        changed();
        rethrow;
      }
    } else if (_attachedPid != null) {
      final extPid = _attachedPid!;
      phase = CorePhase.stopping;
      changed();
      try {
        await AndroidBridge.stopOwnedCore(extPid);
        if (native.alive(extPid)) throw StateError('内核退出未确认。');
        _attachedPid = null;
      } catch (_) {
        phase = CorePhase.failed;
        changed();
        rethrow;
      }
      mixed = null;
      socks = null;
      http = null;
      apiUrl = null;
    }
    tunDevice = null;
    tunError = null;
    phase = CorePhase.stopped;
    error = null;
    changed();
  }

  String _portError(ParsedConfig config) {
    for (final endpoint in config.configuredEndpoints) {
      final port = int.tryParse(
        endpoint.substring(endpoint.lastIndexOf(':') + 1),
      );
      if (port == null || port == 0) continue;
      final code = native.portError(endpoint);
      if (code == 10048 || code == 10013 || code == 98 || code == 13) {
        return '端口 $port 已被占用（$endpoint）。';
      }
    }
    return '监听端口已被占用，请检查配置中的端口设置。';
  }
}

class _CoreRun {
  _CoreRun(this.process, this.stopFile, {this.expectApi = false});

  final Process process;
  final File stopFile;
  final bool expectApi;
  final ready = Completer<void>();
  final tunSettled = Completer<void>();
  final exited = Completer<void>();
  final stdoutDone = Completer<void>();
  final stderrDone = Completer<void>();
  final stderr = <String>[];
  bool expectedExit = false;
  String? banner;
  String? mixed;
  String? socks;
  String? http;
  String? apiUrl;
  String? tunDevice;
  String? tunError;
}
