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
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 104),
      child: Panel(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('活跃连接', style: theme.titleMedium),
                      const SizedBox(width: 8),
                      BadgeChip('${list.length}'),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: !model.running || list.isEmpty
                        ? null
                        : model.closeAllConnections,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.bad,
                      side: BorderSide(
                        color: !model.running || list.isEmpty
                            ? colors.line
                            : colors.bad.withValues(alpha: 0.30),
                      ),
                    ),
                    icon: const Icon(Icons.link_off_rounded, size: 15),
                    label: const Text('断开全部'),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (!model.running)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      '内核未运行，启动后在此实时显示活跃连接。',
                      style: theme.bodySmall,
                    ),
                  ),
                )
              else if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text('当前没有活跃的代理转发连接。', style: theme.bodySmall),
                  ),
                )
              else
                Column(
                  children: [
                    for (var i = 0; i < list.length; i++) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final conn = list[i];
                            final badge = BadgeChip(
                              conn.network.toUpperCase(),
                              color: colors.accent,
                              background: colors.selection,
                              borderColor: Colors.transparent,
                            );
                            final trafficText = Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '↓ ${_fmtBytes(conn.download)}',
                                    style: TextStyle(color: colors.accent),
                                  ),
                                  TextSpan(
                                    text: '  ·  ',
                                    style: TextStyle(color: colors.subtle),
                                  ),
                                  TextSpan(
                                    text: '↑ ${_fmtBytes(conn.upload)}',
                                    style: TextStyle(color: colors.upload),
                                  ),
                                ],
                              ),
                              style: Desk.mono.copyWith(fontSize: 12),
                            );
                            if (constraints.maxWidth < 500) {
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
                                          style: Desk.mono.copyWith(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: colors.ink,
                                          ),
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
                                    style: Desk.mono.copyWith(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: colors.ink,
                                    ),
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
            ],
          ),
        ),
      ),
    );
  }
}
