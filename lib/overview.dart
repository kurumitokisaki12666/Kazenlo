import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'core_process.dart';
import 'main.dart' show Destination;
import 'mobile_overview.dart';
import 'motion_widgets.dart';
import 'design/glass.dart';
import 'theme.dart';

class Overview extends StatefulWidget {
  const Overview(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<Overview> createState() => _OverviewState();
}

class _OverviewState extends State<Overview> {
  var _errorExpanded = false;
  int? _hoverCol;

  AppModel get model => widget.model;

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static (String, String) _splitRate(double bytesPerSec) {
    if (bytesPerSec < 1024) return ('${bytesPerSec.round()}', 'B/s');
    if (bytesPerSec < 1024 * 1024) {
      final kb = bytesPerSec / 1024;
      return (kb >= 100 ? '${kb.round()}' : kb.toStringAsFixed(1), 'KB/s');
    }
    return ((bytesPerSec / (1024 * 1024)).toStringAsFixed(2), 'MB/s');
  }

  static String _formatRate(double bytesPerSec) {
    final (n, u) = _splitRate(bytesPerSec);
    return '$n $u';
  }

  static String _formatMemMb(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String _modeLabel(String mode) => switch (mode) {
    'global' => '全局代理',
    'direct' => '直接连接',
    _ => '规则判定',
  };

  static (String title, String hint, bool isTun) _summarizeError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('wintun') || lower.contains('tun')) {
      if (Platform.isAndroid) {
        return (
          'Android VPN 虚拟网卡启动失败',
          '请确认已授予系统 VPN 权限，并点击连接开关重新建立 L3 TUN 通道。',
          true,
        );
      }
      if (lower.contains('wintun.dll not found')) {
        return ('缺少 Wintun 驱动文件', '请完整解压或重新安装，让 wintun.dll 与 AvenRoute.exe 位于同一目录。', true);
      }
      if (lower.contains('windows tun address conflict')) {
        return ('TUN 地址冲突', '两个预留网段均已被占用，请检查其他虚拟网卡后重试。', true);
      }
      return (
        'TUN 切换失败',
        raw.split('\n').first,
        true,
      );
    }
    if (lower.contains('port') || lower.contains('端口')) {
      return (
        '本地监听端口冲突',
        '代理端口被其他程序占用，可在配置页修改端口或查看日志定位详情。',
        false,
      );
    }
    final firstLine = raw
        .split('\n')
        .map((e) => e.trim())
        .firstWhere((e) => e.isNotEmpty, orElse: () => '内核或配置运行异常');
    final clipped = firstLine.length > 72
        ? '${firstLine.substring(0, 72)}…'
        : firstLine;
    return ('运行状态异常', clipped, false);
  }

