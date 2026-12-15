import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'clash_api.dart';
import 'theme.dart';

class RulesPage extends StatefulWidget {
  const RulesPage(this.model, {super.key});
  final AppModel model;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '443');
  final _searchCtrl = TextEditingController();
  String _network = 'tcp';
  String _filter = 'all';
  bool _diagnosing = false;
  bool _loadingRules = false;
  RuleDiagnoseResult? _diagResult;
  String? _diagError;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    if (model.running && model.rulesSnapshot == null) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loadingRules || !model.running) return;
    setState(() => _loadingRules = true);
    try {
      await model.refreshRules();
    } finally {
      if (mounted) setState(() => _loadingRules = false);
    }
  }

  Future<void> _runDiagnose() async {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) {
      setState(() {
        _diagError = '请输入要诊断的域名或 IP（例如 openai.com 或 1.1.1.1）。';
        _diagResult = null;
      });
      return;
    }
    final port = int.tryParse(_portCtrl.text.trim()) ?? 443;
    setState(() {
      _diagnosing = true;
      _diagError = null;
    });
    try {
      if (model.rulesSnapshot == null) {
        await model.refreshRules();
      }
      final res = await model.diagnoseRule(
        host,
        port: port.clamp(1, 65535),
        network: _network,
      );
      if (mounted) {
        setState(() {
          _diagResult = res;
          _diagError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _diagResult = null;
          _diagError = error is FormatException ? error.message : '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _diagnosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final snap = model.rulesSnapshot;
    final query = _searchCtrl.text.trim().toLowerCase();

    final filtered = <RuleEntry>[
      if (snap != null)
        for (final rule in snap.rules)
          if ((_filter == 'all' ||
                  (_filter == 'active' && rule.active) ||
                  (_filter == 'inactive' && !rule.active)) &&
              (query.isEmpty ||
                  rule.type.toLowerCase().contains(query) ||
                  rule.payload.toLowerCase().contains(query) ||
                  rule.proxy.toLowerCase().contains(query)))
            rule,
    ];

    RuleEntry? matchedRule;
    if (_diagResult != null && _diagResult!.index > 0 && snap != null) {
      for (final r in snap.rules) {
        if (r.index == _diagResult!.index) {
          matchedRule = r;
          break;
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Card 1: Rule Hit Diagnostics (GET /rules/diagnose)
        Panel(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.troubleshoot_rounded,
                          size: 18,
                          color: colors.accent,
                        ),
                        const SizedBox(width: 8),
                        Text('域名规则命中诊断', style: theme.titleMedium),
                      ],
                    ),
                    BadgeChip(
                      '实时内核判定',
                      color: colors.muted,
                      mono: false,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, box) {
                    final hostField = TextField(
                      controller: _hostCtrl,
                      enabled: model.running && !_diagnosing,
                      style: Desk.mono.copyWith(fontSize: 12.5),
                      onSubmitted: (_) => unawaited(_runDiagnose()),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '输入域名或 IP，如 github.com、1.1.1.1…',
                        prefixIcon: Icon(
                          Icons.travel_explore_rounded,
                          size: 17,
                          color: colors.subtle,
                        ),
                      ),
                    );
                    final portField = SizedBox(
                      width: 84,
                      child: TextField(
                        controller: _portCtrl,
                        enabled: model.running && !_diagnosing,
                        style: Desk.mono.copyWith(fontSize: 12.5),
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: '端口',
                        ),
                      ),
                    );
                    final protoToggle = SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'tcp', label: Text('TCP')),
                        ButtonSegment(value: 'udp', label: Text('UDP')),
                      ],
                      selected: {_network},
                      showSelectedIcon: false,
                      onSelectionChanged: model.running && !_diagnosing
                          ? (v) => setState(() => _network = v.single)
                          : null,
                    );
                    final testBtn = FilledButton(
                      onPressed: model.running && !_diagnosing
                          ? () => unawaited(_runDiagnose())
                          : null,
                      child: Text(_diagnosing ? '诊断中…' : '测试命中'),
                    );

                    if (box.maxWidth >= 600) {
                      return Row(
                        children: [
                          Expanded(child: hostField),
                          const SizedBox(width: 8),
                          portField,
                          const SizedBox(width: 8),
                          protoToggle,
                          const SizedBox(width: 8),
                          testBtn,
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        hostField,
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [portField, protoToggle, testBtn],
                        ),
                      ],
                    );
                  },
                ),
                if (_diagError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _diagError!,
                    style: theme.bodySmall?.copyWith(color: colors.bad),
                  ),
                ],
                if (_diagResult != null) ...[
                  const SizedBox(height: 12),
                  Panel(
                    subtle: true,
                    borderRadius: 12,
                    borderColor: colors.accent.withValues(alpha: 0.25),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          BadgeChip(
                            _diagResult!.index > 0
                                ? '命中 #${_diagResult!.index}'
                                : '默认模式判定',
                            color: colors.accent,
                            background: colors.selection,
                            borderColor: Colors.transparent,
                          ),
                          Text(
                            '${_diagResult!.host}:${_diagResult!.port} (${_diagResult!.network.toUpperCase()})',
                            style: Desk.mono.copyWith(
                              fontSize: 12.5,
                              color: colors.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 14,
                            color: colors.subtle,
                          ),
                          BadgeChip(
                            _diagResult!.target,
                            color: _diagResult!.target == 'REJECT'
                                ? colors.bad
                                : _diagResult!.target == 'DIRECT'
                                ? colors.good
                                : colors.accent,
                            mono: false,
                          ),
                          if (matchedRule != null)
                            Text(
                              '${matchedRule.type}${matchedRule.payload.isEmpty ? "" : ", ${matchedRule.payload}"}',
                              style: Desk.mono.copyWith(
                                fontSize: 11.5,
                                color: colors.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 14),

        // Card 2: Active Rules Inspector (GET /rules)
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 104),
            child: Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('当前生效规则', style: theme.titleMedium),
                            if (snap != null) ...[
                              BadgeChip('共 ${snap.total} 条'),
                              BadgeChip(
                                '生效 ${snap.active}',
                                color: colors.good,
                              ),
                              if (snap.inactive > 0)
                                BadgeChip(
                                  '未生效 ${snap.inactive}',
                                  color: colors.warn,
                                ),
                            ],
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 210,
                              child: TextField(
                                controller: _searchCtrl,
                                onChanged: (_) => setState(() {}),
                                style: Desk.mono.copyWith(fontSize: 12),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: '搜索规则 / 域名 / 策略…',
                                  prefixIcon: Icon(
                                    Icons.search_rounded,
                                    size: 16,
                                    color: colors.subtle,
                                  ),
                                ),
                              ),
                            ),
                            SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(value: 'all', label: Text('全部')),
                                ButtonSegment(
                                  value: 'active',
                                  label: Text('生效'),
                                ),
                                ButtonSegment(
                                  value: 'inactive',
                                  label: Text('忽略'),
                                ),
                              ],
                              selected: {_filter},
                              showSelectedIcon: false,
                              onSelectionChanged: (v) =>
                                  setState(() => _filter = v.single),
                            ),
                            OutlinedButton.icon(
                              onPressed: model.running && !_loadingRules
                                  ? () => unawaited(_refresh())
                                  : null,
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: Text(_loadingRules ? '读取中…' : '刷新'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: !model.running
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                '内核未运行。启动 AvenRoute 后即可查看实时分流规则并进行域名命中诊断。',
                                style: theme.bodySmall,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : snap == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: OutlinedButton.icon(
                                onPressed: _loadingRules
                                    ? null
                                    : () => unawaited(_refresh()),
                                icon: const Icon(
                                  Icons.download_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  _loadingRules ? '正在读取内核规则…' : '加载当前生效规则',
                                ),
                              ),
                            ),
                          )
                        : filtered.isEmpty
                        ? Center(
                            child: Text(
                              '没有匹配当前筛选条件的规则。',
                              style: theme.bodySmall,
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                Divider(height: 1, color: colors.line),
                            itemBuilder: (context, idx) {
                              final rule = filtered[idx];
                              final targetColor = rule.proxy == 'REJECT'
                                  ? colors.bad
                                  : rule.proxy == 'DIRECT'
                                  ? colors.good
                                  : colors.accent;
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 44,
                                      child: Text(
                                        '#${rule.index}',
                                        style: Desk.mono.copyWith(
                                          fontSize: 11.5,
                                          color: colors.subtle,
                                        ),
                                      ),
                                    ),
                                    BadgeChip(
                                      rule.type,
                                      color: rule.active
                                          ? colors.inkSecondary
                                          : colors.warn,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rule.payload.isEmpty
                                                ? '(全匹配)'
                                                : rule.payload,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Desk.mono.copyWith(
                                              fontSize: 12.5,
                                              color: rule.active
                                                  ? colors.ink
                                                  : colors.muted,
                                            ),
                                          ),
                                          if (!rule.active &&
                                              rule.reason != null)
                                            Text(
                                              rule.reason!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: colors.warn,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    BadgeChip(
                                      rule.proxy,
                                      color: targetColor,
                                      mono: false,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
