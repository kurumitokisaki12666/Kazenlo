import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'android_bridge.dart';
import 'app_model.dart';
import 'config.dart';
import 'main.dart' show Destination;
import 'mobile_config_page.dart';
import 'native.dart';
import 'theme.dart';
import 'subscription_fetcher.dart';

class ConfigPage extends StatefulWidget {
  const ConfigPage(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<ConfigPage> createState() => _ConfigPageState();
}

class _ConfigPageState extends State<ConfigPage> {
  static const _maxConfigBytes = 8 * 1024 * 1024;
  late final TextEditingController _raw;
  final _subUrlCtrl = TextEditingController();
  RuleTable? _table;
  ParsedConfig? _yamlSummary;
  var _source = true;
  var _editorGeneration = 0;
  String? _fileMessage;
  Timer? _parseDelay;
  int _revision = 0;
  bool _expanded = false;
  bool _importing = false;
  String? _parseError;
  bool _reading = false;

  void _summarize(String text, {bool debounce = false}) {
    _parseDelay?.cancel();
    final revision = ++_revision;
    _table = null;
    _parseError = null;
    _reading = true;
    _parseDelay = Timer(
      debounce ? const Duration(milliseconds: 320) : Duration.zero,
      () async {
        try {
          final result = await NativeCore.parseAsync(text, model.bin);
          if (!mounted || revision != _revision) return;
          final parsed = ParsedConfig.fromMap(result);
          _yamlSummary = parsed.isYaml ? parsed : null;
        } catch (e) {
          if (!mounted || revision != _revision) return;
          _yamlSummary = null;
          _parseError = e is FormatException ? e.message : '暂时无法解析配置';
        }
        setState(() => _reading = false);
      },
    );
  }

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _raw = TextEditingController(text: model.draft.text);
    if (!Platform.isAndroid) _syncParsed(model.draft.text);
  }

