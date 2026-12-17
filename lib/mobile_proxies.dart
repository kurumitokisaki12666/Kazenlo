import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'design/glass.dart';

import 'app_model.dart';
import 'clash_api.dart';
import 'main.dart' show Destination;
import 'theme.dart';

/// FlClash-inspired collapsible accordion proxy-group drawer list:
/// - 40x40 crisp group icon (loads YAML `icon:` URL with graceful local fallback)
/// - Full color Emoji flags (via Noto Color Emoji fallback)
/// - Group type label (Selector / Fallback / URLTest / LoadBalance) + rotating ▶ arrow
/// - Smooth expandable 2-column node grid with live latency badges & instant selection
class MobileProxiesPage extends StatefulWidget {
  const MobileProxiesPage(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<MobileProxiesPage> createState() => _MobileProxiesPageState();
}

enum _ProxySortMode { original, delay, health }

class _MobileProxiesPageState extends State<MobileProxiesPage> {
  final Set<String> _expanded = {};
  var _searching = false;
  var _search = '';
  var _sortMode = _ProxySortMode.original;
  late final TextEditingController _searchCtrl;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleGroup(String name) {
    setState(() {
      if (_expanded.contains(name)) {
        _expanded.remove(name);
      } else {
        _expanded.add(name);
      }
    });
  }

  static String _prettyType(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'selector':
      case 'select':
        return 'Selector';
      case 'urltest':
      case 'url-test':
        return 'URLTest';
      case 'fallback':
        return 'Fallback';
      case 'loadbalance':
      case 'load-balance':
        return 'Balance';
      default:
        return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final groups = model.proxyGroups;
    final q = _search.trim().toLowerCase();

    final visibleGroups = q.isEmpty
        ? groups
        : groups.where((g) {
            if (g.name.toLowerCase().contains(q)) return true;
            if ((g.now ?? '').toLowerCase().contains(q)) return true;
            return g.all.any((m) => m.toLowerCase().contains(q));
          }).toList();

    return CustomScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        // Clean FlClash-style header row: 代理 + circular glass search & menu buttons
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '代理',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (groups.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          gradient: GlassTokens.frost(colors.isDark),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: GlassTokens.edge(colors.isDark)),
                        ),
                        child: Text(
                          '${groups.length} 组',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: colors.muted,
                          ),
                        ),
                      ),
                    const Spacer(),
                    if (groups.isNotEmpty && model.running) ...[
                      _CircleActionBtn(
                        icon: model.testingDelays
                            ? Icons.stop_rounded
                            : Icons.bolt_rounded,
                        tooltip: model.testingDelays ? '停止测速' : '一键测速',
                        accent: model.testingDelays,
                        onTap: () {
                          if (model.testingDelays) {
                            model.cancelDelayTests();
                          } else {
                            final targetGroup = _expanded.isNotEmpty
                                ? _expanded.first
                                : groups.first.name;
                            unawaited(model.testGroupDelays(targetGroup));
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    _CircleActionBtn(
                      icon: _searching ? Icons.close_rounded : Icons.search_rounded,
                      tooltip: '搜索策略组或节点',
                      onTap: () => setState(() {
                        _searching = !_searching;
                        if (!_searching) {
                          _search = '';
                          _searchCtrl.clear();
                        }
                      }),
                    ),
                    const SizedBox(width: 8),
                    PopupMenuButton<String>(
                      onSelected: (cmd) {
                        if (cmd == 'sort_original') {
                          setState(() => _sortMode = _ProxySortMode.original);
                        } else if (cmd == 'sort_delay') {
                          setState(() => _sortMode = _ProxySortMode.delay);
                        } else if (cmd == 'sort_health') {
                          if (!model.showHealthScore) {
                            unawaited(model.setShowHealthScore(true));
                          }
                          setState(() => _sortMode = _ProxySortMode.health);
                        } else if (cmd == 'expand_all') {
                          setState(() {
                            _expanded.addAll(groups.map((g) => g.name));
                          });
                        } else if (cmd == 'collapse_all') {
                          setState(_expanded.clear);
                        } else if (cmd == 'test_all' && groups.isNotEmpty) {
                          unawaited(model.testGroupDelays(groups.first.name));
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'sort_original',
                          child: Text(
                            _sortMode == _ProxySortMode.original
                                ? '✓ 默认顺序'
                                : '默认顺序',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'sort_delay',
                          child: Text(
                            _sortMode == _ProxySortMode.delay
                                ? '✓ 按延迟排序'
                                : '按延迟排序',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'sort_health',
                          child: Text(
                            _sortMode == _ProxySortMode.health
                                ? '✓ 按健康度排序（近 10 次，显示 5 次）'
                                : '按健康度排序（近 10 次，显示 5 次）',
                          ),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: 'expand_all',
                          child: Text('展开全部策略组'),
                        ),
                        const PopupMenuItem(
                          value: 'collapse_all',
                          child: Text('收起全部策略组'),
                        ),
                        if (groups.isNotEmpty)
                          const PopupMenuItem(
                            value: 'test_all',
                            child: Text('测试主策略组延迟'),
                          ),
                      ],
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: GlassTokens.frost(colors.isDark),
                          border: Border.all(color: GlassTokens.edge(colors.isDark)),
                        ),
                        child: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: colors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (model.testingDelays && model.proxyMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.accent.withValues(
                        alpha: colors.isDark ? 0.16 : 0.10,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: colors.accent.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            model.proxyMessage!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.accent,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: model.cancelDelayTests,
                          child: Text(
                            '停止',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: colors.bad,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_searching) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: '搜索策略组或节点名…',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                ],
              ],
            ),
          ),
        ),

        if (!model.running)
          SliverToBoxAdapter(
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('内核尚未运行', style: theme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      '请先启动常驻内核或在「配置」页导入订阅。',
                      style: theme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        FilledButton(
                          onPressed: model.busy
                              ? null
                              : () => unawaited(model.restartResidentCore()),
                          child: const Text('启动常驻内核'),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () => widget.visit(Destination.config),
                          child: const Text('前往配置'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (visibleGroups.isEmpty)
          SliverToBoxAdapter(
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  groups.isEmpty
                      ? '当前配置没有策略组，请先在「配置」页导入订阅。'
                      : '未找到匹配的策略组或节点。',
                  textAlign: TextAlign.center,
                  style: theme.bodySmall,
                ),
              ),
            ),
          )
        else
          SliverList.separated(
            itemCount: visibleGroups.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final group = visibleGroups[index];
              final isOpen = _expanded.contains(group.name) || q.isNotEmpty;
              return _ProxyGroupDrawerCard(
                model: model,
                group: group,
                expanded: isOpen,
                searchQuery: q,
                sortMode: _sortMode,
                typeLabel:
                    model.smartTakeover &&
                        _prettyType(group.type) == 'URLTest'
                    ? 'Smart'
                    : _prettyType(group.type),
                onToggle: () => _toggleGroup(group.name),
              );
            },
          ),

        SliverPadding(
          padding: EdgeInsets.only(bottom: bottomInset + 108),
        ),
      ],
    );
  }
}

