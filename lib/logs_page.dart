import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'core_process.dart';
import 'theme.dart';

class LogsPage extends StatefulWidget {
  const LogsPage(this.model, {required this.active, super.key});
  final AppModel model;
  final bool active;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

sealed class _LogRowItem {
  const _LogRowItem();
}

final class _SingleLogItem extends _LogRowItem {
  const _SingleLogItem(this.entry);
  final CoreLog entry;
}

final class _CompatGroupItem extends _LogRowItem {
  const _CompatGroupItem(this.keyId, this.entries);
  final String keyId;
  final List<CoreLog> entries;
}

class _LogsPageState extends State<LogsPage> {
  @override
  void initState() {
    super.initState();
    widget.model.logRevision.addListener(_refresh);
  }

  void _refresh() {
    if (widget.active && _frozen == null) setState(() {});
  }

  final _scroll = ScrollController();
  LogSource? _source;
  String _query = '';
  String? _copyFeedback;
  Timer? _copyTimer;
  List<CoreLog>? _frozen;
  List<CoreLog> _rendered = const [];
  final Set<String> _expandedGroups = {};

  static bool _isCompatWarning(CoreLog entry) {
    final text = entry.text;
    return text.startsWith('[warn] ignored unsupported ') ||
        text.startsWith('[warn] log-level is ignored');
  }

  List<CoreLog> _filtered(List<CoreLog> entries) {
    final query = _query.trim().toLowerCase();
    return entries
        .where(
          (entry) =>
              (_source == null || entry.source == _source) &&
              (query.isEmpty || entry.line.toLowerCase().contains(query)),
        )
        .toList(growable: false);
  }

  /// Pure UI-layer aggregation: collapses consecutive `[warn] ignored unsupported ...`
  /// runs into a single expandable summary row so startup logs stay readable.
  List<_LogRowItem> _buildDisplayRows(List<CoreLog> entries) {
    final rows = <_LogRowItem>[];
    var i = 0;
    while (i < entries.length) {
      if (_isCompatWarning(entries[i])) {
        final start = i;
        while (i < entries.length && _isCompatWarning(entries[i])) {
          i++;
        }
        final run = entries.sublist(start, i);
        if (run.length >= 2) {
          final groupKey =
              '${run.first.time.microsecondsSinceEpoch}-${run.length}';
          rows.add(_CompatGroupItem(groupKey, run));
        } else {
          rows.add(_SingleLogItem(run.first));
        }
      } else {
        rows.add(_SingleLogItem(entries[i]));
        i++;
      }
    }
    return rows;
  }

  bool _onScroll(ScrollNotification event) {
    if (widget.active &&
        _frozen == null &&
        event.metrics.extentAfter > 12 &&
        event is ScrollUpdateNotification) {
      setState(() => _frozen = _rendered);
    }
    return false;
  }

