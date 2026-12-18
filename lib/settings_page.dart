import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'mobile_settings_page.dart';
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
  late final TextEditingController _probe;
  late int _timeout;
  int _section = 0;
  String? _feedback;
  String? _probeError;
  late int _lastTimeout;
  Timer? _clearHint;
  late String _lastBypass, _lastOverride, _lastProbe;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _lastBypass = model.customBypass;
    _lastOverride = model.globalOverrideYaml;
    _lastProbe = model.delayTestUrl;
    _lastTimeout = _timeout = model.delayTimeoutMs;
    _probe = TextEditingController(text: _lastProbe);
    _bypassCtrl = TextEditingController(
      text: model.effectiveBypass ?? AppModel.defaultBypass,
    );
    _overrideCtrl = TextEditingController(text: _lastOverride);
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Periodic runtime notifications must not refill an intentionally empty field.
    if (model.customBypass != _lastBypass) {
      _lastBypass = model.customBypass;
      _bypassCtrl.text = model.effectiveBypass ?? AppModel.defaultBypass;
    }
    if (model.globalOverrideYaml != _lastOverride) {
      _lastOverride = model.globalOverrideYaml;
      _overrideCtrl.text = _lastOverride;
    }
    if (_lastProbe != model.delayTestUrl ||
        _lastTimeout != model.delayTimeoutMs) {
      _lastProbe = model.delayTestUrl;
      _probe.text = _lastProbe;
      _lastTimeout = _timeout = model.delayTimeoutMs;
    }
  }

  @override
  void dispose() {
    _clearHint?.cancel();
    _probe.dispose();
    _bypassCtrl.dispose();
    _overrideCtrl.dispose();
    super.dispose();
  }

  Future<bool> _confirm(String title, String message, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _changeLan(bool value) async {
    if (value &&
        !await _confirm(
          '允许局域网接入？',
          '其他设备可能通过本机访问代理。请仅在可信网络中开启，并检查防火墙与入站认证。',
          '允许接入',
        )) {
      return;
    }
    if (mounted) await model.setAllowLan(value);
  }

  Future<void> _copyTerminalCommand(String shell) async {
    final cmd = terminalProxyCommand(
      shell,
      model.core.mixed,
      model.core.http,
      model.core.socks,
    );
    if (cmd == null || !model.running) return;
    var message = '已复制 $shell 命令';
    try {
      await Clipboard.setData(ClipboardData(text: cmd));
    } on PlatformException {
      message = '无法写入剪贴板，请重试';
    }
    if (!mounted) return;
    setState(() => _feedback = message);
    _clearHint?.cancel();
    _clearHint = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  Widget _card(String title, List<Widget> body) => Panel(
    child: Padding(
      padding: const EdgeInsets.all(Desk.radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          for (final item in body) ...[const SizedBox(height: Desk.gap), item],
        ],
      ),
    ),
  );

  Widget _toggle(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> change, {
    bool enabled = true,
  }) => _SettingToggleRow(
    title: title,
    subtitle: subtitle,
    value: value,
    enabled: enabled && !model.busy,
    onChanged: change,
  );

  Widget _choices<T>(
    Map<T, String> labels,
    T selected,
    ValueChanged<T>? change,
  ) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      for (final item in labels.entries)
        ChoiceChip(
          label: Text(item.value),
          selected: item.key == selected,
          showCheckmark: item.key == selected,
          selectedColor: Desk.of(context).accent.withValues(alpha: .17),
          checkmarkColor: Desk.of(context).accent,
          side: item.key == selected
              ? BorderSide(color: Desk.of(context).accent)
              : null,
          onSelected: change == null ? null : (_) => change(item.key),
        ),
    ],
  );

  Widget _general() => _card('外观与启动', [
    _choices(
      {ThemeMode.system: '跟随系统', ThemeMode.light: '浅色', ThemeMode.dark: '深色'},
      model.theme,
      model.busy ? null : model.setTheme,
    ),
    const Divider(height: 1),
    _toggle(
      '登录 Windows 时启动',
      '登录后打开 Kazenlo',
      model.autostartEnabled,
      (v) => model.setAutostart(enabled: v, silent: model.silentStart),
    ),
    _toggle(
      '静默启动到托盘',
      '仅在开机自启时隐藏窗口',
      model.silentStart,
      (v) => model.setAutostart(enabled: true, silent: v),
      enabled: model.autostartEnabled,
    ),
    _toggle(
      '打开客户端时运行内核',
      '下次打开时生效，不改变当前连接',
      model.autoStartCore,
      model.setAutoStartCore,
    ),
    _toggle(
      '隐私打码',
      '隐藏界面中的订阅域名和公网 IPv4',
      model.privacyMode,
      model.setPrivacyMode,
    ),
  ]);

  Future<void> _saveProbe() async {
    final valid = AppModel.validProbe(_probe.text.trim());
    setState(
      () => _probeError = valid ? null : '请输入完整的 HTTP 或 HTTPS 地址，不含账号和片段。',
    );
    if (!valid) return;
    final ok = await model.saveProbe(_probe.text, _timeout);
    if (mounted && ok) {
      setState(() {
        _probe.text = model.delayTestUrl;
        _probeError = null;
      });
    }
  }

  Widget _speed(TextTheme theme) {
    final locked =
        model.busy || model.testingDelays || model.testingNodes.isNotEmpty;
    return _card('节点测速', [
      Text('建议选择响应稳定、返回空内容的地址。单独测试 DIRECT 时使用国内连通性地址。', style: theme.bodySmall),
      _choices<String>(
        {
          AppModel.defaultProbe: 'Google',
          'https://cp.cloudflare.com/generate_204': 'Cloudflare',
          'http://connect.rom.miui.com/generate_204': '小米',
        },
        _probe.text,
        locked
            ? null
            : (url) => setState(() {
                _probe.text = url;
                _probeError = null;
              }),
      ),
      TextField(
        key: const ValueKey('probe-url'),
        controller: _probe,
        enabled: !locked,
        style: Desk.mono.copyWith(fontSize: 13),
        onChanged: (_) => setState(() => _probeError = null),
        onSubmitted: (_) => _saveProbe(),
        decoration: InputDecoration(
          labelText: '测速地址',
          errorText: _probeError,
          errorMaxLines: 3,
        ),
      ),
      const Text('单节点超时'),
      _choices<int>(
        {for (final t in AppModel.probeTimeouts) t: '${t ~/ 1000} 秒'},
        _timeout,
        locked ? null : (v) => setState(() => _timeout = v),
      ),
      if (model.testingDelays || model.testingNodes.isNotEmpty)
        Text('测速中，结束后可更改设置。', style: theme.bodySmall),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          FilledButton(
            onPressed: locked ? null : _saveProbe,
            child: const Text('保存测速设置'),
          ),
          TextButton(
            onPressed: locked
                ? null
                : () => setState(() {
                    _timeout = 5000;
                    _probe.text = AppModel.defaultProbe;
                    _probeError = null;
                  }),
            child: const Text('填入默认值'),
          ),
        ],
      ),
    ]);
  }

  Widget _network(TextTheme theme) {
    final ready =
        model.running &&
        terminalProxyCommand(
              'CMD',
              model.core.mixed,
              model.core.http,
              model.core.socks,
            ) !=
            null;
    return _card('系统代理与共享', [
      _toggle(
        '系统代理守卫',
        '接管期间每 20 秒检查并恢复系统代理',
        model.proxyGuardEnabled,
        model.setProxyGuard,
      ),
      _toggle(
        '允许局域网接入',
        '仅适用于 YAML。关闭后遵循配置中的 allow-lan',
        model.allowLan,
        _changeLan,
      ),
      const Divider(height: 1),
      const Text('终端代理命令'),
      Text(
        ready ? '仅设置当前终端，使用内核实际监听的协议和端口。' : '内核启动并提供 HTTP 或 SOCKS 入口后可复制。',
        style: theme.bodySmall,
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final shell in ['PowerShell', 'CMD', 'Bash'])
            OutlinedButton(
              onPressed: ready ? () => _copyTerminalCommand(shell) : null,
              child: Text('复制 $shell'),
            ),
        ],
      ),
      if (_feedback != null)
        Semantics(liveRegion: true, child: Text(_feedback!)),
    ]);
  }

  Widget _updates(TextTheme theme) => _card('版本与更新', [
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        BadgeChip('Kazenlo v${AppModel.appVersion}'),
        BadgeChip('AvenRoute v${model.version}'),
      ],
    ),
    _toggle(
      '自动检查内核更新',
      '启动时和每 6 小时检查一次，安装前需要确认',
      model.checkCoreAutomatically,
      model.setAutomaticCheck,
    ),
    Text(model.updateMessage, style: theme.bodySmall),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          onPressed: model.busy || model.checking ? null : model.checkUpdates,
          child: Text(model.checking ? '检查中…' : '检查内核更新'),
        ),
        if (model.update != null)
          FilledButton(
            onPressed: model.busy || model.checking
                ? null
                : model.installUpdate,
            child: Text('安装 v${model.update!.version}'),
          ),
      ],
    ),
  ]);

  Widget _backup(TextTheme theme) => _card('备份与诊断', [
    Text('备份可能包含订阅和认证信息，请妥善保管。反馈问题时建议只分享脱敏诊断。', style: theme.bodySmall),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          onPressed: model.busy ? null : model.exportBackup,
          child: const Text('导出配置备份'),
        ),
        OutlinedButton(
          onPressed: model.busy
              ? null
              : () async {
                  if (await _confirm(
                        '从备份恢复？',
                        '导入会覆盖本机配置和订阅，运行中的内核会重新加载。',
                        '选择备份',
                      ) &&
                      mounted) {
                    await model.importBackup();
                  }
                },
          child: const Text('从备份恢复'),
        ),
        OutlinedButton(
          onPressed: model.busy ? null : model.exportSanitizedDiagnostics,
          child: const Text('导出脱敏诊断'),
        ),
      ],
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) return MobileSettingsPage(model);
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final notice = model.settingsMessage;
    final cards = switch (_section) {
      0 => [_general(), _speed(theme)],
      1 => [
        _network(theme),
        _buildBypassCard(colors, theme),
        _buildOverrideCard(colors, theme),
      ],
      _ => [_updates(theme), _backup(theme)],
    };
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 88,
      ),
      child: SingleChildScrollView(
        key: ValueKey(_section),
        padding: const EdgeInsets.only(bottom: Desk.gap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _choices(
              {0: '常规与测速', 1: '代理与规则', 2: '更新与备份'},
              _section,
              (v) => setState(() => _section = v),
            ),
            if (notice != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: SelectableText(
                  notice,
                  style: theme.bodyMedium?.copyWith(
                    color: model.settingsError ? colors.bad : colors.ink,
                  ),
                ),
              ),
            ],
            const SizedBox(height: Desk.group),
            LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 720 ||
                    MediaQuery.textScalerOf(context).scale(14) > 18) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final card in cards) ...[
                        card,
                        const SizedBox(height: Desk.group),
                      ],
                    ],
                  );
                }
                return Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: cards.first),
                        const SizedBox(width: Desk.group),
                        Expanded(child: cards[1]),
                      ],
                    ),
                    if (cards.length > 2) ...[
                      const SizedBox(height: Desk.group),
                      cards.last,
                    ],
                  ],
                );
              },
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
                      : () =>
                            unawaited(model.setCustomBypass(_bypassCtrl.text)),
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
        Semantics(
          label: title,
          child: Switch(value: value, onChanged: enabled ? onChanged : null),
        ),
      ],
    );
  }
}