class _ProxyGroupDrawerCard extends StatelessWidget {
  const _ProxyGroupDrawerCard({
    required this.model,
    required this.group,
    required this.expanded,
    required this.searchQuery,
    required this.sortMode,
    required this.typeLabel,
    required this.onToggle,
  });

  final AppModel model;
  final ProxyNodeInfo group;
  final bool expanded;
  final String searchQuery;
  final _ProxySortMode sortMode;
  final String typeLabel;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final selectedName = group.now ?? (group.all.isNotEmpty ? group.all.first : '—');
    final members = group.all
        .where(
          (m) => searchQuery.isEmpty ||
              m.toLowerCase().contains(searchQuery) ||
              group.name.toLowerCase().contains(searchQuery),
        )
        .toList();
    if (sortMode == _ProxySortMode.delay) {
      members.sort((a, b) {
        final da = model.liveDelays[a] ?? model.proxies[a]?.delayMs;
        final db = model.liveDelays[b] ?? model.proxies[b]?.delayMs;
        final va = (da == null || da <= 0) ? 999999 : da;
        final vb = (db == null || db <= 0) ? 999999 : db;
        return va.compareTo(vb);
      });
    } else if (sortMode == _ProxySortMode.health) {
      members.sort((a, b) {
        final ha = model.proxies[a]?.health ?? -1;
        final hb = model.proxies[b]?.health ?? -1;
        if (ha != hb) return hb.compareTo(ha); // highest health first
        final da = model.liveDelays[a] ?? model.proxies[a]?.delayMs;
        final db = model.liveDelays[b] ?? model.proxies[b]?.delayMs;
        final va = (da == null || da <= 0) ? 999999 : da;
        final vb = (db == null || db <= 0) ? 999999 : db;
        return va.compareTo(vb);
      });
    }

    final selectedDelay =
        model.liveDelays[selectedName] ?? model.proxies[selectedName]?.delayMs;
    final selectedTesting = model.testingNodes.contains(selectedName);
    final groupTesting =
        model.testingDelays && model.testingGroupName == group.name;

