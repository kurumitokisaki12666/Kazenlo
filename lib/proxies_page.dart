import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'clash_api.dart';
import 'main.dart' show Destination;
import 'mobile_proxies.dart';
import 'theme.dart';

class ProxiesPage extends StatefulWidget {
  const ProxiesPage(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<ProxiesPage> createState() => _ProxiesPageState();
}

class _ProxiesPageState extends State<ProxiesPage> {
  String? _selectedGroup;
  String _search = '';
  var _sortByDelay = false;

  AppModel get model => widget.model;

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) {
      return MobileProxiesPage(model, widget.visit);
    }
    final theme = Theme.of(context).textTheme;
    final colors = Desk.of(context);
    final groups = model.proxyGroups;
    ProxyNodeInfo? activeGroup;
    if (groups.isNotEmpty) {
      activeGroup = groups.firstWhere(
        (g) => g.name == _selectedGroup,
        orElse: () => groups.first,
      );
    }

    final query = _search.trim().toLowerCase();
    final visibleMembers = activeGroup == null
        ? const <String>[]
        : activeGroup.all
              .where(
                (member) =>
                    query.isEmpty || member.toLowerCase().contains(query),
              )
              .toList(growable: true);

    if (_sortByDelay) {
      visibleMembers.sort((a, b) {
        final da = model.liveDelays[a] ?? model.proxies[a]?.delayMs;
        final db = model.liveDelays[b] ?? model.proxies[b]?.delayMs;
        final va = (da == null || da < 0) ? 999999 : da;
        final vb = (db == null || db < 0) ? 999999 : db;
        return va.compareTo(vb);
      });
    }

