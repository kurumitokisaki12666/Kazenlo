import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'config_page.dart';
import 'connections_page.dart';
import 'core_process.dart';
import 'logs_page.dart';
import 'overview.dart';
import 'proxies_page.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final model = await AppModel.load();
    runApp(Kazenlo(model));
    model.startUpdates();
  } catch (error) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Desk.theme(Brightness.light),
        darkTheme: Desk.theme(Brightness.dark),
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: SelectableText('Kazenlo 初始化失败。\n$error'),
            ),
          ),
        ),
      ),
    );
  }
}

class Kazenlo extends StatelessWidget {
  const Kazenlo(this.model, {super.key});
  final AppModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => MaterialApp(
      title: 'Kazenlo',
      debugShowCheckedModeBanner: false,
      theme: Desk.theme(Brightness.light),
      darkTheme: Desk.theme(Brightness.dark),
      themeMode: model.theme,
      themeAnimationDuration: Duration.zero,
      home: Shell(model),
    ),
  );
}

enum Destination {
  overview('概览', Icons.space_dashboard_outlined),
  proxies('代理', Icons.hub_outlined),
  config('配置', Icons.layers_outlined),
  connections('连接', Icons.north_east_rounded),
  logs('日志', Icons.subject_rounded);

  const Destination(this.label, this.icon);
  final String label;
  final IconData icon;
}

class Shell extends StatefulWidget {
  const Shell(this.model, {super.key});
  final AppModel model;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Destination destination = Destination.overview;

  void visit(Destination value) => setState(() => destination = value);

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final core = widget.model.core;
    final statusColor = switch (core.phase) {
      CorePhase.running => colors.good,
      CorePhase.starting || CorePhase.stopping => colors.warn,
      CorePhase.failed => colors.bad,
      CorePhase.stopped => colors.muted,
    };

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 780;
          final compact = constraints.maxWidth < 460;
          final inset = wide
              ? 32.0
              : compact
              ? 14.0
              : 20.0;

          final content = IndexedStack(
            index: destination.index,
            children: [
              for (final page in Destination.values)
                ExcludeFocus(
                  excluding: page != destination,
                  child: ExcludeSemantics(
                    excluding: page != destination,
                    child: switch (page) {
                      Destination.overview => Overview(widget.model, visit),
                      Destination.proxies => ProxiesPage(widget.model, visit),
                      Destination.config => ConfigPage(widget.model, visit),
                      Destination.connections => ConnectionsPage(widget.model),
                      Destination.logs => LogsPage(
                        widget.model,
                        active: destination == page,
                      ),
                    },
                  ),
                ),
            ],
          );

          return DecoratedBox(
            decoration: BoxDecoration(
              color: colors.canvas,
              gradient: isDark
                  ? const RadialGradient(
                      center: Alignment(-0.75, -0.95),
                      radius: 1.35,
                      colors: [
                        Color(0x307c5cff),
                        Color(0x142dd4bf),
                        Color(0xff0b0e14),
                      ],
                      stops: [0.0, 0.42, 1.0],
                    )
                  : const RadialGradient(
                      center: Alignment(-0.75, -0.95),
                      radius: 1.35,
                      colors: [
                        Color(0x1c7c5cff),
                        Color(0x102dd4bf),
                        Color(0xfff3f5fa),
                      ],
                      stops: [0.0, 0.45, 1.0],
                    ),
            ),
            child: FocusTraversalGroup(
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Minimal frosted top bar
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: inset,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: colors.line),
                          ),
                        ),
                        child: Row(
                          children: [
                            Image.asset(
                              'assets/app_icon.png',
                              width: 26,
                              height: 26,
                              filterQuality: FilterQuality.high,
                            ),
                            const SizedBox(width: 9),
                            Flexible(
                              child: Text(
                                'Kazenlo',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: colors.ink,
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                            if (!compact) ...[
                              const SizedBox(width: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.circle,
                                      size: 7,
                                      color: statusColor,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      core.phase == CorePhase.running
                                          ? 'AvenRoute v${widget.model.version}'
                                          : core.phase.label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: statusColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const Spacer(),
                            IconButton(
                              tooltip: isDark ? '切换浅色主题' : '切换深色主题',
                              onPressed: widget.model.busy
                                  ? null
                                  : () => unawaited(
                                      widget.model.setTheme(
                                        isDark
                                            ? ThemeMode.light
                                            : ThemeMode.dark,
                                      ),
                                    ),
                              icon: Icon(
                                isDark
                                    ? Icons.light_mode_outlined
                                    : Icons.dark_mode_outlined,
                                size: 19,
                              ),
                            ),
                            const SizedBox(width: 6),
                            FilledButton.icon(
                              onPressed: widget.model.busy
                                  ? null
                                  : widget.model.toggleCore,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 10 : 14,
                                  vertical: 6,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                              icon: Icon(
                                core.hasProcess
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded,
                                size: 17,
                              ),
                              label: Text(
                                core.hasProcess ? '停止' : '启动',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Main full-width content area
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(inset, 18, inset, 0),
                          child: content,
                        ),
                      ),
                    ],
                  ),
                  // Floating Liquid-Glass Bottom Dock
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 14,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth - 24,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xd6161c28)
                                    : const Color(0xe8ffffff),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: colors.line.withValues(alpha: 0.22),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: isDark ? 0.45 : 0.12,
                                    ),
                                    blurRadius: 28,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final page in Destination.values)
                                      _DockItem(
                                        label: page.label,
                                        icon: page.icon,
                                        selected: destination == page,
                                        onTap: () => visit(page),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        selected: selected,
        label: label,
        button: true,
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(99),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: EdgeInsets.symmetric(
                horizontal: selected ? 15 : 12,
                vertical: 9,
              ),
              decoration: BoxDecoration(
                color: selected ? colors.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: selected ? Colors.white : colors.muted,
                  ),
                  if (selected) ...[
                    const SizedBox(width: 7),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
