import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'android_bridge.dart';
import 'app_model.dart';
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
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final notice = _copyHint ?? model.settingsMessage;
    final isErr =
        notice != null && (notice.contains('失败') || notice.contains('无法'));

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 92),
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

          // Row 1: System & Takeover + Privacy / Backup / Diagnostics
          LayoutBuilder(
            builder: (context, constraints) {
              final sysCard = _buildSystemCard(colors, theme);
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
    final apps = await AndroidBridge.getInstalledApps();
    if (!context.mounted) return;
    final selected = model.bypassApps.toSet();
    var query = '';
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
                          (a['name'] ?? '').toLowerCase().contains(q) ||
                          (a['packageName'] ?? '').toLowerCase().contains(q),
                    )
                    .toList();
          return AlertDialog(
            title: const Text('分应用绕过 VPN（游戏直连）'),
            content: SizedBox(
              width: 360,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: '搜索应用名或包名（如 王者荣耀、原神）',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                    onChanged: (v) => setDialogState(() => query = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('未找到匹配的应用'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final app = filtered[idx];
                              final pkg = app['packageName']!;
                              final name = app['name']!;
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
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('确定（${selected.length}）'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed == true) {
      await model.setBypassApps(selected.toList()..sort());
    }
  }

  Widget _buildSystemCard(Desk colors, TextTheme theme) {
    final addr = model.core.systemProxyAddress ?? '127.0.0.1:7890';
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('系统与流量接管', style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
              Platform.isAndroid
                  ? '控制局域网设备代理共享（Android 全流量由 L3 TUN VPN 接管）。'
                  : '控制开机驻留、系统代理防篡改守卫与局域网共享。',
              style: theme.bodySmall,
            ),
            const Divider(height: 24),
            if (Platform.isAndroid) ...[
              _SettingToggleRow(
                title: '隐藏后台任务卡片（后台运行）',
                subtitle: '从 Android 最近任务中隐藏 Kazenlo，防止一键清理或误划杀死内核',
                value: model.excludeFromRecents,
                enabled: true,
                onChanged: (v) => unawaited(model.setExcludeFromRecents(v)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '分应用绕过 VPN（游戏直连）',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          model.bypassApps.isEmpty
                              ? '未排除应用（勾选国服游戏可 0 延迟原生直连，不经 TUN）'
                              : '已排除 ${model.bypassApps.length} 个应用直连绕过 VPN',
                          style: theme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => unawaited(_openBypassAppsPicker(context)),
                    child: const Text('选择应用'),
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
            if (Platform.isAndroid) ...[
              _SettingToggleRow(
                title: '隐藏后台任务卡片（后台运行）',
                subtitle: '从 Android 最近任务中隐藏 Kazenlo，防止一键清理或误划杀死内核',
                value: model.excludeFromRecents,
                enabled: true,
                onChanged: (v) => unawaited(model.setExcludeFromRecents(v)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '分应用绕过 VPN（游戏直连）',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          model.bypassApps.isEmpty
                              ? '未排除应用（勾选国服游戏可 0 延迟原生直连，不经 TUN）'
                              : '已排除 ${model.bypassApps.length} 个应用直连绕过 VPN',
                          style: theme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => unawaited(_openBypassAppsPicker(context)),
                    child: const Text('选择应用'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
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
