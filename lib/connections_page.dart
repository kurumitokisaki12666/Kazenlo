import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'theme.dart';

class ConnectionsPage extends StatelessWidget {
  const ConnectionsPage(this.model, {super.key});
  final AppModel model;

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = Desk.of(context);
    final list = model.traffic.connections;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PageTitle('连接（${list.length}）'),
              FilledButton.icon(
                onPressed: !model.running || list.isEmpty
                    ? null
                    : model.closeAllConnections,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.bad.withValues(alpha: 0.16),
                  foregroundColor: colors.bad,
                ),
                icon: const Icon(Icons.link_off_rounded, size: 17),
                label: const Text('断开全部连接'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (!model.running)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Text('内核尚未启动，启动后将在此实时显示活跃转发连接。', style: theme.bodySmall),
              ),
            )
          else if (list.isEmpty)
            Panel(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Text('当前没有活跃的代理转发连接。', style: theme.bodySmall),
              ),
            )
          else
            Panel(
              child: Column(
                children: [
                  for (var i = 0; i < list.length; i++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final conn = list[i];
                          final badge = Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colors.selection,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              conn.network,
                              style: Desk.mono.copyWith(
                                fontSize: 11.5,
                                color: colors.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                          final trafficText = Text(
                            '↑ ${_fmtBytes(conn.upload)}  ↓ ${_fmtBytes(conn.download)}',
                            style: Desk.mono.copyWith(
                              fontSize: 12,
                              color: colors.muted,
                            ),
                          );
                          if (constraints.maxWidth < 480) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    badge,
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        conn.host,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Desk.mono,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  conn.chain,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                trafficText,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              badge,
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 3,
                                child: Text(
                                  conn.host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Desk.mono,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  conn.chain,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.bodySmall,
                                ),
                              ),
                              const SizedBox(width: 12),
                              trafficText,
                            ],
                          );
                        },
                      ),
                    ),
                    if (i + 1 < list.length) const Divider(),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
