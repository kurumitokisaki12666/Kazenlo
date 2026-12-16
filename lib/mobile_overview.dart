import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'app_model.dart';
import 'main.dart' show Destination;
import 'motion_widgets.dart';
import 'theme.dart';

/// Refined Android mobile home combining:
/// - Compact Liquid Glass connect hero (subtle luminous orb, zero clumsy bulk)
/// - Restored original 64-column bidirectional vertical micro-dot stripe spectrum
/// - Full Total Memory (App + Core) with breakdown
/// - Inline 3-mode switcher & Surge-style quick actions
/// - Full-bleed edge-to-edge scrolling underneath the floating Liquid Glass dock
class MobileOverview extends StatefulWidget {
  const MobileOverview(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<MobileOverview> createState() => _MobileOverviewState();
}

class _MobileOverviewState extends State<MobileOverview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  var _showRawError = false;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  static (String num, String unit) _splitRate(double bytesPerSec) {
    if (bytesPerSec < 1024) return (bytesPerSec.toStringAsFixed(0), 'B/s');
    if (bytesPerSec < 1024 * 1024) {
      return ((bytesPerSec / 1024).toStringAsFixed(1), 'KB/s');
    }
    return ((bytesPerSec / (1024 * 1024)).toStringAsFixed(2), 'MB/s');
  }

