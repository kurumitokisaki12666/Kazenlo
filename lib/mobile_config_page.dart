import 'editor_draft.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'design/glass.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'android_bridge.dart';
import 'app_model.dart';
import 'config.dart';
import 'main.dart' show Destination;
import 'theme.dart';

/// FlClash-style Android Profiles Manager:
/// - Clean header with "+ 添加配置" bottom sheet (URL / Node Links / Local File / Blank YAML)
/// - Crisp profile cards with traffic usage progress bar & expiry date
/// - Full "编辑订阅" modal (edit Name, Subscription URL, or open full-screen YAML editor)
/// - Instant QR Code share modal (`qr_flutter`) with one-tap copy URL
class MobileConfigPage extends StatefulWidget {
  const MobileConfigPage(this.model, this.visit, {super.key});
  final AppModel model;
  final void Function(Destination) visit;

  @override
  State<MobileConfigPage> createState() => _MobileConfigPageState();
}

class _MobileConfigPageState extends State<MobileConfigPage> {
  AppModel get model => widget.model;

  static String _formatUpdated(String? iso) {
    if (iso == null || iso.length < 16) return '刚刚';
    return iso.substring(5, 16).replaceFirst('T', ' ');
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _showAddProfileSheet() async {
    final colors = Desk.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.panelSolid,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: colors.lineStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Text(
                '添加配置',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
              const SizedBox(height: 12),
              _SheetActionTile(
                icon: Icons.cloud_download_outlined,
                title: '从链接导入订阅',
                subtitle: '支持 Clash / Mihomo YAML、Base64 及裸域名链接',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_showImportUrlDialog());
                },
              ),
              const SizedBox(height: 8),
              _SheetActionTile(
                icon: Icons.link_rounded,
                title: '粘贴节点分享链接',
                subtitle: '支持 ss:// vless:// trojan:// hysteria2:// 批量导入',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_showPasteNodesDialog());
                },
              ),
              const SizedBox(height: 8),
              _SheetActionTile(
                icon: Icons.folder_open_rounded,
                title: '导入本地配置文件',
                subtitle: '从手机存储选择 .yaml / .yml / .toml 文件',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_importLocalFile());
                },
              ),
              const SizedBox(height: 8),
              _SheetActionTile(
                icon: Icons.note_add_outlined,
                title: '新建空白 YAML 配置',
                subtitle: '从标准模板创建并手动编辑',
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_openRawEditor(model.exampleYaml));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showImportUrlDialog() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final draft = await EditorDraft.open(context, 'subscription', [
      urlCtrl,
      nameCtrl,
    ]);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入订阅链接'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: '配置名称（可选）',
                hintText: '留空自动使用域名',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              autofocus: true,
              maxLines: 3,
              minLines: 1,
              style: Desk.mono.copyWith(fontSize: 12.5),
              decoration: const InputDecoration(
                labelText: '订阅链接 URL',
                hintText: 'https://... 或直接粘贴机场链接',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导入并应用'),
          ),
        ],
      ),
    );
    draft.close(discard: ok == false);
    final url = urlCtrl.text.trim();
    final customName = nameCtrl.text.trim();
    urlCtrl.dispose();
    nameCtrl.dispose();
    if (ok == true && url.isNotEmpty) {
      final okToClear = await model.importSubscriptionUrl(
        url,
        customName: customName.isEmpty ? null : customName,
        applyNow: true,
      );
      if (okToClear && model.applyFailure == null) await draft.clear();
    }
  }

  Future<void> _showPasteNodesDialog() async {
    final ctrl = TextEditingController();
    final draft = await EditorDraft.open(context, 'nodes', [ctrl]);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('粘贴节点链接'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 7,
          style: Desk.mono.copyWith(fontSize: 12),
          decoration: const InputDecoration(hintText: '一行一条节点链接或整段 Base64…'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    draft.close(discard: ok == false);
    final raw = ctrl.text.trim();
    ctrl.dispose();
    if (ok == true && raw.isNotEmpty) {
      final okToClear = await model.importNodes(raw, applyNow: true);
      if (okToClear && model.applyFailure == null) await draft.clear();
    }
  }

  Future<void> _importLocalFile() async {
    final picked = await AndroidBridge.pickOpenFileText();
    if (picked == null) return;
    final name = picked['name'] ?? 'imported.yaml';
    final text = picked['text'] ?? '';
    if (text.trim().isEmpty) return;
    await model.importNodes(text, profileName: name, applyNow: true);
  }

  Future<void> _showEditProfileDialog(StoredProfile item) async {
    final nameCtrl = TextEditingController(text: item.name);
    final urlCtrl = TextEditingController(text: item.sourceUrl ?? '');
    final draft = await EditorDraft.open(context, 'meta-${item.id}', [
      nameCtrl,
      urlCtrl,
    ]);
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑订阅'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: '配置名称',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              maxLines: 3,
              minLines: 1,
              style: Desk.mono.copyWith(fontSize: 12),
              decoration: const InputDecoration(
                labelText: '订阅链接 URL',
                hintText: '留空表示为本地配置',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'yaml'),
              icon: const Icon(Icons.code_rounded, size: 16),
              label: const Text('编辑原始 YAML 内容'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    draft.close(discard: action == 'cancel');
    final nextName = nameCtrl.text.trim();
    final nextUrl = urlCtrl.text.trim();
    nameCtrl.dispose();
    urlCtrl.dispose();
    if (action == 'save') {
      final okToClear = await model.updateProfileMetadata(
        item.id,
        name: nextName,
        sourceUrl: nextUrl,
      );
      if (okToClear) await draft.clear();
    } else if (action == 'yaml') {
      if (model.activeProfileId != item.id) {
        await model.switchProfile(item.id);
      }
      if (mounted &&
          !model.busy &&
          model.activeProfileId == item.id &&
          model.applyFailure == null) {
        await _openRawEditor(item.toProfile(), id: item.id);
      }
    }
  }

  Future<void> _showQrShareDialog(StoredProfile item) async {
    final shareText = (item.sourceUrl != null && item.sourceUrl!.isNotEmpty)
        ? item.sourceUrl!
        : item.text;
    final tooLong = !canShareQr(shareText);
    if (!tooLong) {
      final allow = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('显示完整配置二维码？'),
          content: const Text('二维码及复制内容可能包含订阅凭据。仅在私密环境向可信设备展示。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认显示'),
            ),
          ],
        ),
      );
      if (allow != true || !mounted) return;
    }
    final colors = Desk.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tooLong)
              Text(
                '内容超出二维码容量或编码失败，请改用私密文件导出。',
                style: TextStyle(fontSize: 13, color: colors.muted),
              )
            else ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: shareText,
                  version: QrVersions.auto,
                  errorStateBuilder: (_, _) => const Text('二维码编码失败'),
                  size: 210,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '二维码含完整内容，请勿公开',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Desk.mono.copyWith(fontSize: 11, color: colors.muted),
              ),
            ],
          ],
        ),
        actions: [
          if (tooLong)
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                try {
                  await AndroidBridge.saveFileText(
                    'private-config.txt',
                    shareText,
                  );
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('导出失败')));
                  }
                }
              },
              child: const Text('导出含凭据的私密文件'),
            ),
          if (!tooLong)
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: shareText));
                Navigator.pop(ctx);
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('复制链接'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _openRawEditor(Profile profile, {String? id}) async {
    final ctrl = TextEditingController(text: profile.text);
    final colors = Desk.of(context);
    final draft = await EditorDraft.open(context, 'yaml-$id', [ctrl]);
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: colors.canvas,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      tooltip: '放弃编辑',
                      icon: const Icon(Icons.close_rounded),
                    ),
                    Expanded(
                      child: Text(
                        '编辑 ${profile.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('保存并应用'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: TextField(
                    controller: ctrl,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: Desk.mono.copyWith(fontSize: 12),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.all(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    draft.close(discard: saved == false);
    final text = ctrl.text;
    ctrl.dispose();
    if (saved == true) {
      final bool okToClear;
      if (id != null) {
        okToClear = await model.saveEditor(id, profile, text);
      } else {
        model.edit(text);
        okToClear = await model.apply();
      }
      if (okToClear && model.applyFailure == null) await draft.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final notice = model.applyFailure ?? model.configurationMessage;
    final isErr =
        notice != null && (notice.contains('失败') || notice.contains('无法'));

    return CustomScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Text(
                  '配置',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(width: 8),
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
                    '${model.profiles.length} 份',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.muted,
                    ),
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: model.busy ? null : _showAddProfileSheet,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('添加配置'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (notice != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  gradient: GlassTokens.frost(colors.isDark),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isErr
                        ? colors.bad.withValues(alpha: 0.35)
                        : colors.good.withValues(alpha: 0.30),
                  ),
                ),
                child: Text(
                  notice,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isErr ? colors.bad : colors.inkSecondary,
                  ),
                ),
              ),
            ),
          ),
        if (model.profiles.isEmpty)
          SliverToBoxAdapter(
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 34,
                  horizontal: 20,
                ),
                child: Column(
                  children: [
                    Icon(Icons.layers_outlined, size: 38, color: colors.subtle),
                    const SizedBox(height: 10),
                    Text(
                      '暂无配置',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '可从订阅链接、节点或本地文件导入。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: colors.muted),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: model.busy ? null : _showAddProfileSheet,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('立即导入订阅'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverList.separated(
            itemCount: model.profiles.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final item = model.profiles[idx];
              final active = item.id == model.activeProfileId;
              final info = item.userinfo;
              final used = info?.used ?? 0;
              final total = info?.total ?? 0;
              final ratio = total > 0 ? (used / total).clamp(0.0, 1.0) : null;
              return Container(
                decoration: BoxDecoration(
                  gradient: GlassTokens.frost(colors.isDark),
                  borderRadius: BorderRadius.circular(GlassTokens.groupRadius),
                  border: Border.all(
                    color: active ? colors.accent : colors.line,
                    width: active ? 1.4 : 1.0,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(GlassTokens.groupRadius),
                  onTap: model.busy
                      ? null
                      : () => unawaited(model.switchProfile(item.id)),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              item.sourceUrl != null
                                  ? Icons.cloud_done_outlined
                                  : Icons.description_outlined,
                              size: 18,
                              color: active ? colors.accent : colors.muted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                model.maskSensitive(item.name),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: colors.ink,
                                ),
                              ),
                            ),
                            if (active)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '使用中',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: colors.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${item.sourceUrl != null ? "远程订阅" : "本地配置"} · 更新于 ${_formatUpdated(item.updatedAt)}',
                          style: TextStyle(fontSize: 11.5, color: colors.muted),
                        ),
                        if (ratio != null) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: ratio,
                              minHeight: 5,
                              backgroundColor: colors.panelSubtle,
                              color: ratio > 0.85 ? colors.warn : colors.accent,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '已用 ${_fmtBytes(used)} / ${_fmtBytes(total)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.muted,
                                  fontFeatures: Desk.tabular,
                                ),
                              ),
                              if (info?.expire != null)
                                Text(
                                  '到期 ${DateTime.fromMillisecondsSinceEpoch(info!.expire! * 1000).toIso8601String().substring(0, 10)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colors.subtle,
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        Divider(height: 1, color: colors.line),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _CardMiniBtn(
                              icon: Icons.edit_outlined,
                              label: '编辑',
                              onTap: () =>
                                  unawaited(_showEditProfileDialog(item)),
                            ),
                            _CardMiniBtn(
                              icon: Icons.qr_code_2_rounded,
                              label: '二维码',
                              onTap: () => unawaited(_showQrShareDialog(item)),
                            ),
                            if (item.sourceUrl != null)
                              _CardMiniBtn(
                                icon: Icons.refresh_rounded,
                                label: '更新',
                                onTap: model.busy
                                    ? null
                                    : () => unawaited(
                                        model.refreshProfile(item.id),
                                      ),
                              ),
                            _CardMiniBtn(
                              icon: Icons.delete_outline_rounded,
                              label: '删除',
                              danger: true,
                              onTap: model.busy
                                  ? null
                                  : () =>
                                        unawaited(model.deleteProfile(item.id)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        SliverPadding(padding: EdgeInsets.only(bottom: bottomInset + 108)),
      ],
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const _SheetActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Material(
      color: colors.panelSubtle,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 22, color: colors.accent),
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
              Icon(Icons.chevron_right_rounded, size: 18, color: colors.subtle),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardMiniBtn extends StatelessWidget {
  const _CardMiniBtn({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final fg = danger ? colors.bad : colors.inkSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: onTap == null ? colors.subtle : fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: onTap == null ? colors.subtle : fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool canShareQr(String text) {
  if (text.isEmpty || text.length > 2200 || utf8.encode(text).length > 2200) {
    return false;
  }
  try {
    return QrValidator.validate(data: text).status == QrValidationStatus.valid;
  } catch (_) {
    return false;
  }
}