    final errorBanner = model.applyFailure;

    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (errorBanner != null) ...[
            Panel(
              fillColor: colors.panelSolid,
              borderColor: colors.bad.withValues(alpha: 0.30),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 17,
                      color: colors.bad,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        errorBanner,
                        style: theme.bodySmall?.copyWith(color: colors.bad),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],

          if (!model.running)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final info = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('内核尚未运行', style: theme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          '请先前往「配置」页导入订阅，或点击右上角状态胶囊启动内核。',
                          style: theme.bodySmall,
                        ),
                      ],
                    );
                    final actions = Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed: model.busy ? null : model.toggleCore,
                          child: const Text('启动内核'),
                        ),
                        OutlinedButton(
                          onPressed: () => widget.visit(Destination.config),
                          child: const Text('前往配置'),
                        ),
                      ],
                    );
                    if (box.maxWidth >= 560) {
                      return Row(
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
            )
          else if (groups.isEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('当前配置没有策略组', style: theme.titleMedium),
                          const SizedBox(height: 4),
                          Text(
                            '当前生效配置「${model.applied.name}」不包含代理策略组，可在配置页导入订阅或 YAML。',
                            style: theme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: () => widget.visit(Destination.config),
                      child: const Text('打开配置'),
                    ),
                  ],
                ),
              ),
            )
          else
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Top bar: group tabs + compact controls
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final g in groups) ...[
                                _GroupPill(
                                  label: g.name,
                                  selected: g.name == activeGroup?.name,
                                  onTap: () =>
                                      setState(() => _selectedGroup = g.name),
                                ),
                                const SizedBox(width: 6),
                              ],
                            ],
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 185,
                              child: TextField(
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: '筛选节点…',
                                  prefixIcon: Icon(
                                    Icons.search_rounded,
                                    size: 16,
                                    color: colors.subtle,
                                  ),
                                  suffixIcon: _search.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: '清除筛选',
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 15,
                                          ),
                                          onPressed: () =>
                                              setState(() => _search = ''),
                                        ),
                                ),
                                onChanged: (value) =>
                                    setState(() => _search = value),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  setState(() => _sortByDelay = !_sortByDelay),
                              style: _sortByDelay
                                  ? OutlinedButton.styleFrom(
                                      foregroundColor: colors.accent,
                                      side: BorderSide(color: colors.accent),
                                    )
                                  : null,
                              icon: const Icon(
                                Icons.swap_vert_rounded,
                                size: 16,
                              ),
                              label: const Text('按延迟'),
                            ),
                            if (activeGroup != null)
                              FilledButton.icon(
                                onPressed: model.testingDelays
                                    ? model.cancelDelayTests
                                    : model.busy
                                    ? null
                                    : () => model.testGroupDelays(
                                        activeGroup!.name,
                                      ),
                                icon: Icon(
                                  model.testingDelays
                                      ? Icons.stop_rounded
                                      : Icons.bolt_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  model.testingDelays ? '停止测速' : '测速',
                                ),
                              ),
                            IconButton(
                              tooltip: '刷新节点状态',
                              onPressed: model.running && !model.busy
                                  ? model.refreshRuntimeState
                                  : null,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                            ),
                          ],
                        ),
                      ],
                    ),

                    if (activeGroup != null) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              BadgeChip(activeGroup.type),
                              Text(
                                '当前：${activeGroup.now ?? "未选择"}',
                                style: theme.bodySmall?.copyWith(
                                  color: colors.inkSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              Text(
                                '共 ${visibleMembers.length} 个节点',
                                style: theme.bodySmall,
                              ),
                            ],
                          ),
                          if (model.proxyMessage != null)
                            Text(
                              model.proxyMessage!,
                              style: theme.bodySmall?.copyWith(
                                color: model.proxyMessage!.contains('失败')
                                    ? colors.bad
                                    : colors.muted,
                              ),
                            ),
                        ],
                      ),
                      const Divider(height: 24),

                      if (visibleMembers.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Center(
                            child: Text(
                              '没有匹配「$_search」的节点',
                              style: theme.bodySmall,
                            ),
                          ),
                        )
                      else
                        LayoutBuilder(
                          builder: (context, box) {
                            final cols = box.maxWidth >= 1220
                                ? 5
                                : box.maxWidth >= 960
                                ? 4
                                : box.maxWidth >= 700
                                ? 3
                                : box.maxWidth >= 430
                                ? 2
                                : 1;
                            const spacing = 10.0;
                            final cardW =
                                (box.maxWidth - spacing * (cols - 1)) / cols;
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              children: [
                                for (final member in visibleMembers)
                                  SizedBox(
                                    width: cardW,
                                    child: _NodeCard(
                                      name: member,
                                      selected: activeGroup!.now == member,
                                      delayMs:
                                          model.liveDelays[member] ??
                                          model.proxies[member]?.delayMs,
                                      delayError: model.liveDelayErrors[member],
                                      onTap: () => model.selectProxy(
                                        activeGroup!.name,
                                        member,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupPill extends StatelessWidget {
  const _GroupPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Material(
      color: selected ? colors.accent : colors.panelSolid,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: selected ? Colors.transparent : colors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        hoverColor: selected ? Colors.transparent : colors.panelHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : colors.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.name,
    required this.selected,
    required this.delayMs,
    required this.delayError,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final int? delayMs;
  final String? delayError;
  final VoidCallback onTap;

  static String _shortError(String? err) {
    if (err == null || err.isEmpty) return '超时';
    final lower = err.toLowerCase();
    if (lower.contains('timeout') || lower.contains('timed out')) return '超时';
    if (lower.contains('auth') ||
        lower.contains('unauthorized') ||
        lower.contains('password')) {
      return '认证失败';
    }
    if (lower.contains('tls') ||
        lower.contains('cert') ||
        lower.contains('handshake') ||
        lower.contains('quic')) {
      return '握手失败';
    }
    if (lower.contains('dns') || lower.contains('resolve')) return 'DNS失败';
    if (lower.contains('refused') || lower.contains('unreachable')) {
      return '连接拒绝';
    }
    if (lower.contains('status') || lower.contains('non-http')) return '状态异常';
    if (lower.contains('unsupported')) return '未支持';
    return '失败';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final delayText = delayMs == null
        ? '—'
        : delayMs! < 0
        ? _shortError(delayError)
        : '$delayMs ms';

    // Strict latency coloring: <100ms green, 100-250ms orange, >250ms or timeout red
    final delayColor = delayMs == null
        ? colors.subtle
        : delayMs! < 0 || delayMs! > 250
        ? colors.bad
        : delayMs! < 100
        ? colors.good
        : colors.warn;

    final card = Material(
      color: selected ? colors.selection : colors.panelSolid,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: selected ? colors.accent : colors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hoverColor: selected ? Colors.transparent : colors.panelSubtle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    delayText,
                    style: Desk.mono.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: delayColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    selected ? '✓ 使用中' : '点击切换',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? colors.accent : colors.subtle,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (delayMs != null &&
        delayMs! < 0 &&
        delayError != null &&
        delayError!.isNotEmpty) {
      return Tooltip(message: delayError!, child: card);
    }
    return card;
  }
}
