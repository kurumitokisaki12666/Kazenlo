import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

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

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    _rendered = _frozen ?? widget.model.history;
    final entries = _filtered(_rendered);
    if (widget.active && _frozen == null) _jumpToLatest();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageTitle('日志'),
          const SizedBox(height: 17),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 230,
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    labelText: '搜索日志',
                  ),
                  onChanged: (value) => setState(() {
                    _query = value;
                    _jumpToLatest();
                  }),
                ),
              ),
              SizedBox(
                width: 118,
                child: DropdownButtonFormField<LogSource?>(
                  initialValue: _source,
                  decoration: const InputDecoration(labelText: '来源'),
                  isDense: true,
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全部')),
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
              OutlinedButton.icon(
                onPressed: _toggleFollow,
                icon: Icon(
                  _frozen == null ? Icons.pause : Icons.play_arrow,
                  size: 17,
                ),
                label: Text(_frozen == null ? '暂停跟随' : '恢复跟随'),
              ),
              OutlinedButton.icon(
                onPressed: entries.isEmpty ? null : () => _copy(entries),
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: Semantics(
                  liveRegion: true,
                  child: Text(_copyFeedback ?? '复制结果'),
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
                icon: const Icon(Icons.bug_report_outlined, size: 16),
                label: const Text('复制最近50行诊断'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Panel(
              child: entries.isEmpty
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
                            itemCount: entries.length,
                            itemBuilder: (context, index) {
                              final line = entries[index];
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 3,
                                ),
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text:
                                            '${line.clock}  [${line.source.label}]  ',
                                        style: TextStyle(color: colors.muted),
                                      ),
                                      TextSpan(
                                        text: line.text,
                                        style: TextStyle(
                                          color: line.source == LogSource.stderr
                                              ? colors.warn
                                              : colors.ink,
                                        ),
                                      ),
                                    ],
                                  ),
                                  style: Desk.mono.copyWith(fontSize: 13),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${entries.length} 条 · ${_frozen == null ? '跟随最新输出' : '已暂停跟随'} · 缓存上限 ${AppModel.logLimit} 条',
            style: theme.bodySmall,
          ),
        ],
      ),
    );
  }
}