  static String _fmtRate(double bps) {
    final (n, u) = _splitRate(bps);
    return '$n $u';
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String _fmtMem(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String _fmtUptime(int startedAtMs) {
    if (startedAtMs <= 0) return '00:00:00';
    final d = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(startedAtMs),
    );
    if (d.isNegative) return '00:00:00';
    final h = d.inHours.toString().padLeft(2, '0');
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final connected = model.systemProxy || model.tunEnabled;
    final running = model.running;
    final cause = model.applyFailure ?? model.core.error;
    final primaryNode = model.proxyGroups.isNotEmpty
        ? (model.proxyGroups.first.now ?? model.applied.name)
        : model.applied.name;

    final (downNum, downUnit) = model.sampled
        ? _splitRate(model.downBytesPerSec)
        : ('0', 'B/s');
    final (upNum, upUnit) = model.sampled
        ? _splitRate(model.upBytesPerSec)
        : ('0', 'B/s');

    double peakDown = 0;
    double peakUp = 0;
    if (running) {
      for (final v in model.downSpeedHistory) {
        if (v > peakDown) peakDown = v;
      }
      for (final v in model.upSpeedHistory) {
        if (v > peakUp) peakUp = v;
      }
    }

    final totalMemText = model.totalMemoryBytes > 0
        ? _fmtMem(model.totalMemoryBytes)
        : '—';
    final memSubText = running
        ? '内核 ${_fmtMem(model.coreMemoryBytes)} · 应用 ${_fmtMem(model.appMemoryBytes)}'
        : '应用 ${_fmtMem(model.appMemoryBytes)}';

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: bottomInset + 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Sleek Liquid Glass Connect Hero
          MotionEntrance(
            child: _buildConnectCard(
              colors: colors,
              connected: connected,
              running: running,
              primaryNode: model.maskSensitive(primaryNode),
            ),
          ),

          if (cause != null) ...[
            const SizedBox(height: 12),
            MotionEntrance(
              delay: const Duration(milliseconds: 30),
              child: _buildErrorBanner(colors, theme, cause),
            ),
          ],

          const SizedBox(height: 12),

          // 2. Inline 3-Mode Glass Switcher
          MotionEntrance(
            delay: const Duration(milliseconds: 50),
            child: _buildModeBar(colors),
          ),

          const SizedBox(height: 12),

          // 3. Activity Card with Restored Original Vertical Micro-Dot Stripes + Total Memory
          MotionEntrance(
            delay: const Duration(milliseconds: 90),
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        InkWell(
                          onTap: () => widget.visit(Destination.tools),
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
                              : running
                              ? '内核常驻'
                              : '内核未运行',
                          style: TextStyle(fontSize: 11.5, color: colors.subtle),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _RateReadout(
                            label: '↓ 下载',
                            labelColor: colors.accent,
                            numText: downNum,
                            unitText: downUnit,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _RateReadout(
                            label: '↑ 上传',
                            labelColor: colors.upload,
                            numText: upNum,
                            unitText: upUnit,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Restored original 64-column vertical micro-dot stripe spectrum
                    SizedBox(
                      height: 68,
                      child: CustomPaint(
                        painter: _MobileDotSpectrumPainter(
                          down: model.downSpeedHistory,
                          up: model.upSpeedHistory,
                          revision: model.sampleRevision,
                          running: running,
                          blue: colors.accent,
                          orange: colors.upload,
                          idleDown: colors.dotIdleDown,
                          idleUp: colors.dotIdleUp,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '-60 s',
                          style: TextStyle(fontSize: 10.5, color: colors.subtle),
                        ),
                        Text(
                          '峰值 ↓ ${_fmtRate(peakDown)}  ↑ ${_fmtRate(peakUp)}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: colors.subtle,
                            fontFeatures: Desk.tabular,
                          ),
                        ),
                        Text(
                          '现在',
                          style: TextStyle(fontSize: 10.5, color: colors.subtle),
                        ),
                      ],
                    ),
                    const Divider(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: _MiniStat(
                            label: '累计下载',
                            value: _fmtBytes(model.traffic.downloadTotal),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MiniStat(
                            label: '累计上传',
                            value: _fmtBytes(model.traffic.uploadTotal),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => widget.visit(Destination.connections),
                            borderRadius: BorderRadius.circular(8),
                            child: _MiniStat(
                              label: '活跃连接',
                              value: '${model.traffic.activeConnections}',
                              valueColor: colors.accent,
                              sub: running
                                  ? 'AvenRoute v${model.version}'
                                  : '点击查看连接',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MiniStat(
                            label: '总内存',
                            value: totalMemText,
                            sub: memSubText,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 4. Network & Profile Summary Row
          MotionEntrance(
            delay: const Duration(milliseconds: 140),
            child: Row(
              children: [
                Expanded(
                  child: _GlassCard(
                    onTap: () => widget.visit(Destination.config),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.layers_outlined, size: 15, color: colors.accent),
                            const SizedBox(width: 6),
                            Text('当前配置', style: TextStyle(fontSize: 12, color: colors.muted)),
                            const Spacer(),
                            Icon(Icons.chevron_right_rounded, size: 15, color: colors.subtle),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          model.maskSensitive(model.applied.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${model.proxyGroups.length} 策略组 · ${model.profiles.length} 订阅',
                          style: TextStyle(fontSize: 11.5, color: colors.subtle),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _GlassCard(
                    onTap: () => widget.visit(Destination.settings),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.shield_outlined, size: 15, color: colors.good),
                            const SizedBox(width: 6),
                            Text('网络参数', style: TextStyle(fontSize: 12, color: colors.muted)),
                            const Spacer(),
                            Icon(Icons.chevron_right_rounded, size: 15, color: colors.subtle),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'MTU ${model.vpnMtu} · ${model.vpnIpv6 ? "IPv4/6" : "IPv4"}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            fontFeatures: Desk.tabular,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          model.bypassApps.isEmpty
                              ? (model.vpnBypassLan ? '绕过局域网 · 全应用' : '全局接管')
                              : '${model.bypassAppMode == "include" ? "白名单" : "已排除"} ${model.bypassApps.length} 应用',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: colors.subtle),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 5. Surge-style Quick Tools Row
          MotionEntrance(
            delay: const Duration(milliseconds: 180),
            child: Row(
              children: [
                Expanded(
                  child: _QuickChip(
                    icon: Icons.bar_chart_rounded,
                    label: '节点统计',
                    onTap: () => widget.visit(Destination.tools),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickChip(
                    icon: Icons.public_rounded,
                    label: '切换节点',
                    onTap: () => widget.visit(Destination.proxies),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickChip(
                    icon: Icons.alt_route_rounded,
                    label: '规则',
                    onTap: () => widget.visit(Destination.rules),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _QuickChip(
                    icon: Icons.terminal_rounded,
                    label: '日志',
                    onTap: () => widget.visit(Destination.logs),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectCard({
    required Desk colors,
    required bool connected,
    required bool running,
    required String primaryNode,
  }) {
    final accent = connected ? colors.good : colors.accent;
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (context, _) {
        final t = _pulseCtrl.value;
        final wave = 0.5 + 0.5 * math.sin(t * 2 * math.pi);
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: connected
                  ? [
                      colors.good.withValues(alpha: colors.isDark ? 0.18 : 0.12),
                      colors.accent.withValues(alpha: colors.isDark ? 0.10 : 0.06),
                      colors.panelSolid,
                    ]
                  : [
                      colors.accent.withValues(alpha: colors.isDark ? 0.10 : 0.06),
                      colors.panelSolid,
                      colors.panelSolid,
                    ],
            ),
            border: Border.all(
              color: connected
                  ? colors.good.withValues(alpha: 0.34 + 0.14 * wave)
                  : colors.lineStrong,
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: connected ? 0.14 : 0.04),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: connected
                                ? colors.good
                                : running
                                ? colors.accent
                                : colors.subtle,
                            boxShadow: connected
                                ? [
                                    BoxShadow(
                                      color: colors.good.withValues(
                                        alpha: 0.5 + 0.3 * wave,
                                      ),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            connected
                                ? 'L3 TUN 运行中 · ${_fmtUptime(model.policyStats.startedAtMs)}'
                                : running
                                ? 'AvenRoute 内核常驻就绪'
                                : '轻触右侧按钮开启全流量代理',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: connected ? colors.good : colors.muted,
                              fontFeatures: Desk.tabular,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => widget.visit(Destination.proxies),
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              primaryNode,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: colors.ink,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: colors.subtle,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      connected
                          ? '全流量 TCP / UDP / DNS · 本地 ${model.core.systemProxyAddress ?? "127.0.0.1:17890"}'
                          : '支持热挂载 TUN，开关 VPN 零重启',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: colors.subtle),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SpringPress(
                onTap: model.busy
                    ? null
                    : () => unawaited(model.setSystemProxy(!connected)),
                child: SizedBox(
                  width: 74,
                  height: 74,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Kinetic precision orbital ring (Manim / Motion Canvas inspired)
                      CustomPaint(
                        size: const Size(74, 74),
                        painter: _KineticOrbPainter(
                          progress: t,
                          active: connected,
                          color: connected ? colors.good : colors.accent,
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: connected
                                ? [colors.good, colors.tealLine]
                                : [
                                    colors.accent,
                                    colors.accent.withValues(alpha: 0.78),
                                  ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.34),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Center(
                          child: model.busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  connected
                                      ? Icons.power_settings_new_rounded
                                      : Icons.bolt_rounded,
                                  size: 27,
                                  color: Colors.white,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildModeBar(Desk colors) {
    const modes = [
      ('rule', '规则模式', Icons.alt_route_rounded),
      ('global', '全局代理', Icons.public_rounded),
      ('direct', '全局直连', Icons.near_me_outlined),
    ];
    final activeIdx = modes
        .indexWhere((m) => m.$1 == model.routeMode)
        .clamp(0, modes.length - 1);
    final alignX = -1.0 + 2.0 * activeIdx / (modes.length - 1);
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.panelSolid,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.line),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotW = constraints.maxWidth / modes.length;
          return Stack(
            children: [
              AnimatedAlign(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutBack,
                alignment: Alignment(alignX, 0),
                child: Container(
                  width: slotW,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(
                      alpha: colors.isDark ? 0.22 : 0.14,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.accent.withValues(
                        alpha: colors.isDark ? 0.36 : 0.26,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (value, label, icon) in modes)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => unawaited(model.setRouteMode(value)),
                        child: Center(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                icon,
                                size: 14,
                                color: model.routeMode == value
                                    ? colors.accent
                                    : colors.muted,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: model.routeMode == value
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: model.routeMode == value
                                      ? colors.accent
                                      : colors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorBanner(Desk colors, TextTheme theme, String raw) {
    return Panel(
      fillColor: colors.bad.withValues(alpha: 0.08),
      borderColor: colors.bad.withValues(alpha: 0.30),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 18, color: colors.bad),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '运行异常提示',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: colors.bad,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _showRawError = !_showRawError),
                  child: Text(_showRawError ? '收起' : '详情'),
                ),
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.restartResidentCore()),
                  child: const Text('重试'),
                ),
              ],
            ),
            if (_showRawError)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(
                  raw,
                  style: Desk.mono.copyWith(fontSize: 11, color: colors.bad),
                ),
              )
            else
              Text(
                raw.split('\n').first,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.bodySmall?.copyWith(color: colors.inkSecondary),
              ),
          ],
        ),
      ),
    );
  }
}

class _RateReadout extends StatelessWidget {
  const _RateReadout({
    required this.label,
    required this.labelColor,
    required this.numText,
    required this.unitText,
  });

  final String label;
  final Color labelColor;
  final String numText;
  final String unitText;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              numText,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: colors.ink,
                letterSpacing: -0.8,
                height: 1.05,
                fontFeatures: Desk.tabular,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              unitText,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: colors.muted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    this.valueColor,
    this.sub,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: colors.muted)),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: valueColor ?? colors.ink,
            fontFeatures: Desk.tabular,
          ),
        ),
        if (sub != null && sub!.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            sub!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: colors.subtle,
              fontFeatures: Desk.tabular,
            ),
          ),
        ],
      ],
    );
  }
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return SpringPress(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: colors.panelSolid,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.line),
        ),
        child: child,
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return prism.ElasticPress(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            color: colors.panelSolid,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.line),
          ),
          child: Column(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.accent.withValues(
                    alpha: colors.isDark ? 0.16 : 0.10,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 17, color: colors.accent),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Precision vector orbital ring around the Hero connect orb (Manim / Motion Canvas style).
class _KineticOrbPainter extends CustomPainter {
  const _KineticOrbPainter({
    required this.progress,
    required this.active,
    required this.color,
  });

  final double progress;
  final bool active;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = size.width / 2 - 2.5;
    final basePaint = Paint()
      ..color = color.withValues(alpha: active ? 0.16 : 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(center, outerR, basePaint);

    if (!active) return;

    final angle = progress * math.pi * 2;
    final arcPaint = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: center, radius: outerR);
    canvas.drawArc(rect, angle, math.pi * 0.42, false, arcPaint);
    canvas.drawArc(
      rect,
      angle + math.pi,
      math.pi * 0.28,
      false,
      arcPaint..color = color.withValues(alpha: 0.40),
    );
  }

  @override
  bool shouldRepaint(_KineticOrbPainter old) =>
      old.progress != progress || old.active != active || old.color != color;
}

/// Restored Surge-style 64-column bidirectional vertical micro-dot stripe matrix.
class _MobileDotSpectrumPainter extends CustomPainter {
  const _MobileDotSpectrumPainter({
    required this.down,
    required this.up,
    required this.revision,
    required this.running,
    required this.blue,
    required this.orange,
    required this.idleDown,
    required this.idleUp,
  });

  final List<double> down;
  final List<double> up;
  final int revision;
  final bool running;
  final Color blue, orange, idleDown, idleUp;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final count = math.min(down.length, up.length);
    if (count == 0) return;

    final midY = (size.height * 0.56).roundToDouble();
    final colW = size.width / count;
    final radius = (colW * 0.24).clamp(1.15, 1.65);
    const pitchY = 4.2;

    double peakDown = 180 * 1024;
    double peakUp = 100 * 1024;
    for (var i = 0; i < count; i++) {
      if (down[i] > peakDown) peakDown = down[i];
      if (up[i] > peakUp) peakUp = up[i];
    }

    final maxUpDots = math.max(1, ((midY - 6) / pitchY).floor());
    final maxDownDots = math.max(1, ((size.height - midY - 6) / pitchY).floor());
    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < count; i++) {
      final cx = i * colW + colW / 2;
      final dVal = running ? down[i] : 0.0;
      final uVal = running ? up[i] : 0.0;

      final dActive = dVal > 1024;
      final dDots = dActive
          ? (math.pow(dVal / peakDown, 0.7).toDouble() * maxUpDots)
                .round()
                .clamp(2, maxUpDots)
          : 1;
      paint.color = dActive ? blue : idleDown;
      for (var k = 0; k < dDots; k++) {
        canvas.drawCircle(Offset(cx, midY - 3.0 - k * pitchY), radius, paint);
      }

      final uActive = uVal > 512;
      final uDots = uActive
          ? (math.pow(uVal / peakUp, 0.7).toDouble() * maxDownDots)
                .round()
                .clamp(2, maxDownDots)
          : 1;
      paint.color = uActive ? orange : idleUp;
      for (var k = 0; k < uDots; k++) {
        canvas.drawCircle(Offset(cx, midY + 3.0 + k * pitchY), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MobileDotSpectrumPainter oldDelegate) =>
      oldDelegate.revision != revision ||
      oldDelegate.running != running ||
      oldDelegate.blue != blue;
}