  Future<void> _fallbackToSystemProxy() async {
    if (!model.liveTunAvailable && model.tunEnabled) {
      await model.setTunMode(false);
      if (model.tunEnabled) return;
    }
    if (!model.systemProxy && model.core.systemProxyAddress != null) {
      await model.setSystemProxy(true);
    }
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
    if (Platform.isAndroid) {
      return MobileOverview(model, widget.visit);
    }
    final core = model.core;
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final cause = model.applyFailure ?? core.error;
    final primaryNode = model.proxyGroups.isNotEmpty
        ? (model.proxyGroups.first.now ?? model.applied.name)
        : model.applied.name;
    final memTotalText = model.running
        ? _formatMemMb(model.coreMemoryBytes)
        : '0.0 MB';
    final memDetailText = model.running
        ? '内核 ${_formatMemMb(model.coreMemoryBytes)} · 界面 ${_formatMemMb(model.appMemoryBytes)}'
        : '内核未运行 · 界面 ${_formatMemMb(model.appMemoryBytes)}';

    final (downNum, downUnit) = model.sampled
        ? _splitRate(model.downBytesPerSec)
        : ('0', 'B/s');
    final (upNum, upUnit) = model.sampled
        ? _splitRate(model.upBytesPerSec)
        : ('0', 'B/s');

    double peakDown = 0;
    double peakUp = 0;
    if (model.running) {
      for (final v in model.downSpeedHistory) {
        if (v > peakDown) peakDown = v;
      }
      for (final v in model.upSpeedHistory) {
        if (v > peakUp) peakUp = v;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 92),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Animated Aurora Connect Hero on Android (fluid spring motion & glow)
          if (Platform.isAndroid) ...[
            MotionEntrance(
              child: AuroraConnectHero(
                connected: model.systemProxy || model.tunEnabled,
                busy: model.busy,
                nodeName: model.maskSensitive(primaryNode),
                statusText: (model.systemProxy || model.tunEnabled)
                    ? 'Android L3 TUN 运行中 · 内核常驻'
                    : model.running
                    ? '内核常驻就绪 · 点击一键开启 VPN'
                    : '未连接 · 点击开启全流量 VPN',
                downRate: '$downNum $downUnit',
                upRate: '$upNum $upUnit',
                onToggle: () => unawaited(
                  model.setSystemProxy(!(model.systemProxy || model.tunEnabled)),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Contextual restrained error card (collapsed raw stderr by default)
          if (cause != null) ...[
            MotionEntrance(
              delay: const Duration(milliseconds: 50),
              child: _buildFaultCard(context, cause, colors, theme),
            ),
            const SizedBox(height: 16),
          ],

          // Primary 2-column Bento: 活动 (7) + 网络 (5)
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= 740;
              final activityCardWidth = twoCol
                  ? (constraints.maxWidth - 16) * 7 / 12
                  : constraints.maxWidth;
              final activityCard = _buildActivityCard(
                context,
                colors: colors,
                theme: theme,
                cardWidth: activityCardWidth,
                downNum: downNum,
                downUnit: downUnit,
                upNum: upNum,
                upUnit: upUnit,
                peakDown: peakDown,
                peakUp: peakUp,
                memTotalText: memTotalText,
                memDetailText: memDetailText,
              );

              final networkCard = _buildNetworkCard(
                context,
                colors: colors,
                theme: theme,
                core: core,
                primaryNode: primaryNode,
                failed: cause != null && core.phase == CorePhase.failed,
              );

              if (twoCol) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 7, child: activityCard),
                      const SizedBox(width: 16),
                      Expanded(flex: 5, child: networkCard),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  activityCard,
                  const SizedBox(height: 14),
                  networkCard,
                ],
              );
            },
          ),

          const SizedBox(height: 16),

          // Bottom 4-column adaptive Bento: 监听入口 / 内存占用 / 内核 / 连通检测
          LayoutBuilder(
            builder: (context, constraints) {
              final inboundCard = _buildInboundCard(colors, theme, core);
              final memoryCard = _buildMemoryCard(colors, theme);
              final coreCard = _buildCoreCard(colors, theme, core);
              final probeCard = _buildProbeCard(context, colors, theme, core);

              if (constraints.maxWidth >= 1020) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: inboundCard),
                      const SizedBox(width: 16),
                      Expanded(child: memoryCard),
                      const SizedBox(width: 16),
                      Expanded(child: coreCard),
                      const SizedBox(width: 16),
                      Expanded(child: probeCard),
                    ],
                  ),
                );
              }
              if (constraints.maxWidth >= 640) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: inboundCard),
                          const SizedBox(width: 14),
                          Expanded(child: memoryCard),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: coreCard),
                          const SizedBox(width: 14),
                          Expanded(child: probeCard),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  inboundCard,
                  const SizedBox(height: 14),
                  memoryCard,
                  const SizedBox(height: 14),
                  coreCard,
                  const SizedBox(height: 14),
                  probeCard,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFaultCard(
    BuildContext context,
    String cause,
    Desk colors,
    TextTheme theme,
  ) {
    final (title, hint, isTunErr) = _summarizeError(cause);
    final retained = Platform.isWindows && isTunErr && model.systemProxy && !model.tunEnabled;
    final showTunFallback = !retained && (model.tunEnabled || isTunErr);

    return Panel(
      fillColor: colors.panelSolid,
      borderColor: colors.bad.withValues(alpha: 0.28),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final info = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.bad.withValues(alpha: 0.11),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: 17,
                    color: colors.bad,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(retained ? '系统代理仍在运行。$hint' : hint, style: theme.bodySmall),
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: () =>
                            setState(() => _errorExpanded = !_errorExpanded),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _errorExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 15,
                                color: colors.subtle,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                _errorExpanded ? '收起原始报错' : '展开原始报错',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.subtle,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_errorExpanded) ...[
                        const SizedBox(height: 8),
                        Panel(
                          subtle: true,
                          borderRadius: 10,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: SelectableText(
                                cause,
                                style: Desk.mono.copyWith(
                                  fontSize: 11.5,
                                  color: colors.bad,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );

            final actions = Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (showTunFallback)
                  FilledButton(
                    onPressed: model.busy
                        ? null
                        : () => unawaited(
                            Platform.isAndroid
                                ? model.setSystemProxy(true)
                                : _fallbackToSystemProxy(),
                          ),
                    child: Text(
                      Platform.isAndroid ? '重试开启 VPN' : '关闭 TUN 改用系统代理',
                    ),
                  ),
                OutlinedButton(
                  onPressed: () => widget.visit(Destination.config),
                  child: const Text('打开配置'),
                ),
                TextButton(
                  onPressed: () => widget.visit(Destination.logs),
                  child: const Text('查看日志'),
                ),
              ],
            );

            if (constraints.maxWidth >= 660) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 16),
                  actions,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, const SizedBox(height: 12), actions],
            );
          },
        ),
      ),
    );
  }

  Widget _buildActivityCard(
    BuildContext context, {
    required Desk colors,
    required TextTheme theme,
    required double cardWidth,
    required String downNum,
    required String downUnit,
    required String upNum,
    required String upUnit,
    required double peakDown,
    required double peakUp,
    required String memTotalText,
    required String memDetailText,
  }) {
    final innerWidth = math.max(120.0, cardWidth - 40.0);
    final samples = _resampleColumns(
      model.downSpeedHistory,
      model.upSpeedHistory,
      _MicroDotSpectrumPainter.columnCount,
    );
    final hoverIdx = _hoverCol;
    String? hoverText;
    if (hoverIdx != null && hoverIdx >= 0 && hoverIdx < samples.$1.length) {
      final secAgo = samples.$1.length - 1 - hoverIdx;
      final d = model.running ? samples.$1[hoverIdx] : 0.0;
      final u = model.running ? samples.$2[hoverIdx] : 0.0;
      hoverText =
          '${secAgo == 0 ? "现在" : "-${secAgo}s"} · ↓ ${_formatRate(d)}  ↑ ${_formatRate(u)}';
    }

    return GlassPanel(
      child: Padding(
        padding: const EdgeInsets.all(GlassTokens.inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Card header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: () => widget.visit(
                        Platform.isAndroid
                            ? Destination.tools
                            : Destination.connections,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('活动', style: theme.titleMedium),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: colors.subtle,
                          ),
                        ],
                      ),
                    ),
                    Text(
                      model.sampled
                          ? '60 秒采样'
                          : model.running
                          ? '等待采样'
                          : '内核未运行',
                      style: TextStyle(fontSize: 11.5, color: colors.subtle),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Big tabular download / upload readouts
                Row(
                  children: [
                    Expanded(
                      child: _RateReadout(
                        prefix: '↓ 下载',
                        number: downNum,
                        unit: downUnit,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _RateReadout(
                        prefix: '↑ 上传',
                        number: upNum,
                        unit: upUnit,
                        color: colors.upload,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 64-column bidirectional circular micro-dot pulse matrix
                SizedBox(
                  height: 104,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.precise,
                    onExit: (_) => setState(() => _hoverCol = null),
                    onHover: (event) {
                      final col =
                          (event.localPosition.dx /
                                  innerWidth *
                                  _MicroDotSpectrumPainter.columnCount)
                              .floor()
                              .clamp(
                                0,
                                _MicroDotSpectrumPainter.columnCount - 1,
                              );
                      if (col != _hoverCol) {
                        setState(() => _hoverCol = col);
                      }
                    },
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _MicroDotSpectrumPainter(
                                down: samples.$1,
                                up: samples.$2,
                                revision: model.sampleRevision,
                                running: model.running,
                                hoverCol: _hoverCol,
                                blue: colors.accent,
                                orange: colors.upload,
                                idleDown: colors.dotIdleDown,
                                idleUp: colors.dotIdleUp,
                                hoverFill: colors.isDark
                                    ? const Color(0x0fffffff)
                                    : const Color(0x0b0f172a),
                              ),
                            ),
                          ),
                        ),
                        if (hoverText != null)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.panelSolid,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: colors.lineStrong,
                                  ),
                                ),
                                child: Text(
                                  hoverText,
                                  style: Desk.mono.copyWith(
                                    fontSize: 10.5,
                                    height: 1.2,
                                    color: colors.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 6),

                // Time axis & peak readout
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      '-60 s',
                      style: Desk.mono.copyWith(
                        fontSize: 11,
                        color: colors.subtle,
                      ),
                    ),
                    Text(
                      '峰值 ↓ ${_formatRate(peakDown)}  ↑ ${_formatRate(peakUp)}',
                      style: Desk.mono.copyWith(
                        fontSize: 11,
                        color: colors.subtle,
                      ),
                    ),
                    Text(
                      '现在',
                      style: TextStyle(fontSize: 11, color: colors.subtle),
                    ),
                  ],
                ),
              ],
            ),

            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(height: 28),
                // 4-column tabular footer metrics (no nested LayoutBuilder inside IntrinsicHeight)
                if (innerWidth >= 340)
                  Row(
                    children: [
                      Expanded(
                        child: _FooterMetric(
                          label: '累计下载',
                          value: _formatBytes(model.traffic.downloadTotal),
                        ),
                      ),
                      Expanded(
                        child: _FooterMetric(
                          label: '累计上传',
                          value: _formatBytes(model.traffic.uploadTotal),
                        ),
                      ),
                      Expanded(
                        child: _FooterMetric(
                          label: '活跃连接',
                          value: '${model.traffic.activeConnections}',
                          onTap: () => widget.visit(Destination.connections),
                        ),
                      ),
                      Expanded(
                        child: Tooltip(
                          message: memDetailText,
                          child: _FooterMetric(
                            label: '内存',
                            value: memTotalText,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 16,
                    runSpacing: 10,
                    children: [
                      SizedBox(
                        width: (innerWidth - 16) / 2,
                        child: _FooterMetric(
                          label: '累计下载',
                          value: _formatBytes(model.traffic.downloadTotal),
                        ),
                      ),
                      SizedBox(
                        width: (innerWidth - 16) / 2,
                        child: _FooterMetric(
                          label: '累计上传',
                          value: _formatBytes(model.traffic.uploadTotal),
                        ),
                      ),
                      SizedBox(
                        width: (innerWidth - 16) / 2,
                        child: _FooterMetric(
                          label: '活跃连接',
                          value: '${model.traffic.activeConnections}',
                          onTap: () => widget.visit(Destination.connections),
                        ),
                      ),
                      SizedBox(
                        width: (innerWidth - 16) / 2,
                        child: Tooltip(
                          message: memDetailText,
                          child: _FooterMetric(
                            label: '内存',
                            value: memTotalText,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkCard(
    BuildContext context, {
    required Desk colors,
    required TextTheme theme,
    required CoreProcess core,
    required String primaryNode,
    required bool failed,
  }) {
    final running = model.running;
    final seg1Color = failed
        ? colors.bad
        : running
        ? colors.tealLine
        : colors.lineStrong;
    final seg2Color = failed || !running
        ? colors.lineStrong
        : model.routeMode == 'direct'
        ? colors.tealLine
        : colors.accent;
    final midRingColor = failed
        ? colors.bad
        : running
        ? colors.tealLine
        : colors.lineStrong;
    final endRingColor = failed
        ? colors.bad
        : running
        ? colors.accent
        : colors.lineStrong;

    final exitDisplay = !running
        ? '$primaryNode · 未运行'
        : model.routeMode == 'direct'
        ? '直连出口'
        : primaryNode;

    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Text('网络', style: theme.titleMedium),
                    const SizedBox(width: 8),
                    const BadgeChip('IPv4'),
                    const SizedBox(width: 5),
                    const BadgeChip('IPv6'),
                  ],
                ),
                const SizedBox(height: 16),

                // Config name + Custom frosted Outbound Mode Popover
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('配置', style: theme.bodySmall),
                          const SizedBox(height: 3),
                          InkWell(
                            onTap: () => widget.visit(Destination.config),
                            borderRadius: BorderRadius.circular(6),
                            child: Text(
                              model.maskSensitive(
                                model.applied.name.replaceFirst(
                                  RegExp(r'\.(ya?ml|toml)$'),
                                  '',
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: colors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('出站', style: theme.bodySmall),
                          const SizedBox(height: 3),
                          PopupMenuButton<String>(
                            enabled: !model.busy && core.apiUrl != null,
                            tooltip: '切换出站模式',
                            offset: const Offset(0, 28),
                            onSelected: (value) =>
                                unawaited(model.setRouteMode(value)),
                            itemBuilder: (ctx) => [
                              _modeMenuItem(
                                'rule',
                                '规则判定',
                                '按域名与 GeoSite 规则分流',
                                colors,
                              ),
                              _modeMenuItem(
                                'global',
                                '全局代理',
                                '全部流量经当前出口节点',
                                colors,
                              ),
                              _modeMenuItem(
                                'direct',
                                '直接连接',
                                '不经代理节点直接出网',
                                colors,
                              ),
                            ],
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    _modeLabel(model.routeMode),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: !model.busy && core.apiUrl != null
                                          ? colors.ink
                                          : colors.muted,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: colors.muted,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Surge 3-hop horizontal link ruler (zero glow)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: colors.ink,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        flex: 10,
                        child: Container(height: 2.2, color: seg1Color),
                      ),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.panelSolid,
                          shape: BoxShape.circle,
                          border: Border.all(color: midRingColor, width: 2.4),
                        ),
                      ),
                      Expanded(
                        flex: 15,
                        child: Container(height: 2.2, color: seg2Color),
                      ),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.panelSolid,
                          shape: BoxShape.circle,
                          border: Border.all(color: endRingColor, width: 2.4),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      '本机',
                      style: TextStyle(fontSize: 11.5, color: colors.muted),
                    ),
                    const Spacer(flex: 10),
                    Text(
                      failed
                          ? (Platform.isAndroid ? 'VPN 异常' : 'Wintun 异常')
                          : '网关',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: failed ? colors.bad : colors.inkSecondary,
                        fontWeight: failed ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    const Spacer(flex: 8),
                    Flexible(
                      flex: 14,
                      child: InkWell(
                        onTap: () => widget.visit(Destination.proxies),
                        borderRadius: BorderRadius.circular(6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Flexible(
                              child: Text(
                                exitDisplay,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: running ? colors.accent : colors.muted,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 14,
                              color: running ? colors.accent : colors.muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),

            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(height: 28),
                // Takeover switches
                if (Platform.isAndroid)
                  _SwitchRow(
                    title: 'VPN 代理（L3 TUN）',
                    badge: model.tunEnabled ? 'L3 TUN' : 'Android',
                    subtitle: '全流量 TCP/UDP/DNS 透明接管 · AvenRoute 原生栈',
                    value: model.systemProxy || model.tunEnabled,
                    onChanged: model.busy
                        ? null
                        : (val) => unawaited(model.setSystemProxy(val)),
                  )
                else ...[
                  _SwitchRow(
                    title: '系统代理',
                    subtitle: model.tunEnabled && model.liveTunAvailable ? '切换后关闭 TUN，保留当前内核' : '适用于遵循 Windows 代理设置的应用',
                    value: model.systemProxy,
                    onChanged: model.busy
                        ? null
                        : (val) => unawaited(model.setSystemProxy(val)),
                  ),
                  const SizedBox(height: 12),
                  Tooltip(
                    message: '通过 Wintun 虚拟网卡接管系统 TCP/UDP/DNS 流量，退出自动清理路由。',
                    child: _SwitchRow(
                      title: 'TUN 虚拟网卡',
                      badge: model.switchingTun ? '切换中' : model.liveTunAvailable ? '热切换' : 'Wintun',
                      subtitle: model.liveTunAvailable
                          ? model.systemProxy ? '就绪后关闭系统代理' : '保持内核运行 · 需管理员权限'
                          : model.running ? '当前内核需重启才能切换' : '需管理员权限',
                      value: model.tunEnabled,
                      onChanged: model.busy
                          ? null
                          : (val) => unawaited(model.setTunMode(val)),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _modeMenuItem(
    String value,
    String title,
    String desc,
    Desk colors,
  ) {
    final selected = model.routeMode == value;
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? colors.accent : colors.ink,
                  ),
                ),
                Text(desc, style: TextStyle(fontSize: 11, color: colors.muted)),
              ],
            ),
          ),
          if (selected)
            Icon(Icons.check_rounded, size: 16, color: colors.accent),
        ],
      ),
    );
  }

  Widget _buildInboundCard(Desk colors, TextTheme theme, CoreProcess core) {
    final endpoints = <(String, String?)>[
      if (core.mixed != null || (core.socks == null && core.http == null))
        ('Mixed', core.mixed),
      if (core.socks != null) ('SOCKS5', core.socks),
      if (core.http != null) ('HTTP', core.http),
      if (core.apiUrl != null) ('控制接口', core.apiUrl),
    ];

    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('监听入口', style: theme.titleMedium),
                    const BadgeChip('回环保护'),
                  ],
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < endpoints.length; i++) ...[
                  _CompactEndpointRow(endpoints[i].$1, endpoints[i].$2),
                  if (i + 1 < endpoints.length) const Divider(height: 12),
                ],
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                core.hasProcess ? '点击地址右侧按钮即可一键复制' : '启动内核后自动分配监听端口',
                style: TextStyle(fontSize: 11, color: colors.subtle),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMemoryCard(Desk colors, TextTheme theme) {
    final total = model.totalMemoryBytes;
    final coreMem = model.running ? model.coreMemoryBytes : 0;
    final appMem = model.appMemoryBytes;
    final coreFrac = total > 0 ? (coreMem / total).clamp(0.0, 1.0) : 0.0;
    final appFrac = total > 0 ? (appMem / total).clamp(0.0, 1.0) : 0.0;

    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        '内存占用',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: model.trimMemory,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          '释放内存',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  total > 0 ? _formatMemMb(total) : '—',
                  style: Desk.mono.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                    color: colors.ink,
                  ),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    height: 5,
                    color: colors.panelSubtle,
                    child: Row(
                      children: [
                        if (coreFrac > 0)
                          Expanded(
                            flex: math.max(1, (coreFrac * 1000).round()),
                            child: Container(color: colors.good),
                          ),
                        if (appFrac > 0)
                          Expanded(
                            flex: math.max(1, (appFrac * 1000).round()),
                            child: Container(color: colors.accent),
                          ),
                        if (coreFrac == 0 && appFrac == 0)
                          const Spacer(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.good,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'AvenRoute 内核',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: colors.muted),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        model.running ? _formatMemMb(coreMem) : '未运行',
                        style: Desk.mono.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: colors.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Kazenlo 界面',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: colors.muted),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _formatMemMb(appMem),
                        style: Desk.mono.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: colors.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCoreCard(Desk colors, TextTheme theme, CoreProcess core) {
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('内核', style: theme.titleMedium),
                    InkWell(
                      onTap: model.checking || model.busy
                          ? null
                          : model.checkUpdates,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          model.checking ? '检查中…' : '检查更新',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: model.checking || model.busy
                                ? colors.subtle
                                : colors.accent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'AvenRoute v${model.version}',
                      style: Desk.mono.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    if (core.pid != null) BadgeChip('PID ${core.pid}'),
                  ],
                ),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    model.updateMessage,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.bodySmall,
                  ),
                ),
              ],
            ),
            if (model.update != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: FilledButton(
                  onPressed: model.busy || model.checking
                      ? null
                      : model.installUpdate,
                  child: Text('安装 v${model.update!.version}'),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  '纯 Rust 单内核集成',
                  style: TextStyle(fontSize: 11, color: colors.subtle),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildProbeCard(
    BuildContext context,
    Desk colors,
    TextTheme theme,
    CoreProcess core,
  ) {
    final ready = !model.busy && core.systemProxyAddress != null;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('连通检测', style: theme.titleMedium),
                    BadgeChip(
                      ready ? '就绪' : '待启动',
                      color: ready ? colors.good : colors.muted,
                      background: ready
                          ? colors.good.withValues(alpha: 0.11)
                          : colors.panelSubtle,
                      borderColor: Colors.transparent,
                      mono: false,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '对比系统网络与本机代理访问 Gemini 首页的连通性，快速判断当前节点与分流是否生效。',
                  style: theme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: ready
                  ? () => _diagnose(context, core.systemProxyAddress!)
                  : null,
              icon: Icon(
                Icons.network_check_rounded,
                size: 16,
                color: ready ? colors.accent : colors.subtle,
              ),
              label: const Text('检测 Gemini 连接'),
            ),
          ],
        ),
      ),
    );
  }

  static (List<double>, List<double>) _resampleColumns(
    List<double> down,
    List<double> up,
    int count,
  ) {
    final outD = List<double>.filled(count, 0);
    final outU = List<double>.filled(count, 0);
    final srcLen = math.min(down.length, up.length);
    if (srcLen == 0) return (outD, outU);
    if (srcLen >= count) {
      final offset = srcLen - count;
      for (var i = 0; i < count; i++) {
        outD[i] = down[offset + i];
        outU[i] = up[offset + i];
      }
      return (outD, outU);
    }
    // Map available samples cleanly across the 64-column pulse matrix
    for (var i = 0; i < count; i++) {
      final idx = (i * srcLen / count).floor().clamp(0, srcLen - 1);
      outD[i] = down[idx];
      outU[i] = up[idx];
    }
    return (outD, outU);
  }
}

class _RateReadout extends StatelessWidget {
  const _RateReadout({
    required this.prefix,
    required this.number,
    required this.unit,
    required this.color,
  });

  final String prefix;
  final String number;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          prefix,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                number,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  letterSpacing: -0.5,
                  color: colors.ink,
                  fontFeatures: Desk.tabular,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FooterMetric extends StatelessWidget {
  const _FooterMetric({required this.label, required this.value, this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: colors.muted)),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: onTap != null ? colors.accent : colors.ink,
            fontFeatures: Desk.tabular,
          ),
        ),
      ],
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: content,
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.badge,
  });

  final String title;
  final String subtitle;
  final String? badge;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 6),
                    BadgeChip(badge!),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: colors.subtle),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Transform.scale(
          scale: 0.85,
          alignment: Alignment.centerRight,
          child: Switch(value: value, onChanged: onChanged),
        ),
      ],
    );
  }
}