String? terminalProxyCommand(
  String shell,
  String? mixed,
  String? http,
  String? socks,
) {
  String? endpoint(String? address) {
    if (address == null) return null;
    final uri = Uri.tryParse('http://$address');
    if (uri == null ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path.isNotEmpty) {
      return null;
    }
    final ip = InternetAddress.tryParse(uri.host);
    if (ip == null || uri.host.contains('%')) return null;
    final host = switch (ip.address) {
      '0.0.0.0' => '127.0.0.1',
      '::' => '[::1]',
      _ => ip.type == InternetAddressType.IPv6 ? '[${ip.address}]' : ip.address,
    };
    return '$host:${uri.port}';
  }

  final web = endpoint(mixed ?? http);
  final tcp = endpoint(mixed ?? socks);
  final vars = {
    if (web != null) 'HTTP_PROXY': 'http://$web',
    if (web != null) 'HTTPS_PROXY': 'http://$web',
    if (tcp != null) 'ALL_PROXY': 'socks5h://$tcp',
  };
  if (vars.isEmpty) return null;
  return vars.entries
      .map(
        (e) => switch (shell) {
          'PowerShell' => '\$env:${e.key}="${e.value}"',
          'CMD' => 'set "${e.key}=${e.value}"',
          _ => 'export ${e.key.toLowerCase()}="${e.value}"',
        },
      )
      .join(shell == 'CMD' ? ' && ' : '; ');
}
