import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'main.dart' show Destination;
import 'theme.dart';

class Overview extends StatelessWidget {
  const Overview(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String _formatRate(double bytesPerSec) {
    if (bytesPerSec < 1024) return '${bytesPerSec.round()} B/s';
    if (bytesPerSec < 1024 * 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
    }
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }

  static String _formatMemMb(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _diagnose(BuildContext context, String endpoint) async {
    final target = Uri.https('gemini.google.com', '/');
    final result = (
      probeConnection(target, null),
      probeConnection(target, endpoint),
    ).wait;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gemini 连接检测'),
        content: FutureBuilder<((String, bool), (String, bool))>(
          builder: (context, snapshot) {
            final values = snapshot.data;
            if (values == null) {
              return Text(
                snapshot.hasError ? '请求失败，请稍后重试。' : '正在比较系统网络和本机代理，最多等待 6 秒…',
              );
            }
            final (direct, proxy) = values;
            final tip = proxy.$2 && !direct.$2
                ? '本机代理可用。可尝试开启系统代理，再由你重新加载 Gemini。'
                : proxy.$2 && direct.$2
                ? '两条路径均可访问首页。此检测不验证账号或客户端登录。'
                : '请检查当前节点、分流规则和 DNS。HTTP 错误响应表示已到达服务端。';
            return SelectableText(
              '系统网络（可能经过 TUN）  ${direct.$1}\n本机代理 $endpoint  ${proxy.$1}\n\n$tip',
            );
          },
          future: result,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final core = model.core;
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final cause = model.applyFailure ?? core.error;
    final primaryNode = model.proxyGroups.isNotEmpty
        ? (model.proxyGroups.first.now ?? model.applied.name)
        : model.applied.name;
    final memTotalText = model.totalMemoryBytes > 0
        ? _formatMemMb(model.totalMemoryBytes)
        : '—';
    final memDetailText = model.running
        ? '内核 ${_formatMemMb(model.coreMemoryBytes)} · 界面 ${_formatMemMb(model.appMemoryBytes)}'
        : '内核未运行 · 界面 ${_formatMemMb(model.appMemoryBytes)}';

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              final blue = colors.accent;
              final orange = dark
                  ? const Color(0xffffae68)
                  : const Color(0xffad4800);
              final chartCard = Panel(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('网络活动', style: theme.titleMedium),
                          Text(
                            model.sampled
                                ? '最近 60 秒'
                                : model.running
                                ? '等待采样'
                                : '内核未运行',
                            style: theme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: _Metric(
                              '↓ 下载',
                              model.sampled
                                  ? _formatRate(model.downBytesPerSec)
                                  : '—',
                              blue,
                            ),
                          ),
                          Expanded(
                            child: _Metric(
                              '↑ 上传',
                              model.sampled
                                  ? _formatRate(model.upBytesPerSec)
                                  : '—',
                              orange,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 76,
                        child: CustomPaint(
                          painter: _TrafficBars(
                            model,
                            blue,
                            dark
                                ? const Color(0xffffae68)
                                : const Color(0xffef812d),
                            colors.line,
                          ),
                        ),
                      ),
                      const Divider(height: 24),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _Metric(
                            '累计下载',
                            _formatBytes(model.traffic.downloadTotal),
                            colors.muted,
                            small: true,
                          ),
                          _Metric(
                            '累计上传',
                            _formatBytes(model.traffic.uploadTotal),
                            colors.muted,
                            small: true,
                          ),
                          _Metric(
                            '活跃连接',
                            '${model.traffic.activeConnections}',
                            colors.muted,
                            small: true,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );

              final controlCard = Panel(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('网络与出口', style: theme.titleMedium),
                      const SizedBox(height: 10),
                      Text(
                        model.applied.name,
                        style: theme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                        ),
                        onPressed: () => visit(Destination.proxies),
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: Text(
                          primaryNode,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'rule', label: Text('规则')),
                            ButtonSegment(value: 'global', label: Text('全局')),
                            ButtonSegment(value: 'direct', label: Text('直连')),
                          ],
                          selected: {model.routeMode},
                          showSelectedIcon: false,
                          onSelectionChanged: model.busy || core.apiUrl == null
                              ? null
                              : (values) => unawaited(
                                  model.setRouteMode(values.single),
                                ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 16,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('系统代理', style: theme.bodyMedium),
                              Switch(
                                value: model.systemProxy,
                                onChanged: model.busy
                                    ? null
                                    : (val) =>
                                          unawaited(model.setSystemProxy(val)),
                              ),
                            ],
                          ),
                          Tooltip(
                            message: '通过虚拟网卡接管流量，实际范围取决于配置和系统路由。',
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text('TUN 虚拟网卡', style: theme.bodyMedium),
                                Switch(
                                  value: model.tunEnabled,
                                  onChanged: model.busy
                                      ? null
                                      : (val) =>
                                            unawaited(model.setTunMode(val)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                        ),
                        onPressed: model.busy || core.systemProxyAddress == null
                            ? null
                            : () =>
                                  _diagnose(context, core.systemProxyAddress!),
                        icon: const Icon(Icons.network_check_rounded, size: 18),
                        label: const Text('检测 Gemini 连接'),
                      ),
                    ],
                  ),
                ),
              );

              if (constraints.maxWidth >= 686) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 11, child: chartCard),
                      const SizedBox(width: 16),
                      Expanded(flex: 9, child: controlCard),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [chartCard, const SizedBox(height: 14), controlCard],
              );
            },
          ),
          if (cause != null) ...[
            const SizedBox(height: 14),
            Panel(
              borderColor: colors.bad.withValues(alpha: 0.6),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: SelectableText(
                        cause,
                        style: theme.bodyMedium?.copyWith(color: colors.bad),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () => visit(Destination.config),
                          icon: const Icon(Icons.layers_outlined, size: 16),
                          label: const Text('打开配置'),
                        ),
                        TextButton.icon(
                          onPressed: () => visit(Destination.logs),
                          icon: const Icon(Icons.subject, size: 16),
                          label: const Text('查看日志'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Semantics(
            header: true,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text('监听入口', style: theme.titleMedium),
                Text(
                  '内存 $memTotalText  ·  $memDetailText',
                  style: theme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Panel(
            child: Column(
              children: [
                if (core.mixed != null ||
                    (core.socks == null && core.http == null)) ...[
                  _Endpoint('Mixed · SOCKS5 / HTTP', core.mixed),
                  if (core.socks != null ||
                      core.http != null ||
                      core.apiUrl != null)
                    const Divider(),
                ],
                if (core.socks != null) ...[
                  _Endpoint('SOCKS5', core.socks),
                  if (core.http != null || core.apiUrl != null) const Divider(),
                ],
                if (core.http != null) ...[
                  _Endpoint('HTTP CONNECT', core.http),
                  if (core.apiUrl != null) const Divider(),
                ],
                if (core.apiUrl != null) _Endpoint('控制接口', core.apiUrl),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 14,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '内置内核 AvenRoute v${model.version}',
                        style: Desk.mono,
                      ),
                      OutlinedButton.icon(
                        onPressed: model.checking || model.busy
                            ? null
                            : model.checkUpdates,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('检查更新'),
                      ),
                      if (model.update != null)
                        FilledButton(
                          onPressed: model.busy || model.checking
                              ? null
                              : model.installUpdate,
                          child: const Text('安装已下载版本'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    child: Text(model.updateMessage, style: theme.bodySmall),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.color, {this.small = false});
  final String label, value;
  final Color color;
  final bool small;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        style: TextStyle(
          fontSize: small ? 16 : 24,
          fontWeight: FontWeight.w700,
          color: Desk.of(context).ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );
}

class _TrafficBars extends CustomPainter {
  _TrafficBars(this.model, this.blue, this.orange, this.line)
    : revision = model.sampleRevision;
  final AppModel model;
  final Color blue, orange, line;
  final int revision;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final paint = Paint()..color = line;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), paint);
    final down = model.downSpeedHistory, up = model.upSpeedHistory;
    final step = size.width / down.length;
    double maxRate = 1;
    for (var i = 0; i < down.length; i++) {
      maxRate = math.max(maxRate, math.max(down[i], up[i]));
    }
    paint
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.min(4, step * .52);
    for (var i = 0; i < down.length; i++) {
      final x = (i + .5) * step;
      if (down[i] > 0) {
        canvas.drawLine(
          Offset(x, mid - 4),
          Offset(x, mid - 4 - (mid - 7) * down[i] / maxRate),
          paint..color = blue,
        );
      }
      if (up[i] > 0) {
        canvas.drawLine(
          Offset(x, mid + 4),
          Offset(x, mid + 4 + (mid - 7) * up[i] / maxRate),
          paint..color = orange,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TrafficBars old) =>
      old.revision != revision ||
      old.blue != blue ||
      old.orange != orange ||
      old.model != model;
}

Future<(String, bool)> probeConnection(Uri uri, String? proxy) async {
  final client = HttpClient()
    ..findProxy = (_) => proxy == null ? 'DIRECT' : 'PROXY $proxy';
  Future<int> status() async {
    final req = await client.getUrl(uri);
    req.followRedirects = false;
    final res = await req.close();
    return res.statusCode;
  }

  try {
    final code = await status().timeout(const Duration(seconds: 6));
    return ('HTTP $code', code >= 200 && code < 400);
  } on TimeoutException {
    return ('连接超时', false);
  } on HandshakeException {
    return ('TLS 握手失败', false);
  } on SocketException catch (e) {
    return (e.message.contains('lookup') ? '域名解析失败' : '无法建立连接', false);
  } on IOException {
    return ('请求失败', false);
  } finally {
    client.close(force: true);
  }
}

class _Endpoint extends StatefulWidget {
  const _Endpoint(this.label, this.address);
  final String label;
  final String? address;

  @override
  State<_Endpoint> createState() => _EndpointState();
}

class _EndpointState extends State<_Endpoint> {
  Timer? _timer;
  String? _feedback;

  @override
  void didUpdateWidget(covariant _Endpoint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) {
      _timer?.cancel();
      _feedback = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final address = widget.address;
    if (address == null) return;
    String result;
    try {
      await Clipboard.setData(ClipboardData(text: address));
      result = '已复制';
    } catch (_) {
      result = '复制失败';
    }
    if (!mounted || widget.address != address) return;
    _timer?.cancel();
    setState(() => _feedback = result);
    _timer = Timer(
      const Duration(seconds: 3),
      () => setState(() => _feedback = null),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final label = Text(
            widget.label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          );
          final value = SelectableText(
            widget.address ?? '未监听',
            style: widget.address == null
                ? Theme.of(context).textTheme.bodySmall
                : Desk.mono.copyWith(color: colors.ink),
          );
          final copy = OutlinedButton.icon(
            onPressed: widget.address == null ? null : _copy,
            icon: Icon(
              _feedback == '已复制' ? Icons.check : Icons.copy_outlined,
              size: 15,
            ),
            label: Semantics(liveRegion: true, child: Text(_feedback ?? '复制')),
          );
          if (constraints.maxWidth < 435) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                const SizedBox(height: 3),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [value, copy],
                ),
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 185, child: label),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: value,
                ),
              ),
              copy,
            ],
          );
        },
      ),
    );
  }
}