/// Surge-style 64-column bidirectional circular micro-dot pulse matrix.
/// Zero curves, zero area fills, zero horizontal axis clutter.
class _MicroDotSpectrumPainter extends CustomPainter {
  _MicroDotSpectrumPainter({
    required this.down,
    required this.up,
    required this.revision,
    required this.running,
    required this.hoverCol,
    required this.blue,
    required this.orange,
    required this.idleDown,
    required this.idleUp,
    required this.hoverFill,
  });

  static const columnCount = 64;

  final List<double> down;
  final List<double> up;
  final int revision;
  final bool running;
  final int? hoverCol;
  final Color blue, orange, idleDown, idleUp, hoverFill;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final count = math.min(down.length, up.length);
    if (count == 0) return;

    final midY = (size.height * 0.57).roundToDouble();
    final colW = size.width / count;
    final radius = (colW * 0.24).clamp(1.2, 1.65);
    const pitchY = 4.2;

    double peakDown = 180 * 1024;
    double peakUp = 100 * 1024;
    for (var i = 0; i < count; i++) {
      if (down[i] > peakDown) peakDown = down[i];
      if (up[i] > peakUp) peakUp = up[i];
    }

    final maxUpDots = math.max(1, ((midY - 8) / pitchY).floor());
    final maxDownDots = math.max(1, ((size.height - midY - 8) / pitchY).floor());

    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < count; i++) {
      final cx = i * colW + colW / 2;
      final dVal = running ? down[i] : 0.0;
      final uVal = running ? up[i] : 0.0;

      if (hoverCol == i) {
        paint.color = hoverFill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(i * colW, 2, colW, size.height - 4),
            const Radius.circular(3),
          ),
          paint,
        );
      }

      // Download micro-dots stacking UP
      final dActive = dVal > 1024;
      final dDots = dActive
          ? (math.pow(dVal / peakDown, 0.7).toDouble() * maxUpDots)
                .round()
                .clamp(2, maxUpDots)
          : 1;
      paint.color = dActive ? blue : idleDown;
      for (var k = 0; k < dDots; k++) {
        final cy = midY - 3.2 - k * pitchY;
        canvas.drawCircle(Offset(cx, cy), radius, paint);
      }

      // Upload micro-dots stacking DOWN
      final uActive = uVal > 512;
      final uDots = uActive
          ? (math.pow(uVal / peakUp, 0.7).toDouble() * maxDownDots)
                .round()
                .clamp(2, maxDownDots)
          : 1;
      paint.color = uActive ? orange : idleUp;
      for (var k = 0; k < uDots; k++) {
        final cy = midY + 3.2 + k * pitchY;
        canvas.drawCircle(Offset(cx, cy), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MicroDotSpectrumPainter old) =>
      old.revision != revision ||
      old.running != running ||
      old.hoverCol != hoverCol ||
      old.blue != blue ||
      old.orange != orange;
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

class _CompactEndpointRow extends StatefulWidget {
  const _CompactEndpointRow(this.label, this.address);
  final String label;
  final String? address;

  @override
  State<_CompactEndpointRow> createState() => _CompactEndpointRowState();
}

class _CompactEndpointRowState extends State<_CompactEndpointRow> {
  Timer? _timer;
  bool _copied = false;

  @override
  void didUpdateWidget(covariant _CompactEndpointRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) {
      _timer?.cancel();
      _copied = false;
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
    try {
      await Clipboard.setData(ClipboardData(text: address));
    } catch (_) {
      return;
    }
    if (!mounted || widget.address != address) return;
    _timer?.cancel();
    setState(() => _copied = true);
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final addr = widget.address;
    // Keep the port visible at desktop scaling. Copy always uses the full URL.
    final display = addr != null && addr.startsWith('http://')
        ? Uri.tryParse(addr)?.authority ?? addr
        : addr;
    return Row(
      children: [
        Text(
          widget.label,
          style: TextStyle(fontSize: 12, color: colors.muted),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SelectableText(
              display ?? '未监听',
              maxLines: 1,
              style: Desk.mono.copyWith(
                fontSize: 12,
                fontWeight: addr == null ? FontWeight.w400 : FontWeight.w600,
                color: addr == null ? colors.subtle : colors.ink,
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: _copied ? '已复制' : '复制 ${widget.label} 地址 ${addr ?? ''}',
          child: InkWell(
            onTap: addr == null ? null : _copy,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                _copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 14,
                color: _copied
                    ? colors.good
                    : addr == null
                    ? colors.lineStrong
                    : colors.subtle,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