  void _jumpToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _scroll.hasClients &&
          _scroll.position.hasContentDimensions) {
        final end = _scroll.position.maxScrollExtent;
        if (_scroll.offset != end) _scroll.jumpTo(end);
      }
    });
  }

  void _toggleFollow() {
    setState(() {
      if (_frozen == null) {
        _frozen = _rendered;
      } else {
        _frozen = null;
        _jumpToLatest();
      }
    });
  }

  Future<void> _copy(List<CoreLog> entries) async {
    String feedback;
    try {
      await Clipboard.setData(
        ClipboardData(text: entries.map((entry) => entry.line).join('\n')),
      );
      feedback = '已复制';
    } catch (_) {
      feedback = '复制失败';
    }
    if (!mounted) return;
    _copyTimer?.cancel();
    setState(() => _copyFeedback = feedback);
    _copyTimer = Timer(
      const Duration(seconds: 3),
      () => setState(() => _copyFeedback = null),
    );
  }

  @override
  void dispose() {
    widget.model.logRevision.removeListener(_refresh);
    _scroll.dispose();
    _copyTimer?.cancel();
    super.dispose();
  }

  Color _lineColor(CoreLog line, Desk colors) {
    final text = line.text;
    if (text.contains('Error:') ||
        text.contains('failed') ||
        text.contains('失败') ||
        text.contains('退出码')) {
      return colors.bad;
    }
    if (text.startsWith('[warn]')) return colors.warn;
    if (line.source == LogSource.stderr && text.startsWith('[info]')) {
      return colors.inkSecondary;
    }
    return line.source == LogSource.stderr ? colors.warn : colors.ink;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    _rendered = _frozen ?? widget.model.history;
    final entries = _filtered(_rendered);
    final displayRows = _buildDisplayRows(entries);
    if (widget.active && _frozen == null) _jumpToLatest();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 104),
      child: Panel(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Compact toolbar
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 210,
                        child: TextField(
                          decoration: InputDecoration(
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 16,
                              color: colors.subtle,
                            ),
                            hintText: '过滤日志…',
                          ),
                          onChanged: (value) => setState(() {
                            _query = value;
                            _jumpToLatest();
                          }),
                        ),
                      ),
                      SizedBox(
                        width: 112,
                        child: DropdownButtonFormField<LogSource?>(
                          initialValue: _source,
                          decoration: const InputDecoration(isDense: true),
                          isDense: true,
                          isExpanded: true,
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('全部来源'),
                            ),
                            for (final source in LogSource.values)
                              DropdownMenuItem(
                                value: source,
                                child: Text(source.label),
                              ),
                          ],
                          onChanged: (source) => setState(() {
                            _source = source;
                            _jumpToLatest();
                          }),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _toggleFollow,
                        icon: Icon(
                          _frozen == null
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 15,
                        ),
                        label: Text(_frozen == null ? '暂停跟随' : '恢复跟随'),
                      ),
                      OutlinedButton.icon(
                        onPressed: entries.isEmpty
                            ? null
                            : () => _copy(entries),
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        label: Semantics(
                          liveRegion: true,
                          child: Text(_copyFeedback ?? '复制'),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: entries.isEmpty
                            ? null
                            : () => _copy(
                                entries.length > 50
                                    ? entries.sublist(entries.length - 50)
                                    : entries,
                              ),
                        icon: const Icon(Icons.bug_report_outlined, size: 15),
                        label: const Text('复制最近 50 行'),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Subtle log viewport
              Expanded(
                child: Panel(
                  subtle: true,
                  child: displayRows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              _rendered.isEmpty
                                  ? '启动内核后，进程输出会显示在这里。'
                                  : '没有符合条件的日志。',
                              style: theme.bodySmall,
                            ),
                          ),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: _onScroll,
                          child: SelectionArea(
                            child: Scrollbar(
                              controller: _scroll,
                              child: ListView.builder(
                                controller: _scroll,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                itemCount: displayRows.length,
                                itemBuilder: (context, index) {
                                  final item = displayRows[index];
                                  return switch (item) {
                                    _SingleLogItem(:final entry) =>
                                      _buildLogLine(entry, colors),
                                    _CompatGroupItem(
                                      :final keyId,
                                      :final entries,
                                    ) =>
                                      _buildCompatGroup(keyId, entries, colors),
                                  };
                                },
                              ),
                            ),
                          ),
                        ),
                ),
              ),

              const SizedBox(height: 8),

              Text(
                '${entries.length} 条 · ${_frozen == null ? "跟随最新输出" : "已暂停跟随"} · 缓存上限 ${AppModel.logLimit} 条',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.subtle,
                  fontFeatures: Desk.tabular,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLogLine(CoreLog line, Desk colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${line.clock}  [${line.source.label}]  ',
              style: TextStyle(color: colors.subtle),
            ),
            TextSpan(
              text: line.text,
              style: TextStyle(color: _lineColor(line, colors)),
            ),
          ],
        ),
        style: Desk.mono.copyWith(fontSize: 12),
      ),
    );
  }

  Widget _buildCompatGroup(String keyId, List<CoreLog> group, Desk colors) {
    final expanded = _expandedGroups.contains(keyId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (expanded) {
                _expandedGroups.remove(keyId);
              } else {
                _expandedGroups.add(keyId);
              }
            }),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: colors.warn.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.warn.withValues(alpha: 0.20)),
              ),
              child: Row(
                children: [
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 16,
                    color: colors.warn,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '已折叠 ${group.length} 条 YAML 兼容字段提示',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.warn,
                      ),
                    ),
                  ),
                  Text(
                    expanded ? '收起' : '展开',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: colors.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final line in group) _buildLogLine(line, colors),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
