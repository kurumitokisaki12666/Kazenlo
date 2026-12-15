import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'clash_api.dart';
import 'theme.dart';

/// Surge iOS-inspired real-time & per-node traffic statistics page.
class StatsPage extends StatefulWidget {
  const StatsPage(this.model, {super.key});
  final AppModel model;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  Timer? _tick;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    unawaited(model.refreshPolicyStats());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (model.running) {
        unawaited(model.refreshPolicyStats());
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String _formatRate(double bps) {
    if (bps < 1024) return '${bps.toStringAsFixed(0)} B/s';
    if (bps < 1024 * 1024) return '${(bps / 1024).toStringAsFixed(1)} KB/s';
    return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  static String _formatDuration(Duration d) {
    if (d.inSeconds <= 0) return '0 秒';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) return '$h 时 $m 分 $s 秒';
    if (m > 0) return '$m 分 $s 秒';
    return '$s 秒';
  }

  static String _formatStartTime(int ms) {
    if (ms <= 0) return '未运行';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final period = dt.hour < 12 ? '上午' : '下午';
    final h12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$period $h12:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final stats = model.policyStats;
    final running = model.running;
    final startedAt = stats.startedAtMs;
    final elapsed = running && startedAt > 0
        ? DateTime.now().difference(
            DateTime.fromMillisecondsSinceEpoch(startedAt),
          )
        : Duration.zero;
    final totalUp = running
        ? max(stats.uploadTotal, model.traffic.uploadTotal)
        : stats.uploadTotal;
    final totalDown = running
        ? max(stats.downloadTotal, model.traffic.downloadTotal)
        : stats.downloadTotal;
    final totalBytes = totalUp + totalDown;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Surge-style summary card
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('实时统计', style: theme.titleMedium),
                      const Spacer(),
                      if (running)
                        TextButton.icon(
                          onPressed: () => unawaited(model.resetPolicyStats()),
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: const Text('重置'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _SummaryMetric(
                          label: '执行时长',
                          value: running ? _formatDuration(elapsed) : '未运行',
                          sub: running ? 'AvenRoute 原生内核' : '开启 VPN 后开始统计',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SummaryMetric(
                          label: '开始时间',
                          value: running ? _formatStartTime(startedAt) : '—',
                          sub: running ? '今天' : '',
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _SummaryMetric(
                          label: '总流量',
                          value: _formatBytes(totalBytes),
                          sub:
                              '↓ ${_formatBytes(totalDown)}  ↑ ${_formatBytes(totalUp)}',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SummaryMetric(
                          label: '实时速度',
                          value: '↓ ${_formatRate(model.downBytesPerSec)}',
                          sub: '↑ ${_formatRate(model.upBytesPerSec)}',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(
                  '节点 / 策略流量明细',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.inkSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  '${stats.policies.length} 项',
                  style: TextStyle(fontSize: 12, color: colors.subtle),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          if (stats.policies.isEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 32,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.bar_chart_rounded,
                      size: 32,
                      color: colors.subtle,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      running ? '暂无节点流量记录，发起网络请求后将自动按节点统计。' : '开启 VPN 后将自动按每个节点和策略统计流量与 24 小时趋势。',
                      textAlign: TextAlign.center,
                      style: theme.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          else
            for (final item in stats.policies) ...[
              _PolicyTrafficCard(
                stat: item,
                formatBytes: _formatBytes,
                formatRate: _formatRate,
              ),
              const SizedBox(height: 12),
            ],
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    required this.sub,
  });

  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: colors.muted),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: colors.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (sub.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: colors.subtle,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _PolicyTrafficCard extends StatelessWidget {
  const _PolicyTrafficCard({
    required this.stat,
    required this.formatBytes,
    required this.formatRate,
  });

  final PolicyTrafficStat stat;
  final String Function(int) formatBytes;
  final String Function(double) formatRate;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final maxHour = stat.hourly.fold<int>(0, max);
    final isDirect = stat.name.toUpperCase() == 'DIRECT';
    final isReject = stat.name.toUpperCase() == 'REJECT';
    final barColor = isReject
        ? colors.bad
        : isDirect
        ? colors.good
        : colors.accent;

    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: colors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '↓ ${formatBytes(stat.download)}  ↑ ${formatBytes(stat.upload)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.inkSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '峰值 ↓ ${formatRate(stat.peakDown.toDouble())}  ↑ ${formatRate(stat.peakUp.toDouble())} · ${stat.connections} 连接',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.subtle,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatBytes(stat.total),
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // 24-hour Surge-style pill bar histogram
            SizedBox(
              height: 48,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final bucket in stat.hourly)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1.5,
                              ),
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  width: 5,
                                  height: maxHour <= 0 || bucket <= 0
                                      ? 4
                                      : max(5.0, 44.0 * (bucket / maxHour)),
                                  decoration: BoxDecoration(
                                    color: bucket > 0
                                        ? barColor
                                        : colors.lineStrong,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (maxHour > 0) ...[
                    const SizedBox(width: 8),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          formatBytes(maxHour),
                          style: TextStyle(
                            fontSize: 9.5,
                            color: colors.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          formatBytes(maxHour ~/ 2),
                          style: TextStyle(
                            fontSize: 9.5,
                            color: colors.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '24 小时前',
                  style: TextStyle(fontSize: 10, color: colors.subtle),
                ),
                Text(
                  '12 小时前',
                  style: TextStyle(fontSize: 10, color: colors.subtle),
                ),
                Text(
                  '现在',
                  style: TextStyle(fontSize: 10, color: colors.subtle),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
