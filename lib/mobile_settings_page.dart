import 'editor_draft.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'android_bridge.dart';
import 'app_model.dart';
import 'design/glass.dart';
import 'theme.dart';

/// Clean, organized iOS/FlClash-style Grouped Settings for Android:
/// 1. 智能与内核 (Bettbox Smart Takeover, Node Health Score, Auto-start, Allow LAN)
/// 2. Android VPN 网络 (Per-app bypass/whitelist, MTU, Bypass LAN, IPv6, Hide Recents)
/// 3. 外观与测速 (Theme, Liquid Glass, Delay Test URL)
/// 4. 软件更新与数据 (In-App APK Updater, Privacy Mask, Global Override, Backup/Diagnostics)
class MobileSettingsPage extends StatefulWidget {
  const MobileSettingsPage(this.model, {super.key});
  final AppModel model;

  @override
  State<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends State<MobileSettingsPage> {
  AppModel get model => widget.model;

  Future<void> _openBypassAppsPicker() async {
    var includeSystem = false;
    var apps = await AndroidBridge.getInstalledApps(includeSystem: false);
    if (!mounted) return;
    final selected = model.bypassApps.toSet();
    var mode = model.bypassAppMode;
    var query = '';
    var loadingApps = false;
    final selection = TextEditingController(
      text: (selected.toList()..sort()).join('\n'),
    );
    final policy = TextEditingController(text: mode);
    final draft = await EditorDraft.open(context, 'apps', [selection, policy]);
    if (!mounted) return;
    mode = policy.text;
    selected
      ..clear()
      ..addAll(selection.text.split('\n').where((v) => v.isNotEmpty));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? apps
              : apps
                    .where(
                      (a) =>
                          (a['name']?.toString() ?? '').toLowerCase().contains(
                            q,
                          ) ||
                          (a['packageName']?.toString() ?? '')
                              .toLowerCase()
                              .contains(q),
                    )
                    .toList();
          return AlertDialog(
            title: const Text('分应用 VPN 路由'),
            content: SizedBox(
              width: 340,
              height: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'exclude', label: Text('绕过模式（直连）')),
                      ButtonSegment(value: 'include', label: Text('白名单（仅代理）')),
                    ],
                    selected: {mode},
                    onSelectionChanged: (s) =>
                        setDialogState(() => policy.text = mode = s.first),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(
                      hintText: '搜索应用名或包名…',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                    onChanged: (v) => setDialogState(() => query = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示系统应用', style: TextStyle(fontSize: 13)),
                    value: includeSystem,
                    onChanged: loadingApps
                        ? null
                        : (v) async {
                            setDialogState(() {
                              includeSystem = v;
                              loadingApps = true;
                            });
                            final next = await AndroidBridge.getInstalledApps(
                              includeSystem: v,
                            );
                            if (ctx.mounted) {
                              setDialogState(() {
                                apps = next;
                                loadingApps = false;
                              });
                            }
                          },
                  ),
                  Expanded(
                    child: loadingApps
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final item = filtered[idx];
                              final pkg = item['packageName'] as String;
                              final name = item['name'] as String;
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: selected.contains(pkg),
                                title: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  pkg,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onChanged: (checked) => setDialogState(() {
                                  if (checked == true) {
                                    selected.add(pkg);
                                  } else {
                                    selected.remove(pkg);
                                  }
                                  selection.text = (selected.toList()..sort())
                                      .join('\n');
                                }),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('保存 (${selected.length})'),
              ),
            ],
          );
        },
      ),
    );
    draft.close(discard: confirmed == false);
    if (confirmed == true) {
      if (await model.setBypassApps(selected.toList(), mode: mode)) {
        await draft.clear();
      }
    }
  }

  Future<void> _editDelayUrl() async {
    final ctrl = TextEditingController(text: model.delayTestUrl);
    final draft = await EditorDraft.open(context, 'delay', [ctrl]);
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('测速地址（Delay Test URL）'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: Desk.mono.copyWith(fontSize: 12.5),
          decoration: const InputDecoration(
            hintText: 'http://www.gstatic.com/generate_204',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    draft.close(discard: saved == false);
    final url = ctrl.text.trim();
    ctrl.dispose();
    if (saved == true && url.isNotEmpty) {
      if (await model.setDelayTestUrl(url)) await draft.clear();
    }
  }

  Future<void> _editGlobalOverride() async {
    final ctrl = TextEditingController(text: model.globalOverrideYaml);
    final draft = await EditorDraft.open(context, 'override', [ctrl]);
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('全局 YAML 覆写'),
        content: SizedBox(
          width: 340,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            style: Desk.mono.copyWith(fontSize: 12),
            decoration: const InputDecoration(
              hintText: '如追加全局规则或覆写 dns/tun 字段…',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存并应用'),
          ),
        ],
      ),
    );
    draft.close(discard: saved == false);
    final text = ctrl.text;
    ctrl.dispose();
    if (saved == true) {
      final okToClear = await model.setGlobalOverrideYaml(text);
      if (okToClear && model.applyFailure == null) await draft.clear();
    }
  }

  Future<void> _exportBackup() => model.exportBackup();

  Future<void> _exportDiagnostics() => model.exportSanitizedDiagnostics();

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final notice = model.settingsMessage;
    final rel = model.appUpdate;

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: bottomInset + 108),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '设置',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: colors.ink,
              letterSpacing: -0.4,
            ),
          ),
        ),
        if (notice != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              gradient: GlassTokens.frost(colors.isDark),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: GlassTokens.edge(colors.isDark)),
            ),
            child: Text(
              notice,
              style: TextStyle(fontSize: 12.5, color: colors.inkSecondary),
            ),
          ),
        ],

        // 1. Smart & Core (Bettbox parity)
        const _SectionLabel('智能策略与内核'),
        _GroupedCard(
          children: [
            _SwitchRow(
              icon: Icons.auto_awesome_rounded,
              title: 'Smart 智能接管模式',
              subtitle: '对标 Bettbox：稳定与可用率优先，节点稳定时不频繁切换',
              value: model.smartTakeover,
              onChanged: (v) => unawaited(model.setSmartTakeover(v)),
            ),
            _SwitchRow(
              icon: Icons.favorite_outline_rounded,
              title: '节点历史健康度评分',
              subtitle: '基于近 10 次测速记录评估稳定度，支持在代理页按健康度排序',
              value: model.showHealthScore,
              onChanged: (v) => unawaited(model.setShowHealthScore(v)),
            ),
            _SwitchRow(
              icon: Icons.rocket_launch_outlined,
              title: '打开自动启动常驻内核',
              subtitle: '启动软件后后台常驻 AvenRoute，关闭时同步释放内核',
              value: model.autoStartCore,
              onChanged: (v) => unawaited(model.setAutoStartCore(v)),
            ),
            _SwitchRow(
              icon: Icons.wifi_tethering_rounded,
              title: '允许局域网设备接入',
              subtitle: '代理端口监听 0.0.0.0，控制 API 仍仅限本机回环',
              value: model.allowLan,
              onChanged: (v) => unawaited(model.setAllowLan(v)),
            ),
          ],
        ),

        // 2. Android VPN Network
        const _SectionLabel('Android VPN 网络'),
        _GroupedCard(
          children: [
            _ActionRow(
              icon: Icons.apps_rounded,
              title: '分应用 VPN 路由',
              trailingText: model.bypassApps.isEmpty
                  ? '全部代理'
                  : (model.bypassAppMode == 'include'
                        ? '仅代理 ${model.bypassApps.length} 个'
                        : '绕过 ${model.bypassApps.length} 个'),
              onTap: _openBypassAppsPicker,
            ),
            _ChoiceRow(
              icon: Icons.straighten_rounded,
              title: '虚拟网卡 MTU',
              options: const [('1400', 1400), ('1500', 1500), ('9000', 9000)],
              current: model.vpnMtu,
              onSelected: (v) => unawaited(model.setVpnNetworkOptions(mtu: v)),
            ),
            _SwitchRow(
              icon: Icons.lan_outlined,
              title: '绕过局域网与私有网段',
              subtitle: '内网地址直连，避免局域网设备不可达',
              value: model.vpnBypassLan,
              onChanged: (v) =>
                  unawaited(model.setVpnNetworkOptions(bypassLan: v)),
            ),
            _SwitchRow(
              icon: Icons.public_rounded,
              title: '启用 IPv6 路由',
              subtitle: '同时接管 IPv6 流量（部分网络关闭更稳）',
              value: model.vpnIpv6,
              onChanged: (v) => unawaited(model.setVpnNetworkOptions(ipv6: v)),
            ),
            _SwitchRow(
              icon: Icons.visibility_off_outlined,
              title: '最近任务隐藏卡片',
              subtitle: '防止一键清理后台误杀内核进程',
              value: model.excludeFromRecents,
              onChanged: (v) => unawaited(model.setExcludeFromRecents(v)),
            ),
          ],
        ),

        // 3. Appearance & Speedtest
        const _SectionLabel('外观与测速'),
        _GroupedCard(
          children: [
            _ChoiceRow<ThemeMode>(
              icon: Icons.palette_outlined,
              title: '外观主题',
              options: const [
                ('跟随系统', ThemeMode.system),
                ('浅色', ThemeMode.light),
                ('深色', ThemeMode.dark),
              ],
              current: model.theme,
              onSelected: (m) => unawaited(model.setTheme(m)),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('液态玻璃 · 渲染质量'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final mode in GlassMode.values)
                        ChoiceChip(
                          label: Text(mode.label),
                          showCheckmark: false,
                          selected: model.glassMode == mode,
                          onSelected: (_) =>
                              unawaited(model.setGlassMode(mode)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            _ActionRow(
              icon: Icons.speed_rounded,
              title: '延迟测速地址',
              trailingText: Uri.tryParse(model.delayTestUrl)?.host ?? '自定义',
              onTap: _editDelayUrl,
            ),
          ],
        ),

        // 4. App Update, Privacy & Data
        const _SectionLabel('软件更新与数据'),
        _GroupedCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.system_update_rounded,
                        size: 20,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '软件更新',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: colors.ink,
                              ),
                            ),
                            Text(
                              model.appUpdateStatus ??
                                  '当前版本 v${AppModel.appVersion}（Android arm64）',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: rel != null
                                    ? colors.accent
                                    : colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed:
                            model.checkingAppUpdate ||
                                model.downloadingAppUpdate
                            ? null
                            : () => unawaited(model.checkAppUpdate()),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(model.checkingAppUpdate ? '检查中' : '检查更新'),
                      ),
                    ],
                  ),
                  if (model.downloadingAppUpdate) ...[
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: model.appUpdateProgress > 0
                            ? model.appUpdateProgress
                            : null,
                        minHeight: 5,
                      ),
                    ),
                  ],
                  if (rel != null) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: model.downloadingAppUpdate
                          ? null
                          : () =>
                                unawaited(model.downloadAndInstallAppUpdate()),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: Text(
                        model.downloadingAppUpdate
                            ? '下载中 ${(model.appUpdateProgress * 100).toStringAsFixed(0)}%'
                            : '下载并安装 v${rel.version} APK',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            _SwitchRow(
              icon: Icons.shield_outlined,
              title: '隐私打码模式',
              subtitle: '隐藏界面中的订阅域名与公网 IP，适合截图',
              value: model.privacyMode,
              onChanged: (v) => unawaited(model.setPrivacyMode(v)),
            ),
            _ActionRow(
              icon: Icons.tune_rounded,
              title: '全局 YAML 覆写',
              trailingText: model.globalOverrideYaml.trim().isEmpty
                  ? '未设置'
                  : '已启用',
              onTap: _editGlobalOverride,
            ),
            _ActionRow(
              icon: Icons.backup_outlined,
              title: '导出配置备份',
              trailingText: 'JSON',
              onTap: _exportBackup,
            ),
            _ActionRow(
              icon: Icons.bug_report_outlined,
              title: '导出安全排障报告',
              trailingText: '脱敏',
              onTap: _exportDiagnostics,
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: colors.muted,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _GroupedCard extends StatelessWidget {
  const _GroupedCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Container(
      decoration: BoxDecoration(
        gradient: GlassTokens.frost(colors.isDark),
        borderRadius: BorderRadius.circular(GlassTokens.groupRadius),
        border: Border.all(color: GlassTokens.edge(colors.isDark)),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 46, color: colors.line),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colors.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: colors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.title,
    required this.trailingText,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String trailingText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
            ),
            Text(
              trailingText,
              style: TextStyle(fontSize: 12.5, color: colors.muted),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.subtle),
          ],
        ),
      ),
    );
  }
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.icon,
    required this.title,
    required this.options,
    required this.current,
    required this.onSelected,
  });

  final IconData icon;
  final String title;
  final List<(String, T)> options;
  final T current;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colors.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final (label, val) in options)
                GestureDetector(
                  onTap: () => onSelected(val),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: current == val
                          ? colors.accent.withValues(
                              alpha: colors.isDark ? 0.22 : 0.14,
                            )
                          : colors.panelSubtle,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: current == val ? colors.accent : colors.line,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: current == val
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: current == val ? colors.accent : colors.muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