  @override
  void didUpdateWidget(covariant ConfigPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!Platform.isAndroid && _raw.text != model.draft.text) {
      _raw.text = model.draft.text;
      _syncParsed(model.draft.text);
    }
  }

  void _syncParsed(String text) {
    _parseDelay?.cancel();
    _revision++;
    _parseError = null;
    _reading = false;
    if (model.draft.isYaml) {
      _source = true;
      _yamlSummary = null;
      _summarize(text);
      return;
    }
    _table = RuleTable.editable(model.native, text);
    if (_table != null) {
      _yamlSummary = null;
      _source = false;
    } else {
      try {
        final parsed = ParsedConfig.fromMap(model.native.parse(text));
        _yamlSummary = parsed.isYaml ? parsed : null;
      } catch (_) {
        _yamlSummary = null;
      }
      _source = true;
    }
  }

  @override
  void dispose() {
    _parseDelay?.cancel();
    _raw.dispose();
    _subUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _importSubscriptionFromBar() async {
    final input = _subUrlCtrl.text.trim();
    if (input.isEmpty) {
      setState(() => _fileMessage = '请输入订阅地址或节点链接。');
      return;
    }
    if (_importing || model.busy || !await _discardConfirmed() || !mounted) {
      return;
    }
    setState(() {
      _fileMessage = null;
      _importing = true;
    });
    try {
      final node = SubscriptionFetcher.isNodeInput(input);
      final ok = node
          ? await model.importNodes(input, applyNow: true)
          : await model.importSubscriptionUrl(input, applyNow: true);
      if (mounted && ok && model.applyFailure == null) {
        _subUrlCtrl.clear();
        _expanded = false;
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _showLinksDialog() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('粘贴节点链接或配置'),
        content: SizedBox(
          width: 540,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '支持多行节点、AnyTLS、Base64 和 Mihomo YAML。IPv6 示例为 socks5://[2001:db8::1]:1080。',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                style: Desk.mono,
                minLines: 6,
                maxLines: 12,
                decoration: const InputDecoration(
                  labelText: '节点链接 / Base64 / YAML',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ctrl.text),
            child: const Text('导入并应用'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (raw != null && raw.trim().isNotEmpty) {
      if (await _discardConfirmed() && mounted) {
        await model.importNodes(raw, applyNow: true);
      }
    }
  }

  Future<bool> _discardConfirmed() async {
    if (!model.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('替换当前草稿？'),
            content: const Text('当前草稿有未保存的更改。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('保留草稿'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('替换'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _replace(Profile profile) {
    model.replace(profile);
    _raw.text = profile.text;
    setState(() {
      _syncParsed(profile.text);
      _editorGeneration++;
      _fileMessage = null;
    });
  }

  Future<void> _exampleYaml() async {
    if (await _discardConfirmed() && mounted) _replace(model.exampleYaml);
  }

  Future<void> _exampleToml() async {
    if (await _discardConfirmed() && mounted) _replace(model.exampleToml);
  }

  Future<void> _importLocalFile() async {
    try {
      if (Platform.isAndroid) {
        final picked = await AndroidBridge.pickOpenFileText();
        if (picked == null || !mounted) return;
        final name = picked['name']!;
        final source = picked['text']!;
        if (name.toLowerCase().endsWith('.toml')) {
          if (mounted && await _discardConfirmed() && mounted) {
            _replace(Profile(name, source));
          }
        } else {
          await model.importNodes(source, profileName: name, applyNow: true);
        }
        return;
      }
      final path = await NativeCore.chooseFile();
      if (path == null || !mounted) return;
      final input = File(path);
      if (await input.length() > _maxConfigBytes) {
        throw const FormatException('配置文件大小不能超过 8 MiB。');
      }
      final source = utf8.decode(await input.readAsBytes());
      final name = p.basename(path);
      if (name.toLowerCase().endsWith('.toml')) {
        if (mounted && await _discardConfirmed() && mounted) {
          _replace(Profile(name, source));
        }
      } else {
        await model.importNodes(source, profileName: name, applyNow: true);
      }
    } catch (error) {
      if (mounted) setState(() => _fileMessage = '导入失败。$error');
    }
  }

  Future<void> _export() async {
    final candidate = model.draft;
    final defaultName =
        candidate.name.endsWith('.yaml') ||
            candidate.name.endsWith('.yml') ||
            candidate.name.endsWith('.toml')
        ? candidate.name
        : candidate.isYaml
        ? 'kazenlo.yaml'
        : 'kazenlo.toml';
    try {
      if (Platform.isAndroid) {
        final saved = await AndroidBridge.saveFileText(
          defaultName,
          candidate.text,
        );
        if (saved && mounted) {
          setState(() => _fileMessage = '已导出 $defaultName');
        }
        return;
      }
      final target = await NativeCore.chooseFile(saveAs: defaultName);
      if (target == null) return;
      await File(target).writeAsString(candidate.text, flush: true);
      if (mounted) setState(() => _fileMessage = '已导出 $target');
    } catch (error) {
      if (mounted) setState(() => _fileMessage = '导出失败。$error');
    }
  }

  void _editTable() {
    final text = _table!.toToml();
    _raw.text = text;
    model.edit(text);
    setState(() => _fileMessage = null);
  }

  void _selectSource(bool value) {
    if (value == _source) return;
    setState(() {
      if (!value && _table == null) {
        _table = RuleTable.editable(model.native, _raw.text);
        if (_table == null) {
          _fileMessage = 'Mihomo YAML 配置请在原文视图编辑。';
          return;
        }
        _editorGeneration++;
      }
      _fileMessage = null;
      _source = value;
    });
  }

  static String _formatUpdated(String? iso) {
    if (iso == null || iso.length < 16) return '刚刚';
    return iso.substring(5, 16).replaceFirst('T', ' ');
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) {
      return MobileConfigPage(model, widget.visit);
    }
    final theme = Theme.of(context).textTheme;
    final colors = Desk.of(context);
    final config = _table;
    final summary = _yamlSummary;
    final notice = _fileMessage ?? model.configurationMessage;
    final isErr =
        notice != null &&
        (model.settingsError ||
            _fileMessage != null ||
            notice.contains('失败') ||
            notice.contains('无法'));

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 86,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top compact subscription / import bar
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, box) {
                        final urlField = TextField(
                          controller: _subUrlCtrl,
                          key: const ValueKey('import-input'),
                          autocorrect: false,
                          enableSuggestions: false,
                          obscureText: model.privacyMode,
                          enabled: !model.busy,
                          style: Desk.mono.copyWith(fontSize: 12.5),
                          onSubmitted: (_) => _importSubscriptionFromBar(),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '订阅地址或节点链接，支持 IPv6',
                            prefixIcon: Icon(
                              Icons.cloud_download_outlined,
                              size: 17,
                              color: colors.subtle,
                            ),
                          ),
                        );
                        final importBtn = FilledButton(
                          onPressed: model.busy
                              ? null
                              : _importSubscriptionFromBar,
                          child: Text(_importing ? '导入中…' : '导入并应用'),
                        );
                        if (box.maxWidth >= 420) {
                          return Row(
                            children: [
                              Expanded(child: urlField),
                              const SizedBox(width: 10),
                              importBtn,
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            urlField,
                            const SizedBox(height: 8),
                            importBtn,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: model.busy ? null : _showLinksDialog,
                          icon: const Icon(Icons.add_link_rounded, size: 15),
                          label: const Text('批量粘贴'),
                        ),
                        OutlinedButton.icon(
                          onPressed: model.busy ? null : _importLocalFile,
                          icon: const Icon(Icons.file_open_outlined, size: 15),
                          label: const Text('导入本地文件'),
                        ),
                        OutlinedButton(
                          onPressed: model.busy ? null : _exampleYaml,
                          child: const Text('新建 YAML'),
                        ),
                        OutlinedButton(
                          onPressed: model.busy ? null : _exampleToml,
                          child: const Text('新建 TOML'),
                        ),
                      ],
                    ),
                    if (notice != null) ...[
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        child: SelectableText(
                          notice,
                          style: theme.bodySmall?.copyWith(
                            color: isErr ? colors.bad : colors.good,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Reserve a stable width for the profile picker.
            LayoutBuilder(
              builder: (context, constraints) {
                final profilesColumn = _buildProfilesColumn(colors, theme);
                final editorCard = _buildEditorCard(
                  colors,
                  theme,
                  config,
                  summary,
                );

                if (constraints.maxWidth >= 740) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: (constraints.maxWidth * .35).clamp(288.0, 392.0),
                        child: profilesColumn,
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: editorCard),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    profilesColumn,
                    const SizedBox(height: 14),
                    editorCard,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfilesColumn(Desk colors, TextTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 4, bottom: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Semantics(
                header: true,
                child: Text(
                  '已导入配置（${model.profiles.length}）',
                  style: theme.titleMedium,
                ),
              ),
              if (model.running && model.proxyGroups.isNotEmpty)
                InkWell(
                  onTap: () => widget.visit(Destination.proxies),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      '前往代理 ›',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (model.profiles.isEmpty)
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                '还没有保存的订阅或配置文件。可在上方粘贴机场订阅链接，或导入本地 YAML / TOML 文件。',
                style: theme.bodySmall,
              ),
            ),
          )
        else
          for (var i = 0; i < model.profiles.length; i++) ...[
            _ProfileCard(
              profile: model.profiles[i],
              displayName: model.maskSensitive(model.profiles[i].name),
              active: model.profiles[i].id == model.activeProfileId,
              running: model.running,
              busy: model.busy,
              updatedLabel: _formatUpdated(model.profiles[i].updatedAt),
              onSelect: () async {
                final id = model.profiles[i].id;
                if (await _discardConfirmed() && mounted) {
                  setState(() => _expanded = false);
                  await model.switchProfile(id);
                }
              },
              onRefresh: model.profiles[i].sourceUrl == null
                  ? null
                  : () async {
                      final id = model.profiles[i].id;
                      if (id == model.activeProfileId &&
                          !await _discardConfirmed()) {
                        return;
                      }
                      if (mounted) await model.refreshProfile(id);
                    },
              onDelete: () async {
                final id = model.profiles[i].id;
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('删除这份配置？'),
                    content: const Text('本地副本和已记住的节点选择将被移除，无法撤销。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                );
                if (mounted && confirm == true) await model.deleteProfile(id);
              },
            ),
            if (i + 1 < model.profiles.length) const SizedBox(height: 10),
          ],
      ],
    );
  }

  Widget _buildEditorCard(
    Desk colors,
    TextTheme theme,
    RuleTable? config,
    ParsedConfig? summary,
  ) {
    final collapsed = model.draft.isYaml && !_expanded;
    final metaParts = <String>[
      if (_reading) '正在解析',
      if (summary != null && !collapsed) ...[
        summary.mixedPort == 0 ? 'Mixed 动态' : 'Mixed ${summary.mixedPort}',
        '节点 ${summary.proxyCount}',
        '策略组 ${summary.groupCount}',
        '规则 ${summary.ruleCount}',
      ],
      model.dirty ? '草稿未保存' : '已保存',
      model.unapplied
          ? '未应用'
          : model.running
          ? '已生效'
          : '下次启动使用',
    ];

    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.maskSensitive(model.draft.name),
                      style: Desk.mono.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        metaParts.join(' · '),
                        style: theme.bodySmall?.copyWith(
                          color: model.dirty || model.unapplied
                              ? colors.warn
                              : colors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    OutlinedButton(
                      onPressed: model.busy ? null : _export,
                      child: const Text('导出'),
                    ),
                    if (model.draft.isYaml)
                      FilledButton.icon(
                        onPressed: () => setState(() => _expanded = !_expanded),
                        icon: Icon(
                          _expanded ? Icons.expand_less : Icons.edit_outlined,
                          size: 16,
                        ),
                        label: Text(_expanded ? '收起原文' : '编辑原文'),
                      ),
                    if (!collapsed || model.dirty)
                      OutlinedButton(
                        onPressed: model.busy || !model.dirty
                            ? null
                            : model.save,
                        child: const Text('保存'),
                      ),
                    if (!collapsed || model.unapplied)
                      FilledButton(
                        onPressed: model.busy || !model.unapplied
                            ? null
                            : model.saveAndApply,
                        child: const Text('保存并应用'),
                      ),
                  ],
                ),
              ],
            ),
            const Divider(height: 24),
            if (!model.draft.isYaml || config != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('TOML 表格')),
                    ButtonSegment(value: true, label: Text('原文编辑')),
                  ],
                  selected: {_source},
                  showSelectedIcon: false,
                  onSelectionChanged: model.busy
                      ? null
                      : (values) => _selectSource(values.single),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_parseError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  model.privacyMode ? '配置格式错误，请检查原文。' : _parseError!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.bodySmall?.copyWith(color: colors.bad),
                ),
              ),
            if (collapsed) ...[
              if (summary != null)
                Wrap(
                  spacing: 26,
                  runSpacing: 14,
                  children: [
                    for (final item in [
                      ('节点', summary.proxyCount.toString()),
                      ('策略组', summary.groupCount.toString()),
                      ('分流规则', summary.ruleCount.toString()),
                      if (summary.mixedPort > 0)
                        ('Mixed 端口', summary.mixedPort.toString()),
                      if (summary.socksPort > 0)
                        ('SOCKS5', summary.socksPort.toString()),
                      if (summary.httpPort > 0)
                        ('HTTP', summary.httpPort.toString()),
                    ])
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.$1,
                            style: theme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.$2,
                            style: Desk.mono.copyWith(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              if (summary?.allowLan == true) ...[
                const SizedBox(height: 16),
                Text(
                  '配置允许局域网接入，请确认当前网络可信。',
                  style: theme.bodySmall?.copyWith(color: colors.warn),
                ),
              ],
            ] else if (_source || config == null)
              TextField(
                controller: _raw,
                readOnly: model.busy,
                onChanged: (text) {
                  _fileMessage = null;
                  _summarize(text, debounce: true);
                  model.edit(text);
                },
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  hintText: '支持 Mihomo YAML 与 Legacy TOML 原文编辑',
                  alignLabelWithHint: true,
                ),
                style: Desk.mono.copyWith(fontSize: 12),
                minLines: 8,
                maxLines: 16,
              )
            else
              KeyedSubtree(
                key: ValueKey(_editorGeneration),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth >= 560
                            ? (constraints.maxWidth - 20) / 3
                            : constraints.maxWidth >= 360
                            ? (constraints.maxWidth - 10) / 2
                            : constraints.maxWidth;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: width,
                              child: TextFormField(
                                initialValue: config.socks,
                                readOnly: model.busy,
                                style: Desk.mono,
                                decoration: const InputDecoration(
                                  labelText: 'SOCKS5 监听',
                                ),
                                onChanged: (value) {
                                  config.socks = value;
                                  _editTable();
                                },
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: TextFormField(
                                initialValue: config.http,
                                readOnly: model.busy,
                                style: Desk.mono,
                                decoration: const InputDecoration(
                                  labelText: 'HTTP CONNECT',
                                ),
                                onChanged: (value) {
                                  config.http = value;
                                  _editTable();
                                },
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _Dropdown(
                                label: '默认动作',
                                value: config.action,
                                choices: actionLabels,
                                changed: model.busy
                                    ? null
                                    : (value) {
                                        config.action = value;
                                        _editTable();
                                      },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('分流规则', style: theme.titleMedium),
                        OutlinedButton.icon(
                          onPressed: model.busy
                              ? null
                              : () {
                                  config.rules.add(
                                    Rule(
                                      'domain_suffix',
                                      'example.invalid',
                                      'reject',
                                    ),
                                  );
                                  _editTable();
                                },
                          icon: const Icon(Icons.add_rounded, size: 15),
                          label: const Text('添加规则'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _ruleTable(config),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _ruleTable(RuleTable config) {
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 500;
        return Panel(
          subtle: true,
          child: Column(
            children: [
              if (!compact) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 118,
                        child: Text('匹配方式', style: theme.bodySmall),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text('匹配值', style: theme.bodySmall)),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 100,
                        child: Text('动作', style: theme.bodySmall),
                      ),
                      const SizedBox(width: 108),
                    ],
                  ),
                ),
                const Divider(),
              ],
              if (config.rules.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('没有分流规则，将使用默认动作。', style: theme.bodySmall),
                ),
              for (final (index, rule) in config.rules.indexed)
                _RuleRow(
                  key: ObjectKey(rule),
                  rule: rule,
                  number: index + 1,
                  busy: model.busy,
                  compact: compact,
                  edited: _editTable,
                  up: index == 0 ? null : () => _move(config, index, -1),
                  down: index + 1 == config.rules.length
                      ? null
                      : () => _move(config, index, 1),
                  delete: () {
                    config.rules.removeAt(index);
                    _editTable();
                  },
                  divider: index + 1 < config.rules.length,
                ),
            ],
          ),
        );
      },
    );
  }

  void _move(RuleTable config, int index, int step) {
    final rule = config.rules.removeAt(index);
    config.rules.insert(index + step, rule);
    _editTable();
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.displayName,
    required this.active,
    required this.running,
    required this.busy,
    required this.updatedLabel,
    required this.onSelect,
    required this.onRefresh,
    required this.onDelete,
  });

  final StoredProfile profile;
  final String displayName;
  final bool active;
  final bool running;
  final bool busy;
  final String updatedLabel;
  final VoidCallback onSelect;
  final VoidCallback? onRefresh;
  final VoidCallback onDelete;

  static String _formatQuota(int bytes) {
    if (bytes <= 0) return '0 B';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(0)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  static String _formatExpire(int? unixSeconds) {
    if (unixSeconds == null || unixSeconds <= 0) return '长期有效';
    final exp = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
    final days = exp.difference(DateTime.now()).inDays;
    if (days < 0) return '已过期';
    if (days == 0) return '今日到期';
    return '剩 $days 天';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final isRemote = profile.sourceUrl != null;
    final info = profile.userinfo;

    return Panel(
      borderColor: active ? colors.accent : colors.line,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: busy ? null : onSelect,
          hoverColor: colors.panelHover.withValues(alpha: 0.45),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isRemote
                          ? Icons.cloud_done_outlined
                          : Icons.description_outlined,
                      size: 16,
                      color: active ? colors.accent : colors.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Desk.mono.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    if (active)
                      BadgeChip(
                        running ? '使用中' : '已选中',
                        color: colors.accent,
                        background: colors.selection,
                        borderColor: Colors.transparent,
                        mono: false,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isRemote
                            ? '远程订阅 · $updatedLabel'
                            : '本地配置 · $updatedLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodySmall,
                      ),
                    ),
                    if (onRefresh != null)
                      IconButton(
                        tooltip: '刷新订阅',
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        onPressed: busy ? null : onRefresh,
                      ),
                    IconButton(
                      tooltip: '删除配置',
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      onPressed: busy ? null : onDelete,
                    ),
                  ],
                ),
                if (info != null && info.total > 0) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 4,
                      child: LinearProgressIndicator(
                        value: info.ratio,
                        backgroundColor: colors.panelSubtle,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          info.ratio > 0.9
                              ? colors.bad
                              : info.ratio > 0.75
                              ? colors.warn
                              : colors.accent,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_formatQuota(info.used)} / ${_formatQuota(info.total)}',
                        style: Desk.mono.copyWith(
                          fontSize: 11,
                          color: colors.muted,
                        ),
                      ),
                      Text(
                        _formatExpire(info.expire),
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.subtle,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Dropdown extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.value,
    required this.choices,
    required this.changed,
    this.showLabel = true,
  });
  final String label;
  final String value;
  final Map<String, String> choices;
  final bool showLabel;
  final ValueChanged<String>? changed;

  @override
  Widget build(BuildContext context) => Semantics(
    label: showLabel ? null : label,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      style: Theme.of(context).textTheme.bodyMedium,
      isExpanded: true,
      isDense: true,
      decoration: InputDecoration(labelText: showLabel ? label : null),
      items: [
        for (final entry in choices.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: changed == null
          ? null
          : (value) {
              if (value != null) changed!(value);
            },
    ),
  );
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.rule,
    required this.number,
    required this.busy,
    required this.compact,
    required this.edited,
    required this.up,
    required this.down,
    required this.delete,
    required this.divider,
    super.key,
  });
  final Rule rule;
  final int number;
  final bool busy, compact, divider;
  final VoidCallback edited, delete;
  final VoidCallback? up, down;

  @override
  Widget build(BuildContext context) {
    final match = _Dropdown(
      label: '第 $number 条规则的匹配方式',
      showLabel: false,
      value: rule.match,
      choices: matchLabels,
      changed: busy
          ? null
          : (value) {
              rule.match = value;
              edited();
            },
    );
    final value = Semantics(
      label: '第 $number 条规则的匹配值',
      child: TextFormField(
        initialValue: rule.value,
        readOnly: busy,
        style: Desk.mono,
        decoration: InputDecoration(
          hintText: rule.match == 'ip_cidr' ? '192.0.2.0/24' : 'example.com',
        ),
        onChanged: (value) {
          rule.value = value;
          edited();
        },
      ),
    );
    final action = _Dropdown(
      label: '第 $number 条规则的动作',
      showLabel: false,
      value: rule.action,
      choices: actionLabels,
      changed: busy
          ? null
          : (value) {
              rule.action = value;
              edited();
            },
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '上移第 $number 条',
          icon: const Icon(Icons.arrow_upward_rounded, size: 16),
          onPressed: busy ? null : up,
        ),
        IconButton(
          tooltip: '下移第 $number 条',
          icon: const Icon(Icons.arrow_downward_rounded, size: 16),
          onPressed: busy ? null : down,
        ),
        IconButton(
          tooltip: '删除第 $number 条',
          icon: const Icon(Icons.delete_outline_rounded, size: 16),
          onPressed: busy ? null : delete,
        ),
      ],
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: compact
              ? Column(
                  children: [
                    value,
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: match),
                        const SizedBox(width: 6),
                        Expanded(child: action),
                        controls,
                      ],
                    ),
                  ],
                )
              : Row(
                  children: [
                    SizedBox(width: 118, child: match),
                    const SizedBox(width: 8),
                    Expanded(child: value),
                    const SizedBox(width: 8),
                    SizedBox(width: 100, child: action),
                    const SizedBox(width: 4),
                    controls,
                  ],
                ),
        ),
        if (divider) const Divider(),
      ],
    );
  }
}