    Color delayTint(int? ms) {
      if (ms == null) return colors.subtle;
      if (ms <= 0) return colors.bad;
      if (ms < 250) return colors.good;
      if (ms < 600) return colors.warn;
      return colors.bad;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: GlassTokens.frost(colors.isDark),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: expanded
              ? colors.accent.withValues(alpha: 0.32)
              : colors.line,
        ),
        boxShadow: colors.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x0a0f172a),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drawer pill header matching FlClash screenshot
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  _GroupAvatar(name: group.name, iconUrl: group.icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          selectedName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        typeLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: colors.muted,
                        ),
                      ),
                      if (selectedTesting) ...[
                        const SizedBox(height: 3),
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.7,
                            color: colors.accent,
                          ),
                        ),
                      ] else if (selectedDelay != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          selectedDelay <= 0 ? '超时' : '${selectedDelay}ms',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: delayTint(selectedDelay),
                            fontFeatures: Desk.tabular,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (groupTesting) {
                        model.cancelDelayTests();
                      } else {
                        unawaited(model.testGroupDelays(group.name));
                      }
                    },
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: groupTesting
                            ? colors.accent.withValues(alpha: 0.18)
                            : colors.panelSubtle,
                      ),
                      alignment: Alignment.center,
                      child: groupTesting
                          ? SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: colors.accent,
                              ),
                            )
                          : Icon(
                              Icons.bolt_rounded,
                              size: 15,
                              color: colors.accent,
                            ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.panelSubtle,
                    ),
                    child: AnimatedRotation(
                      turns: expanded ? 0.25 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 16,
                        color: colors.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Collapsible drawer body
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            sizeCurve: Curves.easeOutCubic,
            crossFadeState:
                expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(height: 12, color: colors.line),
                  Row(
                    children: [
                      Text(
                        '${members.length} 个节点',
                        style: TextStyle(fontSize: 11.5, color: colors.subtle),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: model.testingDelays
                            ? model.cancelDelayTests
                            : () => unawaited(model.testGroupDelays(group.name)),
                        icon: Icon(
                          model.testingDelays
                              ? Icons.stop_rounded
                              : Icons.bolt_rounded,
                          size: 14,
                        ),
                        label: Text(
                          model.testingDelays ? '停止测速' : '一键测速',
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '此策略组暂无可用节点（若使用规则模板，请在配置中填入你的订阅链接）。',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: colors.subtle),
                      ),
                    )
                  else
                    LayoutBuilder(
                      builder: (context, box) {
                        final cols = box.maxWidth >= 520 ? 3 : 2;
                        final spacing = 8.0;
                        final itemW =
                            (box.maxWidth - spacing * (cols - 1)) / cols;
                        return Wrap(
                          spacing: spacing,
                          runSpacing: spacing,
                          children: [
                            for (final member in members)
                              SizedBox(
                                width: itemW,
                                child: _NodePill(
                                  name: member,
                                  protocol: model.proxies[member]?.type ?? '',
                                  selected: member == selectedName,
                                  testing: model.testingNodes.contains(member),
                                  delayMs: model.liveDelays[member] ??
                                      model.proxies[member]?.delayMs,
                                  showHealth: model.showHealthScore,
                                  healthScore: model.proxies[member]?.health,
                                  history: model.proxies[member]?.delayHistory ??
                                      const [],
                                  onTap: () => unawaited(
                                    model.selectProxy(group.name, member),
                                  ),
                                  onTestDelay: () =>
                                      unawaited(model.testDelay(member)),
                                ),
                              ),
                          ],
                        );
                      },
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

class _NodePill extends StatelessWidget {
  const _NodePill({
    required this.name,
    required this.protocol,
    required this.selected,
    required this.testing,
    required this.delayMs,
    required this.showHealth,
    required this.healthScore,
    required this.history,
    required this.onTap,
    required this.onTestDelay,
  });

  final String name;
  final String protocol;
  final bool selected;
  final bool testing;
  final int? delayMs;
  final bool showHealth;
  final int? healthScore;
  final List<int> history;
  final VoidCallback onTap;
  final VoidCallback onTestDelay;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final delayText = delayMs == null
        ? '测速'
        : delayMs! <= 0
        ? '超时'
        : '${delayMs}ms';
    final delayColor = delayMs == null
        ? colors.subtle
        : delayMs! <= 0
        ? colors.bad
        : delayMs! < 250
        ? colors.good
        : delayMs! < 600
        ? colors.warn
        : colors.bad;
    final healthColor = healthScore == null
        ? colors.subtle
        : healthScore! >= 80
        ? colors.good
        : healthScore! >= 55
        ? colors.warn
        : colors.bad;
    final recentDots = history.length > 5
        ? history.sublist(history.length - 5)
        : history;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: colors.isDark ? 0.20 : 0.12)
              : colors.panelSubtle,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colors.accent : colors.line,
            width: selected ? 1.3 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? colors.accent : colors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    protocol.isEmpty ? 'Node' : protocol,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: colors.subtle),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: testing ? null : onTestDelay,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6, top: 1, bottom: 1),
                    child: testing
                        ? SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.7,
                              color: colors.accent,
                            ),
                          )
                        : Text(
                            delayText,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: delayColor,
                              fontFeatures: Desk.tabular,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            if (showHealth && healthScore != null) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  Text(
                    '健康 $healthScore',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: healthColor,
                      fontFeatures: Desk.tabular,
                    ),
                  ),
                  const Spacer(),
                  for (final sample in recentDots)
                    Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.only(left: 2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: sample <= 0
                            ? colors.bad
                            : sample < 250
                            ? colors.good
                            : sample < 600
                            ? colors.warn
                            : colors.bad,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GroupAvatar extends StatelessWidget {
  const _GroupAvatar({required this.name, this.iconUrl});
  final String name;
  final String? iconUrl;

  Widget _fallback(Desk colors) {
    final lower = name.toLowerCase();
    IconData icon = Icons.public_rounded;
    Color tint = colors.accent;
    if (lower.contains('bili')) {
      icon = Icons.live_tv_rounded;
      tint = const Color(0xff00a1d6);
    } else if (lower.contains('game') || lower.contains('游戏')) {
      icon = Icons.sports_esports_rounded;
      tint = const Color(0xff8b5cf6);
    } else if (lower.contains('microsoft') || lower.contains('微软')) {
      icon = Icons.window_rounded;
      tint = const Color(0xff00a4ef);
    } else if (lower.contains('apple') || lower.contains('苹果')) {
      icon = Icons.phone_iphone_rounded;
      tint = colors.inkSecondary;
    } else if (lower.contains('telegram') || lower.contains('电报')) {
      icon = Icons.send_rounded;
      tint = const Color(0xff26a5e4);
    } else if (lower.contains('youtube') || lower.contains('油管')) {
      icon = Icons.play_circle_filled_rounded;
      tint = const Color(0xffff0000);
    } else if (lower.contains('netflix') || lower.contains('奈飞')) {
      icon = Icons.movie_rounded;
      tint = const Color(0xffe50914);
    } else if (lower.contains('spotify') || lower.contains('音乐')) {
      icon = Icons.music_note_rounded;
      tint = const Color(0xff1db954);
    } else if (lower.contains('ai') || lower.contains('openai') || lower.contains('gpt')) {
      icon = Icons.auto_awesome_rounded;
      tint = const Color(0xff10a37f);
    } else if (lower.contains('media') || lower.contains('流媒体')) {
      icon = Icons.play_arrow_rounded;
      tint = const Color(0xff22c55e);
    } else if (lower.contains('香港') || lower.contains('hk')) {
      return _emojiCircle('🇭🇰', const Color(0xffde2910));
    } else if (lower.contains('美国') || lower.contains('us')) {
      return _emojiCircle('🇺🇸', const Color(0xff2563eb));
    } else if (lower.contains('日本') || lower.contains('jp')) {
      return _emojiCircle('🇯🇵', const Color(0xffef4444));
    } else if (lower.contains('韩国') || lower.contains('kr')) {
      return _emojiCircle('🇰🇷', const Color(0xff3b82f6));
    } else if (lower.contains('新加坡') || lower.contains('sg')) {
      return _emojiCircle('🇸🇬', const Color(0xffef4444));
    } else if (lower.contains('台湾') || lower.contains('tw')) {
      return _emojiCircle('🇹🇼', const Color(0xff2563eb));
    } else if (lower.contains('全部') || lower.contains('all') || lower.contains('global')) {
      return _emojiCircle('🌍', const Color(0xff0ea5e9));
    }

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(icon, size: 22, color: tint),
    );
  }

  Widget _emojiCircle(String emoji, Color tint) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(emoji, style: const TextStyle(fontSize: 22, height: 1.1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final url = iconUrl?.trim();
    if (url == null || url.isEmpty || !url.startsWith('http')) {
      return _fallback(colors);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Image.network(
        url,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        errorBuilder: (_, _, _) => _fallback(colors),
      ),
    );
  }
}

class _CircleActionBtn extends StatelessWidget {
  const _CircleActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.accent = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: accent
            ? colors.accent.withValues(alpha: colors.isDark ? 0.22 : 0.14)
            : colors.panelSolid,
        shape: CircleBorder(
          side: BorderSide(color: accent ? colors.accent : colors.line),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 19,
              color: accent ? colors.accent : colors.ink,
            ),
          ),
        ),
      ),
    );
  }
}
