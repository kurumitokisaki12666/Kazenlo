import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'android_bridge.dart';
import 'app_model.dart';
import 'mobile_settings_page.dart';
import 'design/glass.dart';
import 'theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage(this.model, {super.key});
  final AppModel model;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _bypassCtrl;
  late final TextEditingController _overrideCtrl;
  String? _copyHint;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _bypassCtrl = TextEditingController(
      text: model.customBypass.isEmpty
          ? AppModel.defaultBypass
          : model.customBypass,
    );
    _overrideCtrl = TextEditingController(text: model.globalOverrideYaml);
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final desiredBypass = model.customBypass.isEmpty
        ? AppModel.defaultBypass
        : model.customBypass;
    if (_bypassCtrl.text != desiredBypass &&
        _bypassCtrl.text.trim().isEmpty) {
      _bypassCtrl.text = desiredBypass;
    }
  }

  @override
  void dispose() {
    _bypassCtrl.dispose();
    _overrideCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyTerminalCommand(String shell) async {
    final addr = model.core.systemProxyAddress ?? '127.0.0.1:7890';
    final cmd = switch (shell) {
      'pwsh' =>
        '\$env:HTTP_PROXY="http://$addr"; \$env:HTTPS_PROXY="http://$addr"; \$env:ALL_PROXY="socks5://$addr"',
      'cmd' =>
        'set HTTP_PROXY=http://$addr && set HTTPS_PROXY=http://$addr && set ALL_PROXY=socks5://$addr',
      _ =>
        'export http_proxy=http://$addr https_proxy=http://$addr all_proxy=socks5://$addr',
    };
    await Clipboard.setData(ClipboardData(text: cmd));
    if (mounted) {
      setState(() => _copyHint = '已复制 $shell 代理环境变量命令（$addr）。');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) {
      return MobileSettingsPage(model);
    }
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final notice = _copyHint ?? model.settingsMessage;
    final isErr =
        notice != null && (notice.contains('失败') || notice.contains('无法'));

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: bottomInset + 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) ...[
            Panel(
              fillColor: colors.panelSolid,
              borderColor: isErr
                  ? colors.bad.withValues(alpha: 0.28)
                  : colors.good.withValues(alpha: 0.28),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      isErr
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 16,
                      color: isErr ? colors.bad : colors.good,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        notice,
                        style: theme.bodySmall?.copyWith(
                          color: isErr ? colors.bad : colors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Row 1: System & Takeover + (Android: Appearance & Core) + Privacy / Backup / Diagnostics
          LayoutBuilder(
            builder: (context, constraints) {
              final sysCard = _buildSystemCard(colors, theme);
              final mobileCard = Platform.isAndroid
                  ? _buildAndroidAdvancedCard(colors, theme)
                  : null;
              final privCard = _buildPrivacyBackupCard(colors, theme);
              if (constraints.maxWidth >= 740) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: sysCard),
                    const SizedBox(width: 16),
                    Expanded(child: privCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sysCard,
                  if (mobileCard != null) ...[
                    const SizedBox(height: 14),
                    mobileCard,
                  ],
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 14),
                    _buildAppUpdateCard(colors, theme),
                  ],
                  const SizedBox(height: 14),
                  privCard,
                ],
              );
            },
          ),

          const SizedBox(height: 16),

          // Row 2: Bypass List (desktop only) + Global Declarative YAML Override
          LayoutBuilder(
            builder: (context, constraints) {
              final overrideCard = _buildOverrideCard(colors, theme);
              if (Platform.isAndroid) {
                return overrideCard;
              }
              final bypassCard = _buildBypassCard(colors, theme);
              if (constraints.maxWidth >= 740) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: bypassCard),
                    const SizedBox(width: 16),
                    Expanded(flex: 7, child: overrideCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  bypassCard,
                  const SizedBox(height: 14),
                  overrideCard,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openBypassAppsPicker(BuildContext context) async {
    var includeSystem = false;
    var apps = await AndroidBridge.getInstalledApps(includeSystem: false);
    if (!context.mounted) return;
    final selected = model.bypassApps.toSet();
    var mode = model.bypassAppMode;
    var query = '';
    var loadingApps = false;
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
                          (a['name']?.toString() ?? '').toLowerCase().contains(q) ||
                          (a['packageName']?.toString() ?? '').toLowerCase().contains(q),
                    )
                    .toList();
          return AlertDialog(
            title: const Text('分应用代理（游戏直连 / 白名单）'),
            content: SizedBox(
              width: 360,
              height: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('排除所选（黑名单）'),
                        selected: mode != 'include',
                        onSelected: (_) => setDialogState(() => mode = 'exclude'),
                      ),
                      ChoiceChip(
                        label: const Text('仅代理所选（白名单）'),
                        selected: mode == 'include',
                        onSelected: (_) => setDialogState(() => mode = 'include'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(
                      hintText: '搜索应用名或包名（如 王者荣耀、原神）',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                    onChanged: (v) => setDialogState(() => query = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示系统应用', style: TextStyle(fontSize: 12.5)),
                    value: includeSystem,
                    onChanged: (v) async {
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
                        ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                        : filtered.isEmpty
                        ? const Center(child: Text('未找到匹配的应用'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final app = filtered[idx];
                              final pkg = app['packageName']?.toString() ?? '';
                              final name = app['name']?.toString() ?? pkg;
                              final checked = selected.contains(pkg);
                              return CheckboxListTile(
                                dense: true,
                                value: checked,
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
                                onChanged: (v) => setDialogState(() {
                                  if (v == true) {
                                    selected.add(pkg);
                                  } else {
                                    selected.remove(pkg);
                                  }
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
                onPressed: () => setDialogState(selected.clear),
                child: const Text('清空'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('保存（${selected.length}）'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed == true) {
      await model.setBypassApps(selected.toList()..sort(), mode: mode);
    }
  }

  Widget _buildAndroidAdvancedCard(Desk colors, TextTheme theme) {
    const testPresets = [
      ('Google', 'http://www.gstatic.com/generate_204'),
      ('Cloudflare', 'http://cp.cloudflare.com/generate_204'),
      ('GitHub', 'https://github.com/favicon.ico'),
    ];
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('内核、后台与外观', style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '控制后台防误杀、液态玻璃特效、主题模式与节点测速行为。',
              style: theme.bodySmall,
            ),
            const Divider(height: 24),
            _SettingToggleRow(
              title: '隐藏后台任务卡片（后台运行）',
              subtitle: '从 Android 最近任务中隐藏 Kazenlo，防止一键清理或误划杀死常驻内核',
              value: model.excludeFromRecents,
              enabled: true,
              onChanged: (v) => unawaited(model.setExcludeFromRecents(v)),
            ),
            const SizedBox(height: 12),
            _SettingToggleRow(
              title: '启动时自动运行常驻内核',
              subtitle: '打开 App 自动拉起常驻 AvenRoute，开启 VPN 时零重启热挂载',
              value: model.autoStartCore,
              enabled: true,
              onChanged: (v) => unawaited(model.setAutoStartCore(v)),
            ),
            const SizedBox(height: 12),
            const Text('液态玻璃 · 渲染质量'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final mode in GlassMode.values)
                ChoiceChip(label:Text(mode.label),showCheckmark:false,
                  selected:model.glassMode==mode,
                  onSelected: (_) => unawaited(model.setGlassMode(mode))),
            ]),
            const Divider(height: 24),
            Text(
              '外观主题',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('深色'),
                  selected: model.theme == ThemeMode.dark,
                  onSelected: (_) => unawaited(model.setTheme(ThemeMode.dark)),
                ),
                ChoiceChip(
                  label: const Text('浅色'),
                  selected: model.theme == ThemeMode.light,
                  onSelected: (_) => unawaited(model.setTheme(ThemeMode.light)),
                ),
                ChoiceChip(
                  label: const Text('跟随系统'),
                  selected: model.theme == ThemeMode.system,
                  onSelected: (_) => unawaited(model.setTheme(ThemeMode.system)),
                ),
              ],
            ),
            const Divider(height: 24),
            Text(
              '节点测速地址',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              model.delayTestUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Desk.mono.copyWith(fontSize: 11, color: colors.subtle),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, url) in testPresets)
                  ChoiceChip(
                    label: Text(label),
                    selected: model.delayTestUrl == url,
                    onSelected: (_) => unawaited(model.setDelayTestUrl(url)),
                  ),
              ],
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.restartResidentCore()),
                  icon: const Icon(Icons.restart_alt_rounded, size: 15),
                  label: const Text('重启常驻内核'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppUpdateCard(Desk colors, TextTheme theme) {
    final rel = model.appUpdate;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('软件更新', style: theme.titleMedium),
                      const SizedBox(height: 3),
                      Text(
                        '当前版本 Kazenlo v${AppModel.appVersion}（Android arm64）',
                        style: theme.bodySmall,
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed:
                      model.checkingAppUpdate || model.downloadingAppUpdate
                      ? null
                      : () => unawaited(model.checkAppUpdate()),
                  icon: model.checkingAppUpdate
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.system_update_rounded, size: 16),
                  label: Text(model.checkingAppUpdate ? '检查中…' : '检查更新'),
                ),
              ],
            ),
            if (model.appUpdateStatus != null) ...[
              const SizedBox(height: 10),
              Text(
                model.appUpdateStatus!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: rel != null ? colors.accent : colors.muted,
                ),
              ),
            ],
            if (model.downloadingAppUpdate) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: model.appUpdateProgress > 0
                      ? model.appUpdateProgress
                      : null,
                  minHeight: 6,
                  backgroundColor: colors.panelSubtle,
                  color: colors.accent,
                ),
              ),
            ],
            if (rel != null) ...[
              const SizedBox(height: 12),
              if (rel.notes.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.panelSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.line),
                  ),
                  child: Text(
                    rel.notes.length > 360
                        ? '${rel.notes.substring(0, 360)}…'
                        : rel.notes,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: colors.inkSecondary,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: model.downloadingAppUpdate
                    ? null
                    : () => unawaited(model.downloadAndInstallAppUpdate()),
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
    );
  }

  Widget _buildSystemCard(Desk colors, TextTheme theme) {
    final addr = model.core.systemProxyAddress ?? '127.0.0.1:7890';
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              Platform.isAndroid ? 'VPN 与网络接管' : '系统与流量接管',
              style: theme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              Platform.isAndroid
                  ? '控制分应用代理、局域网绕过、IPv6、MTU 与局域网共享。'
                  : '控制开机驻留、系统代理防篡改守卫与局域网共享。',
              style: theme.bodySmall,
            ),
            const Divider(height: 24),
            if (Platform.isAndroid) ...[
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '分应用代理（游戏直连 / 白名单）',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          model.bypassApps.isEmpty
                              ? '当前代理全部应用（勾选国服游戏可 0 延迟原生直连）'
                              : model.bypassAppMode == 'include'
                              ? '白名单模式：仅代理 ${model.bypassApps.length} 个应用'
                              : '黑名单模式：已排除 ${model.bypassApps.length} 个应用直连',
                          style: theme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => unawaited(_openBypassAppsPicker(context)),
                    child: const Text('配置应用'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingToggleRow(
                title: '绕过局域网地址（Bypass LAN）',
                subtitle: '内网路由器、NAS、打印机与局域网设备直接走本地网络，不进 TUN',
                value: model.vpnBypassLan,
                enabled: true,
                onChanged: (v) =>
                    unawaited(model.setVpnNetworkOptions(bypassLan: v)),
              ),
              const SizedBox(height: 12),
              _SettingToggleRow(
                title: 'VPN 启用 IPv6 路由',
                subtitle: '同时接管 IPv6 流量（部分运营商网络若异常可保持关闭）',
                value: model.vpnIpv6,
                enabled: true,
                onChanged: (v) =>
                    unawaited(model.setVpnNetworkOptions(ipv6: v)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TUN MTU 大小',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '移动网络丢包可尝试 1400；常规推荐 1500；高吞吐可选 9000',
                          style: theme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final mtu in const [1400, 1500, 9000])
                    ChoiceChip(
                      label: Text('$mtu'),
                      selected: model.vpnMtu == mtu,
                      onSelected: (_) =>
                          unawaited(model.setVpnNetworkOptions(mtu: mtu)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (!Platform.isAndroid) ...[
              _SettingToggleRow(
                title: '开机自动启动',
                subtitle: '登录 Windows 时自动运行 Kazenlo',
                value: model.autostartEnabled,
                enabled: !model.busy,
                onChanged: (v) => unawaited(
                  model.setAutostart(enabled: v, silent: model.silentStart),
                ),
              ),
              const SizedBox(height: 12),
              _SettingToggleRow(
                title: '静默启动到系统托盘',
                subtitle: '开机自启时隐藏主窗口，仅保留托盘图标',
                value: model.silentStart,
                enabled: !model.busy && model.autostartEnabled,
                onChanged: (v) => unawaited(
                  model.setAutostart(enabled: true, silent: v),
                ),
              ),
              const SizedBox(height: 12),
              _SettingToggleRow(
                title: '系统代理守卫',
                subtitle: '每 20 秒巡检注册表，防止其他软件劫持系统代理',
                value: model.proxyGuardEnabled,
                enabled: !model.busy,
                onChanged: (v) => unawaited(model.setProxyGuard(v)),
              ),
              const SizedBox(height: 12),
            ],
            _SettingToggleRow(
              title: '允许局域网设备接入（allow-lan）',
              subtitle: '代理端口监听 0.0.0.0，控制 API 仍仅限本机 127.0.0.1',
              value: model.allowLan,
              enabled: !model.busy,
              onChanged: (v) => unawaited(model.setAllowLan(v)),
            ),
            if (!Platform.isAndroid) ...[
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '终端代理命令',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                  Text(
                    model.maskSensitive(addr),
                    style: Desk.mono.copyWith(
                      fontSize: 11.5,
                      color: colors.subtle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_copyTerminalCommand('pwsh')),
                    icon: const Icon(Icons.terminal_rounded, size: 14),
                    label: const Text('复制 PowerShell'),
                  ),
                  OutlinedButton(
                    onPressed: () => unawaited(_copyTerminalCommand('cmd')),
                    child: const Text('复制 CMD'),
                  ),
                  OutlinedButton(
                    onPressed: () => unawaited(_copyTerminalCommand('bash')),
                    child: const Text('复制 Bash / WSL'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacyBackupCard(Desk colors, TextTheme theme) {
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('隐私、备份与诊断', style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '脱敏截图保护、全量配置快照备份以及安全排障报告导出。',
              style: theme.bodySmall,
            ),
            const Divider(height: 24),
            _SettingToggleRow(
              title: '隐私打码模式',
              subtitle: '在界面隐藏订阅域名与公网 IPv4，适合截图与录屏',
              value: model.privacyMode,
              enabled: !model.busy,
              onChanged: (v) => unawaited(model.setPrivacyMode(v)),
            ),
            const Divider(height: 24),
            Text(
              '配置与诊断导出',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.exportSanitizedDiagnostics()),
                  icon: const Icon(Icons.shield_outlined, size: 15),
                  label: const Text('导出脱敏诊断报告'),
                ),
                OutlinedButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.exportBackup()),
                  icon: const Icon(Icons.upload_file_outlined, size: 15),
                  label: const Text('导出配置备份'),
                ),
                OutlinedButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.importBackup()),
                  icon: const Icon(Icons.restore_rounded, size: 15),
                  label: const Text('导入备份恢复'),
                ),
              ],
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                BadgeChip('Kazenlo v${AppModel.appVersion}'),
                BadgeChip('AvenRoute v${model.version}'),
                BadgeChip('GPL-3.0', color: colors.good),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              Platform.isAndroid
                  ? 'Android 原生 L3 TUN VPN 全流量接管已内置，支持 TCP / UDP / DNS 与游戏低延迟直连流复用。'
                  : '单实例唤醒与 Windows 系统托盘驻留已内置：点击右上角关闭按钮将最小化到托盘，托盘右键可完全退出。',
              style: theme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBypassCard(Desk colors, TextTheme theme) {
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('系统代理绕过列表', style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '分号分隔的直连地址与网段，开启系统代理时直接写入 Windows ProxyOverride。',
              style: theme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bypassCtrl,
              enabled: !model.busy,
              style: Desk.mono.copyWith(fontSize: 12),
              minLines: 4,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: 'localhost;127.*;192.168.*;<local>',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.setCustomBypass(_bypassCtrl.text)),
                  child: const Text('保存绕过列表'),
                ),
                OutlinedButton(
                  onPressed: model.busy
                      ? null
                      : () {
                          _bypassCtrl.text = AppModel.defaultBypass;
                          unawaited(model.setCustomBypass(''));
                        },
                  child: const Text('恢复默认'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverrideCard(Desk colors, TextTheme theme) {
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('全局声明式 YAML 覆写', style: theme.titleMedium),
                BadgeChip('订阅刷新自动保留', color: colors.accent, mono: false),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '支持深度合并任意 Mihomo 字段，以及使用 prepend-rules 在机场规则顶部前置个人分流规则。',
              style: theme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _overrideCtrl,
              enabled: !model.busy,
              style: Desk.mono.copyWith(fontSize: 12),
              minLines: 6,
              maxLines: 12,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                hintText:
                    'prepend-rules:\n  - DOMAIN-SUFFIX,internal.corp,DIRECT\n# 可按需覆写 dns / tun 等键',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(
                          model.setGlobalOverrideYaml(_overrideCtrl.text),
                        ),
                  child: const Text('校验并应用覆写'),
                ),
                OutlinedButton(
                  onPressed: model.busy
                      ? null
                      : () {
                          _overrideCtrl.clear();
                          unawaited(model.setGlobalOverrideYaml(''));
                        },
                  child: const Text('清空覆写'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingToggleRow extends StatelessWidget {
  const _SettingToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: enabled ? colors.ink : colors.subtle,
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
        const SizedBox(width: 12),
        Switch(
          value: value,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
