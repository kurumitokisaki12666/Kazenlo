import 'dart:async';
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
      padding: const EdgeInsets.only(bottom: 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _StatChip(
                label: '当前配置 / 出口',
                value: primaryNode,
                isText: true,
              ),
              _StatChip(
                label: '内存占用',
                value: memTotalText,
                subtitle: memDetailText,
                width: 210,
              ),
              _StatChip(
                label: '累计下载',
                value: _formatBytes(model.traffic.downloadTotal),
              ),
              _StatChip(
                label: '累计上传',
                value: _formatBytes(model.traffic.uploadTotal),
              ),
              _StatChip(
                label: '活跃连接',
                value: '${model.traffic.activeConnections}',
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Real-time traffic waveform chart + Traffic Takeover controls
          LayoutBuilder(
            builder: (context, constraints) {
              final chartCard = Panel(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('实时流量波形', style: theme.titleMedium),
                          Text(
                            '↓ ${_formatRate(model.downBytesPerSec)}  ·  ↑ ${_formatRate(model.upBytesPerSec)}',
                            style: Desk.mono.copyWith(
                              fontSize: 12,
                              color: colors.good,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 136,
                        child: CustomPaint(
                          painter: _TrafficWaveformPainter(
                            down: model.downSpeedHistory,
                            up: model.upSpeedHistory,
                            downColor: colors.good,
                            upColor: colors.accent,
                            gridColor: colors.line,
                          ),
                        ),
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
                      Text('路由模式与流量接管', style: theme.titleMedium),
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
                          onSelectionChanged: model.busy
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
                                    : (val) => unawaited(
                                        model.setSystemProxy(val),
                                      ),
                              ),
                            ],
                          ),
                          Tooltip(
                            message:
                                '全局 TUN 虚拟网卡：自动接管系统 TCP/UDP/DNS 流量并绑定物理出口防回环，退出自动清理路由。',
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
                                      : (val) => unawaited(
                                          model.setTunMode(val),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );

              if (constraints.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: chartCard),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: controlCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  chartCard,
                  const SizedBox(height: 14),
                  controlCard,
                ],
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
            child: Text('监听入口（回环保护 + 随机鉴权）', style: theme.titleMedium),
          ),
          const SizedBox(height: 10),
          Panel(
            child: Column(
              children: [
                if (core.mixed != null ||
                    (core.socks == null && core.http == null)) ...[
                  _Endpoint('Mixed (SOCKS5 + HTTP)', core.mixed),
                  if (core.socks != null ||
                      core.http != null ||
                      core.apiUrl != null)
                    const Divider(),
                ],
                if (core.socks != null) ...[
                  _Endpoint('SOCKS5', core.socks),
                  if (core.http != null || core.apiUrl != null)
                    const Divider(),
                ],
                if (core.http != null) ...[
                  _Endpoint('HTTP CONNECT', core.http),
                  if (core.apiUrl != null) const Divider(),
                ],
                if (core.apiUrl != null)
                  _Endpoint('Clash Control API', core.apiUrl),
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
                      Text('内置内核 AvenRoute v${model.version}', style: Desk.mono),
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

class _TrafficWaveformPainter extends CustomPainter {
  _TrafficWaveformPainter({
    required this.down,
    required this.up,
    required this.downColor,
    required this.upColor,
    required this.gridColor,
  });

  final List<double> down;
  final List<double> up;
  final Color downColor;
  final Color upColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    double peak = 1024;
    for (final v in down) {
      peak = math.max(peak, v);
    }
    for (final v in up) {
      peak = math.max(peak, v);
    }

    _drawSeries(canvas, size, down, peak, downColor);
    _drawSeries(canvas, size, up, peak, upColor);
  }

  void _drawSeries(
    Canvas canvas,
    Size size,
    List<double> values,
    double peak,
    Color color,
  ) {
    if (values.length < 2) return;
    final line = Path();
    final fill = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final ratio = (values[i] / peak).clamp(0.0, 1.0);
      final y = size.height - 6 - ratio * (size.height - 14);
      if (i == 0) {
        line.moveTo(x, y);
        fill.moveTo(x, size.height);
        fill.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        fill.lineTo(x, y);
      }
    }
    fill
      ..lineTo(size.width, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: 0.28),
          color.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fill, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(line, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _TrafficWaveformPainter oldDelegate) {
    if (downColor != oldDelegate.downColor ||
        upColor != oldDelegate.upColor ||
        gridColor != oldDelegate.gridColor ||
        down.length != oldDelegate.down.length ||
        up.length != oldDelegate.up.length) {
      return true;
    }
    if (down.isEmpty) return false;
    return down.last != oldDelegate.down.last || up.last != oldDelegate.up.last;
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.label,
    required this.value,
    this.subtitle,
    this.width,
    this.isText = false,
  });
  final String label;
  final String value;
  final String? subtitle;
  final double? width;
  final bool isText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: SizedBox(
          width: width ?? (isText ? 185 : 135),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.bodySmall),
              const SizedBox(height: 5),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isText
                    ? theme.titleMedium
                    : Desk.mono.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ),
    );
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
            label: Semantics(
              liveRegion: true,
              child: Text(_feedback ?? '复制'),
            ),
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
