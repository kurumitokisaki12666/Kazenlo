import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'design/glass.dart';

import 'app_model.dart';
import 'connections_page.dart';
import 'ip_purity_page.dart';
import 'logs_page.dart';
import 'network_tools_page.dart';
import 'rewrite_page.dart';
import 'rules_page.dart';
import 'stats_page.dart';
import 'theme.dart';

enum ToolTab {
  stats('统计', Icons.bar_chart_rounded),
  speed('测速', Icons.speed_rounded),
  purity('纯度', Icons.verified_user_outlined),
  connections('连接', Icons.show_chart_rounded),
  rules('规则', Icons.alt_route_rounded),
  rewrite('重写', Icons.auto_fix_high_rounded),
  logs('日志', Icons.terminal_rounded);

  const ToolTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Surge iOS-style Tools hub grouping Stats, Connections, Rules, and Logs
/// so the mobile bottom dock stays at a clean 5 tabs.
class ToolsPage extends StatelessWidget {
  // Purity uses AndroidView. Rewrite currently only stores configuration.
  static const desktopTabs = [ToolTab.stats, ToolTab.speed];

  const ToolsPage(
    this.model, {
    required this.activeTab,
    required this.onSelectTab,
    this.hasLogError = false,
    super.key,
  });

  final AppModel model;
  final ToolTab activeTab;
  final ValueChanged<ToolTab> onSelectTab;
  final bool hasLogError;

  @override
  Widget build(BuildContext context) {
    final tabs = Platform.isWindows ? desktopTabs : ToolTab.values;
    final current = tabs.contains(activeTab) ? activeTab : tabs.first;
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            gradient: GlassTokens.frost(colors.isDark),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: GlassTokens.edge(colors.isDark)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in tabs)
                  _ToolSegment(
                    label: tab.label,
                    icon: tab.icon,
                    selected: tab == current,
                    showDot: tab == ToolTab.logs && hasLogError,
                    onTap: () => onSelectTab(tab),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(
              key: ValueKey(current),
              child: switch (current) {
                ToolTab.stats => StatsPage(model),
                ToolTab.speed => NetworkToolsPage(model),
                ToolTab.purity => IpPurityPage(model),
                ToolTab.connections => ConnectionsPage(model),
                ToolTab.rules => RulesPage(model),
                ToolTab.rewrite => RewritePage(model),
                ToolTab.logs => LogsPage(model, active: true),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolSegment extends StatelessWidget {
  const _ToolSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.showDot,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final fg = selected ? colors.accent : colors.muted;
    return Material(
      color: selected
          ? colors.accent.withValues(alpha: 0.14)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (showDot) ...[
                const SizedBox(width: 4),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: colors.bad,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
