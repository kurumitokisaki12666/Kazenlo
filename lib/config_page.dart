import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'app_model.dart';
import 'config.dart';
import 'main.dart' show Destination;
import 'native.dart';
import 'theme.dart';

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
  var _showEditor = false;
  String? _fileMessage;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _raw = TextEditingController(text: model.draft.text);
    _syncParsed(model.draft.text);
  }

  @override
  void didUpdateWidget(covariant ConfigPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_raw.text != model.draft.text) {
      _raw.text = model.draft.text;
      _syncParsed(model.draft.text);
    }
  }

  void _syncParsed(String text) {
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
    _raw.dispose();
    _subUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _importSubscriptionFromBar() async {
    final url = _subUrlCtrl.text.trim();
    if (url.isEmpty) {
      setState(() => _fileMessage = '请输入订阅链接 URL（http:// 或 https://）。');
      return;
    }
    setState(() => _fileMessage = null);
    await model.importSubscriptionUrl(url, applyNow: true);
    if (mounted && model.applyFailure == null) {
      _subUrlCtrl.clear();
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
                '支持多行粘贴 vless://、vmess://、trojan://、ss://、hysteria2://、tuic://、socks5://，或 Base64 订阅内容 / Mihomo YAML。',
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
      await model.importNodes(raw, applyNow: true);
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
      _showEditor = true;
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
    return iso.substring(0, 16).replaceFirst('T', ' ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = Desk.of(context);
    final config = _table;
    final summary = _yamlSummary;
    final notice = _fileMessage ?? model.configurationMessage;
    final error =
        notice != null && (notice.contains('失败') || notice.contains('无法'));

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageTitle('配置'),
          const SizedBox(height: 18),
          // Clash Verge Rev style top subscription URL import bar
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _subUrlCtrl,
                          enabled: !model.busy,
                          style: Desk.mono,
                          onSubmitted: (_) => _importSubscriptionFromBar(),
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: '订阅链接 URL',
                            hintText:
                                '粘贴 Clash / Mihomo YAML 或 Base64 订阅链接，点击右侧导入',
                            prefixIcon: Icon(
                              Icons.cloud_download_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: model.busy
                            ? null
                            : _importSubscriptionFromBar,
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const Text('导入'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: model.busy ? null : _showLinksDialog,
                        icon: const Icon(Icons.add_link_rounded, size: 17),
                        label: const Text('粘贴节点链接'),
                      ),
                      OutlinedButton.icon(
                        onPressed: model.busy ? null : _importLocalFile,
                        icon: const Icon(Icons.file_open_outlined, size: 17),
                        label: const Text('导入本地 YAML / TOML'),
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
                ],
              ),
            ),
          ),
          if (notice != null) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: SelectableText(
                notice,
                style: theme.bodySmall?.copyWith(
                  color: error ? colors.bad : colors.ink,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          // Saved profiles / subscriptions list
          Row(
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
                TextButton.icon(
                  onPressed: () => widget.visit(Destination.proxies),
                  icon: const Icon(Icons.hub_outlined, size: 16),
                  label: const Text('前往代理页选节点'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (model.profiles.isEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  '还没有保存的订阅或配置文件。请在上方输入框粘贴机场订阅链接，或点击「导入本地 YAML / TOML」。',
                  style: theme.bodySmall,
                ),
              ),
            )
          else
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final item in model.profiles)
                  _ProfileCard(
                    profile: item,
                    active: item.id == model.activeProfileId,
                    busy: model.busy,
                    updatedLabel: _formatUpdated(item.updatedAt),
                    onSelect: () => model.switchProfile(item.id),
                    onRefresh: item.sourceUrl == null
                        ? null
                        : () => model.refreshProfile(item.id),
                    onEdit: () {
                      setState(() => _showEditor = true);
                      if (item.id != model.activeProfileId) {
                        model.switchProfile(item.id);
                      }
                    },
                    onDelete: () => model.deleteProfile(item.id),
                  ),
              ],
            ),
          const SizedBox(height: 22),
          // Current active config summary + expandable raw editor
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                header: true,
                child: Text(
                  '当前配置编辑 · ${model.draft.name}',
                  style: theme.titleMedium,
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _showEditor = !_showEditor),
                    icon: Icon(
                      _showEditor ? Icons.expand_less : Icons.code_rounded,
                      size: 17,
                    ),
                    label: Text(_showEditor ? '收起编辑器' : '编辑源码'),
                  ),
                  OutlinedButton(
                    onPressed: model.busy ? null : _export,
                    child: const Text('导出'),
                  ),
                  OutlinedButton(
                    onPressed: model.busy || !model.dirty ? null : model.save,
                    child: const Text('保存'),
                  ),
                  FilledButton(
                    onPressed: model.busy || !model.unapplied
                        ? null
                        : model.apply,
                    child: const Text('校验并应用'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  model.dirty ? '草稿未保存' : '已保存',
                  style: theme.bodySmall?.copyWith(
                    color: model.dirty ? colors.warn : colors.muted,
                  ),
                ),
                Text(
                  model.unapplied ? '未应用 · 当前运行 ${model.applied.name}' : '已应用',
                  style: theme.bodySmall?.copyWith(
                    color: model.unapplied ? colors.warn : colors.muted,
                  ),
                ),
                if (summary != null) ...[
                  Text(
                    summary.mixedPort == 0
                        ? 'Mixed 端口见概览'
                        : 'Mixed：${summary.mixedPort}',
                    style: theme.bodySmall,
                  ),
                  Text('节点：${summary.proxyCount}', style: theme.bodySmall),
                  Text('策略组：${summary.groupCount}', style: theme.bodySmall),
                  Text('规则：${summary.ruleCount}', style: theme.bodySmall),
                ],
              ],
            ),
          ),
          if (_showEditor) ...[
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('TOML 规则表格')),
                  ButtonSegment(value: true, label: Text('YAML / TOML 原文')),
                ],
                selected: {_source},
                showSelectedIcon: false,
                onSelectionChanged: model.busy
                    ? null
                    : (values) => _selectSource(values.single),
              ),
            ),
            const SizedBox(height: 12),
            if (_source) ...[
              TextField(
                controller: _raw,
                readOnly: model.busy,
                onChanged: (text) {
                  _table = null;
                  _fileMessage = null;
                  try {
                    final parsed = ParsedConfig.fromMap(
                      model.native.parse(text),
                    );
                    _yamlSummary = parsed.isYaml ? parsed : null;
                  } catch (_) {
                    _yamlSummary = null;
                  }
                  model.edit(text);
                },
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: '配置原文（支持 Mihomo YAML 与 Legacy TOML）',
                  alignLabelWithHint: true,
                ),
                style: Desk.mono,
                minLines: 14,
                maxLines: 22,
              ),
            ] else if (config != null) ...[
              KeyedSubtree(
                key: ValueKey(_editorGeneration),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth >= 650
                            ? (constraints.maxWidth - 24) / 3
                            : constraints.maxWidth >= 420
                            ? (constraints.maxWidth - 12) / 2
                            : constraints.maxWidth;
                        return Wrap(
                          spacing: 12,
                          runSpacing: 13,
                          children: [
                            SizedBox(
                              width: width,
                              child: TextFormField(
                                initialValue: config.socks,
                                readOnly: model.busy,
                                style: Desk.mono,
                                decoration: const InputDecoration(
                                  labelText: 'SOCKS5 监听地址',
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
                                  labelText: 'HTTP CONNECT 监听地址',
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
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 14,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text('分流规则', style: theme.titleMedium),
                            ),
                            Text('从上到下匹配，第一条命中的规则生效。', style: theme.bodySmall),
                          ],
                        ),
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
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('添加规则'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 9),
                    _ruleTable(config),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _ruleTable(RuleTable config) {
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 550;
        return Panel(
          child: Column(
            children: [
              if (!compact) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 127,
                        child: Text('匹配方式', style: theme.bodySmall),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text('匹配值', style: theme.bodySmall)),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 112,
                        child: Text('动作', style: theme.bodySmall),
                      ),
                      const SizedBox(width: 119),
                    ],
                  ),
                ),
                const Divider(),
              ],
              if (config.rules.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('没有分流规则，将使用默认动作。'),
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
    required this.active,
    required this.busy,
    required this.updatedLabel,
    required this.onSelect,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
  });

  final StoredProfile profile;
  final bool active;
  final bool busy;
  final String updatedLabel;
  final VoidCallback onSelect;
  final VoidCallback? onRefresh;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final isRemote = profile.sourceUrl != null;

    return InkWell(
      onTap: busy ? null : onSelect,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 280,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: active ? colors.selection : colors.panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? colors.accent : colors.line,
            width: active ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isRemote
                      ? Icons.cloud_done_outlined
                      : Icons.description_outlined,
                  size: 18,
                  color: active ? colors.accent : colors.muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.ink,
                    ),
                  ),
                ),
                if (active)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '使用中',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.accent,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              isRemote ? '远程订阅 · 更新于 $updatedLabel' : '本地配置 · $updatedLabel',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.bodySmall,
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (onRefresh != null)
                  IconButton(
                    tooltip: '刷新订阅',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: busy ? null : onRefresh,
                  ),
                IconButton(
                  tooltip: '编辑源码',
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  onPressed: busy ? null : onEdit,
                ),
                IconButton(
                  tooltip: '删除配置',
                  icon: const Icon(Icons.delete_outline, size: 17),
                  onPressed: busy ? null : onDelete,
                ),
              ],
            ),
          ],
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
          icon: const Icon(Icons.arrow_upward, size: 17),
          onPressed: busy ? null : up,
        ),
        IconButton(
          tooltip: '下移第 $number 条',
          icon: const Icon(Icons.arrow_downward, size: 17),
          onPressed: busy ? null : down,
        ),
        IconButton(
          tooltip: '删除第 $number 条',
          icon: const Icon(Icons.delete_outline, size: 17),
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
                    SizedBox(width: 127, child: match),
                    const SizedBox(width: 10),
                    Expanded(child: value),
                    const SizedBox(width: 10),
                    SizedBox(width: 112, child: action),
                    const SizedBox(width: 5),
                    controls,
                  ],
                ),
        ),
        if (divider) const Divider(),
      ],
    );
  }
}
