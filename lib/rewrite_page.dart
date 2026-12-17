import 'editor_draft.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'theme.dart';

/// FlClash-inspired URL Rewrite, Header Rewrite, Map Local, MITM & Script manager
/// synced live to AvenRoute's `/rewrite` API.
class RewritePage extends StatefulWidget {
  const RewritePage(this.model, {super.key});
  final AppModel model;

  @override
  State<RewritePage> createState() => _RewritePageState();
}

class _RewritePageState extends State<RewritePage> {
  int _section =
      0; // 0: URL Rewrite, 1: Header, 2: Map Local, 3: MITM, 4: Script
  EditorDraft? _hosts;
  late final TextEditingController _mitmHostsCtrl;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    final mitm = (model.rewriteConfig['mitm'] as Map?) ?? const {};
    final hosts = ((mitm['hostnames'] as List?) ?? const []).join(', ');
    _mitmHostsCtrl = TextEditingController(text: hosts);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        _hosts = await EditorDraft.open(context, 'mitm', [_mitmHostsCtrl]);
      }
    });
  }

  @override
  void dispose() {
    _hosts?.close();
    _mitmHostsCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _cloneCfg() {
    return {
      'enabled': model.rewriteConfig['enabled'] == true,
      'url_rewrites': List<Map<String, dynamic>>.from(
        ((model.rewriteConfig['url_rewrites'] as List?) ?? const []).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      ),
      'header_rewrites': List<Map<String, dynamic>>.from(
        ((model.rewriteConfig['header_rewrites'] as List?) ?? const []).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      ),
      'map_locals': List<Map<String, dynamic>>.from(
        ((model.rewriteConfig['map_locals'] as List?) ?? const []).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      ),
      'scripts': List<Map<String, dynamic>>.from(
        ((model.rewriteConfig['scripts'] as List?) ?? const []).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      ),
      'mitm': Map<String, dynamic>.from(
        (model.rewriteConfig['mitm'] as Map?) ??
            const {
              'enabled': false,
              'hostnames': <String>[],
              'skip_server_cert_verify': false,
            },
      ),
    };
  }

  Future<bool> _saveCfg(Map<String, dynamic> next) async {
    final ok = await model.updateRewriteConfig(next);
    if (mounted) setState(() {});
    return ok;
  }

  Future<void> _addRuleDialog() async {
    final pCtrl = TextEditingController();
    final rCtrl = TextEditingController();
    final extraCtrl = TextEditingController();
    var mode = _section == 0
        ? '302'
        : _section == 1
        ? 'request'
        : 'http-request';

    final kind = TextEditingController(text: mode);
    final draft = await EditorDraft.open(context, 'rewrite-$_section', [
      pCtrl,
      rCtrl,
      extraCtrl,
      kind,
    ]);
    if (!mounted) return;
    mode = kind.text;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(switch (_section) {
            0 => '新增 URL Rewrite',
            1 => '新增 Header Rewrite',
            2 => '新增 Map Local',
            _ => '新增 Script 脚本钩子',
          }),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: pCtrl,
                  decoration: const InputDecoration(
                    labelText: '匹配正则（URL Pattern）',
                    hintText: r'^https?://example\.com/old',
                  ),
                ),
                const SizedBox(height: 10),
                if (_section == 0) ...[
                  TextField(
                    controller: rCtrl,
                    decoration: const InputDecoration(
                      labelText: '目标地址（Replacement）',
                      hintText: 'https://example.com/new',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: const InputDecoration(labelText: '动作模式'),
                    items: const [
                      DropdownMenuItem(value: '302', child: Text('302 临时重定向')),
                      DropdownMenuItem(
                        value: '307',
                        child: Text('307 保持方法重定向'),
                      ),
                      DropdownMenuItem(
                        value: 'reject',
                        child: Text('Reject 直接拦截 (403)'),
                      ),
                    ],
                    onChanged: (v) => setD(() => kind.text = mode = v ?? '302'),
                  ),
                ] else if (_section == 1) ...[
                  TextField(
                    controller: rCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Header 名称',
                      hintText: 'User-Agent',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: extraCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Header 值（留空则删除）',
                      hintText: 'Kazenlo/0.3.6',
                    ),
                  ),
                ] else if (_section == 2) ...[
                  TextField(
                    controller: rCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Content-Type',
                      hintText: 'application/json; charset=utf-8',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: extraCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: '本地返回内容（Body）',
                      hintText: '{"ok": true}',
                    ),
                  ),
                ] else ...[
                  TextField(
                    controller: rCtrl,
                    decoration: const InputDecoration(
                      labelText: '脚本名称',
                      hintText: 'auto-checkin',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: extraCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: '脚本内容 / 逻辑',
                      hintText: '// http-request / http-response hook',
                    ),
                  ),
                ],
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
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
    draft.close(discard: ok == false);
    if (ok != true || pCtrl.text.trim().isEmpty) return;
    final next = _cloneCfg();
    final id = 'r-${DateTime.now().millisecondsSinceEpoch}';
    if (_section == 0) {
      (next['url_rewrites'] as List).add({
        'id': id,
        'pattern': pCtrl.text.trim(),
        'replacement': rCtrl.text.trim(),
        'mode': mode,
        'enabled': true,
      });
    } else if (_section == 1) {
      (next['header_rewrites'] as List).add({
        'id': id,
        'pattern': pCtrl.text.trim(),
        'header': rCtrl.text.trim(),
        'value': extraCtrl.text,
        'scope': 'request',
        'action': extraCtrl.text.isEmpty ? 'delete' : 'set',
        'enabled': true,
      });
    } else if (_section == 2) {
      (next['map_locals'] as List).add({
        'id': id,
        'pattern': pCtrl.text.trim(),
        'status': 200,
        'content_type': rCtrl.text.trim().isEmpty
            ? 'application/json; charset=utf-8'
            : rCtrl.text.trim(),
        'body': extraCtrl.text,
        'enabled': true,
      });
    } else {
      (next['scripts'] as List).add({
        'id': id,
        'name': rCtrl.text.trim().isEmpty ? '脚本' : rCtrl.text.trim(),
        'hook_type': mode,
        'pattern': pCtrl.text.trim(),
        'script': extraCtrl.text,
        'enabled': true,
      });
    }
    if (await _saveCfg(next)) await draft.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final cfg = _cloneCfg();
    final masterOn = cfg['enabled'] == true;
    final mitm = cfg['mitm'] as Map<String, dynamic>;

    final tabs = const ['URL 重写', 'Header', 'Map Local', 'MITM', '脚本'];
    final listKey = switch (_section) {
      0 => 'url_rewrites',
      1 => 'header_rewrites',
      2 => 'map_locals',
      _ => 'scripts',
    };
    final items = _section == 3
        ? const <Map<String, dynamic>>[]
        : (cfg[listKey] as List).cast<Map<String, dynamic>>();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 104,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Panel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '重写 · Map Local · MITM · 脚本',
                              style: theme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '支持 URL Rewrite / Header Rewrite / Map Local / MITM / Script',
                              style: theme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Switch.adaptive(
                        value: masterOn,
                        onChanged: (v) {
                          cfg['enabled'] = v;
                          unawaited(_saveCfg(cfg));
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < tabs.length; i++) ...[
                          ChoiceChip(
                            label: Text(tabs[i]),
                            selected: _section == i,
                            onSelected: (_) => setState(() => _section = i),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (_section == 3)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('启用 MITM HTTPS 解密', style: theme.titleSmall),
                              Text('按域名白名单拦截解密并应用重写规则', style: theme.bodySmall),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: mitm['enabled'] == true,
                          onChanged: (v) {
                            mitm['enabled'] = v;
                            unawaited(_saveCfg(cfg));
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _mitmHostsCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'MITM 域名匹配（逗号分隔，支持通配符 *）',
                        hintText: '*.example.com, api.test.com',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: () async {
                          final original = _mitmHostsCtrl.text;
                          mitm['hostnames'] = _mitmHostsCtrl.text
                              .split(RegExp(r'[,\n]'))
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList();
                          if (await _saveCfg(cfg) &&
                              mounted &&
                              original == _mitmHostsCtrl.text) {
                            await _hosts?.clear();
                          }
                        },
                        child: const Text('保存 MITM 域名'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            Row(
              children: [
                Text(
                  '${tabs[_section]}（${items.length} 条）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.inkSecondary,
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _addRuleDialog,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('新增规则'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (items.isEmpty)
              Panel(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '暂无 ${tabs[_section]} 规则，点击右上角「新增规则」立即添加并同步到常驻内核。',
                    textAlign: TextAlign.center,
                    style: theme.bodySmall,
                  ),
                ),
              )
            else
              for (var idx = 0; idx < items.length; idx++) ...[
                Panel(
                  child: ListTile(
                    title: Text(
                      (items[idx]['name'] ?? items[idx]['pattern'] ?? '')
                          .toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                    subtitle: Text(
                      switch (_section) {
                        0 =>
                          '${items[idx]['mode']} → ${items[idx]['replacement']}',
                        1 =>
                          '${items[idx]['action']} ${items[idx]['header']}: ${items[idx]['value']}',
                        2 =>
                          'HTTP ${items[idx]['status']} · ${items[idx]['content_type']}',
                        _ =>
                          '${items[idx]['hook_type']} · ${items[idx]['pattern']}',
                      },
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.bodySmall,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch.adaptive(
                          value: items[idx]['enabled'] != false,
                          onChanged: (v) {
                            items[idx]['enabled'] = v;
                            unawaited(_saveCfg(cfg));
                          },
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colors.bad,
                          ),
                          onPressed: () {
                            items.removeAt(idx);
                            unawaited(_saveCfg(cfg));
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
          ],
        ],
      ),
    );
  }
}
