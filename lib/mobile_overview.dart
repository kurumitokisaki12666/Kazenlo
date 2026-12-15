import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'main.dart' show Destination;
import 'motion_widgets.dart';
import 'theme.dart';

/// Deeply redesigned Android mobile home inspired by Surge iOS & Apple Liquid Glass:
/// centered animated Power Orb, inline 3-mode switcher, 2x2 glass telemetry tiles,
/// live gradient waveform, and one-tap Surge-style tool shortcuts.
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
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String _fmtRate(double bps) {
    if (bps < 1024) return '${bps.toStringAsFixed(0)} B/s';
    if (bps < 1024 * 1024) return '${(bps / 1024).toStringAsFixed(1)} KB/s';
    return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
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
    final connected = model.systemProxy || model.tunEnabled;
    final running = model.running;
    final cause = model.applyFailure ?? model.core.error;
    final primaryNode = model.proxyGroups.isNotEmpty
        ? (model.proxyGroups.first.now ?? model.applied.name)
        : model.applied.name;
    final totalBytes = model.traffic.downloadTotal + model.traffic.uploadTotal;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Centered Liquid Glass Power Orb Hero
          MotionEntrance(
            child: _buildHeroSection(
              colors: colors,
              connected: connected,
              running: running,
              primaryNode: model.maskSensitive(primaryNode),
            ),
          ),

          if (cause != null) ...[
            const SizedBox(height: 12),
            MotionEntrance(
              delay: const Duration(milliseconds: 40),
              child: _buildErrorBanner(colors, theme, cause),
            ),
          ],

          const SizedBox(height: 14),

          // 2. Inline Surge-style 3-Mode Segmented Switcher
          MotionEntrance(
            delay: const Duration(milliseconds: 60),
            child: _buildModeBar(colors),
          ),

          const SizedBox(height: 14),

          // 3. 2x2 iOS Control-Center Telemetry Bento
          MotionEntrance(
            delay: const Duration(milliseconds: 110),
            child: Row(
              children: [
                Expanded(
                  child: _GlassTile(
                    onTap: () => widget.visit(Destination.tools),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.speed_rounded, size: 15, color: colors.accent),
                            const SizedBox(width: 6),
                            Text(
                              '实时网速',
                              style: TextStyle(fontSize: 12, color: colors.muted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '↓ ${_fmtRate(model.downBytesPerSec)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '↑ ${_fmtRate(model.upBytesPerSec)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 10),
                        // Minimal iOS-style live downlink/uplink proportion bar (no cheesy waveform)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: SizedBox(
                            height: 5,
                            child: Row(
                              children: [
                                Expanded(
                                  flex: math.max(
                                    1,
                                    (model.downBytesPerSec + 1024).round(),
                                  ),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 280),
                                    color: connected
                                        ? colors.good
                                        : colors.accent.withValues(alpha: 0.45),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Expanded(
                                  flex: math.max(
                                    1,
                                    (model.upBytesPerSec + 256).round(),
                                  ),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 280),
                                    color: colors.warn.withValues(
                                      alpha: connected ? 0.85 : 0.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _GlassTile(
                    onTap: () => widget.visit(Destination.tools),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.data_usage_rounded, size: 15, color: colors.good),
                            const SizedBox(width: 6),
                            Text(
                              '累计流量',
                              style: TextStyle(fontSize: 12, color: colors.muted),
                            ),
                            const Spacer(),
                            Icon(Icons.chevron_right_rounded, size: 15, color: colors.subtle),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _fmtBytes(totalBytes),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '↓ ${_fmtBytes(model.traffic.downloadTotal)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.inkSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          '↑ ${_fmtBytes(model.traffic.uploadTotal)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          MotionEntrance(
            delay: const Duration(milliseconds: 160),
            child: Row(
              children: [
                Expanded(
                  child: _GlassTile(
                    onTap: () => widget.visit(Destination.config),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.layers_outlined, size: 15, color: colors.accent),
                            const SizedBox(width: 6),
                            Text(
                              '当前配置',
                              style: TextStyle(fontSize: 12, color: colors.muted),
                            ),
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
                        const SizedBox(height: 4),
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
                  child: _GlassTile(
                    onTap: () => widget.visit(Destination.connections),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.memory_rounded, size: 15, color: colors.warn),
                            const SizedBox(width: 6),
                            Text(
                              '常驻内核',
                              style: TextStyle(fontSize: 12, color: colors.muted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          running ? _fmtMem(model.coreMemoryBytes) : '未启动',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: running ? colors.ink : colors.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          running
                              ? '${model.traffic.activeConnections} 活跃连接 · v${model.version}'
                              : '点击上方一键启动',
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

          const SizedBox(height: 14),

          // 4. Surge-style Quick Tools Bar
          MotionEntrance(
            delay: const Duration(milliseconds: 210),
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

  Widget _buildHeroSection({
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
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: connected
                  ? [
                      colors.good.withValues(alpha: colors.isDark ? 0.18 : 0.12),
                      colors.accent.withValues(alpha: colors.isDark ? 0.12 : 0.08),
                      colors.panelSolid,
                    ]
                  : [
                      colors.accent.withValues(alpha: colors.isDark ? 0.12 : 0.07),
                      colors.panelSolid,
                      colors.panelSolid,
                    ],
            ),
            border: Border.all(
              color: connected
                  ? colors.good.withValues(alpha: 0.35 + 0.15 * wave)
                  : colors.lineStrong,
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: connected ? 0.16 + 0.06 * wave : 0.05),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            children: [
              // Animated Concentric Power Orb
              SpringPress(
                onTap: model.busy
                    ? null
                    : () => unawaited(model.setSystemProxy(!connected)),
                child: SizedBox(
                  width: 128,
                  height: 128,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (connected) ...[
                        Container(
                          width: 96 + 32 * t,
                          height: 96 + 32 * t,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.good.withValues(alpha: (1 - t) * 0.45),
                              width: 2,
                            ),
                          ),
                        ),
                        Container(
                          width: 96 + 32 * ((t + 0.5) % 1.0),
                          height: 96 + 32 * ((t + 0.5) % 1.0),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.accent.withValues(
                                alpha: (1 - ((t + 0.5) % 1.0)) * 0.35,
                              ),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ],
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        width: 92,
                        height: 92,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: connected
                                ? [colors.good, colors.accent]
                                : [
                                    colors.accent,
                                    colors.accent.withValues(alpha: 0.72),
                                  ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.38 + 0.14 * wave),
                              blurRadius: 22,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Center(
                          child: model.busy
                              ? const SizedBox(
                                  width: 30,
                                  height: 30,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.8,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  connected
                                      ? Icons.power_settings_new_rounded
                                      : Icons.bolt_rounded,
                                  size: 40,
                                  color: Colors.white,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                connected
                    ? '已连接 · L3 TUN 全流量接管'
                    : running
                    ? 'AvenRoute 内核常驻就绪'
                    : '轻触开启全流量代理',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: connected ? colors.good : colors.muted,
                ),
              ),
              const SizedBox(height: 6),
              // Tappable current node capsule
              InkWell(
                onTap: () => widget.visit(Destination.proxies),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: colors.canvas.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.public_rounded, size: 14, color: accent),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          primaryNode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                          ),
                        ),
                      ),
                      if (connected && model.policyStats.startedAtMs > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          _fmtUptime(model.policyStats.startedAtMs),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, size: 16, color: colors.subtle),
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
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.panelSolid,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.line),
      ),
      child: Row(
        children: [
          for (final (value, label, icon) in modes)
            Expanded(
              child: GestureDetector(
                onTap: () => unawaited(model.setRouteMode(value)),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: model.routeMode == value
                        ? colors.accent.withValues(alpha: 0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: 14,
                        color: model.routeMode == value ? colors.accent : colors.muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: model.routeMode == value
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: model.routeMode == value ? colors.accent : colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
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
                    '运行提示',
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

class _GlassTile extends StatelessWidget {
  const _GlassTile({required this.child, this.onTap});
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
    return SpringPress(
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
            Icon(icon, size: 18, color: colors.accent),
            const SizedBox(height: 4),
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
    );
  }
}

