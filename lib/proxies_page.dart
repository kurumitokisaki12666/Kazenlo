import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'clash_api.dart';
import 'main.dart' show Destination;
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
  var _showSearch = false;
  var _sortByDelay = false;

  AppModel get model => widget.model;

  @override
  Widget build(BuildContext context) {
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
    var visibleMembers = activeGroup == null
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
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const PageTitle('代理'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_showSearch)
                    SizedBox(
                      width: 200,
                      child: TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '筛选节点…',
                          prefixIcon: const Icon(Icons.search, size: 17),
                          suffixIcon: IconButton(
                            tooltip: '关闭筛选',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () => setState(() {
                              _search = '';
                              _showSearch = false;
                            }),
                          ),
                        ),
                        onChanged: (value) => setState(() => _search = value),
                      ),
                    )
                  else
                    IconButton(
                      tooltip: '搜索节点',
                      onPressed: groups.isEmpty
                          ? null
                          : () => setState(() => _showSearch = true),
                      icon: const Icon(Icons.search_rounded, size: 20),
                    ),
                  if (activeGroup != null)
                    OutlinedButton.icon(
                      onPressed: () =>
                          setState(() => _sortByDelay = !_sortByDelay),
                      icon: const Icon(Icons.sort_rounded, size: 17),
                      label: Text(_sortByDelay ? '延迟升序' : '默认排序'),
                    ),
                  if (activeGroup != null)
                    FilledButton.icon(
                      onPressed: model.testingDelays
                          ? model.cancelDelayTests
                          : model.busy
                          ? null
                          : () => model.testGroupDelays(activeGroup!.name),
                      icon: Icon(
                        model.testingDelays
                            ? Icons.stop_rounded
                            : Icons.bolt_rounded,
                        size: 17,
                      ),
                      label: Text(model.testingDelays ? '停止测速' : '测速'),
                    ),
                  IconButton(
                    tooltip: '刷新节点状态',
                    onPressed: model.running && !model.busy
                        ? model.refreshRuntimeState
                        : null,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ],
              ),
            ],
          ),
          if (errorBanner != null) ...[
            const SizedBox(height: 14),
            Panel(
              borderColor: colors.bad.withValues(alpha: 0.6),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  errorBanner,
                  style: theme.bodySmall?.copyWith(color: colors.bad),
                ),
              ),
            ),
          ] else if (model.proxyMessage != null) ...[
            const SizedBox(height: 10),
            SelectableText(
              model.proxyMessage!,
              style: theme.bodySmall?.copyWith(
                color: model.proxyMessage!.contains('失败')
                    ? colors.bad
                    : colors.muted,
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (!model.running)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('内核尚未运行', style: theme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      '请先在「配置」页导入订阅链接或切换配置文件，或点击右上角「启动」拉起内核。',
                      style: theme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => widget.visit(Destination.config),
                          icon: const Icon(Icons.layers_outlined, size: 17),
                          label: const Text('前往配置页导入订阅'),
                        ),
                        OutlinedButton.icon(
                          onPressed: model.busy ? null : model.toggleCore,
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('启动内核'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else if (groups.isEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('当前配置没有策略组', style: theme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      '当前生效配置「${model.applied.name}」不包含代理策略组。请前往「配置」页导入订阅或 YAML 配置。',
                      style: theme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => widget.visit(Destination.config),
                      icon: const Icon(Icons.layers_outlined, size: 17),
                      label: const Text('前往配置页'),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final g in groups) ...[
                    _GroupPill(
                      label: g.name,
                      selected: g.name == activeGroup?.name,
                      onTap: () => setState(() => _selectedGroup = g.name),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            if (activeGroup != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${activeGroup.type} · 当前：${activeGroup.now ?? "未选择"}',
                    style: theme.bodySmall,
                  ),
                  Text(
                    '共 ${visibleMembers.length} 个节点',
                    style: theme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Balanced 225px cards with protocol badge hidden per user spec
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final member in visibleMembers)
                    _NodeCard(
                      name: member,
                      selected: activeGroup.now == member,
                      delayMs:
                          model.liveDelays[member] ??
                          model.proxies[member]?.delayMs,
                      delayError: model.liveDelayErrors[member],
                      onTap: () => model.selectProxy(activeGroup!.name, member),
                    ),
                ],
              ),
            ],
          ],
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.accent : colors.panel,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: selected ? colors.accent : colors.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : colors.ink,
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
    if (err == null || err.isEmpty) return '失败';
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
    final theme = Theme.of(context).textTheme;
    final delayText = delayMs == null
        ? '未测速'
        : delayMs! < 0
        ? _shortError(delayError)
        : '$delayMs ms';
    final delayColor = delayMs == null
        ? colors.muted
        : delayMs! < 0
        ? colors.bad
        : delayMs! < 250
        ? colors.good
        : colors.warn;

    final card = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Desk.radius),
      child: SizedBox(
        width: 225,
        child: Panel(
          borderRadius: Desk.radius,
          fillColor: selected ? colors.selection : colors.panel,
          borderColor: selected ? colors.accent : colors.line,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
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
                        style: theme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: colors.accent,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    delayText,
                    style: Desk.mono.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: delayColor,
                    ),
                  ),
                ),
              ],
            ),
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
